import Foundation

/// Per-pet, in-memory series. This reference is not a secret or proof of receipt.
/// Never expose the pet UUID or the store's cross-pet edit count.
struct HandoffEdition: Equatable {
  let series: String
  let number: Int
  var reference: String { "\(series) · 第\(number)版" }

  fileprivate static func first() -> HandoffEdition {
    let letters = Array("ABCDEFGHJKMNPQRSTUVWXYZ")
    var rng = SystemRandomNumberGenerator()
    let groups = (0..<3).map { _ in
      String((0..<4).map { _ in letters[Int.random(in: letters.indices, using: &rng)] })
    }
    return Self(series: groups.joined(separator: "-"), number: 1)
  }
}

/// Shared by all copies of one preview, including the one handed to a button.
/// Once a boundary was observed, changing the clock cannot re-enable any copy.
fileprivate final class HandoffLifetime: Equatable {
  static func == (lhs: HandoffLifetime, rhs: HandoffLifetime) -> Bool { lhs === rhs }
  private let start: ContinuousClock.Instant
  private let end: ContinuousClock.Instant
  private let lock = NSLock()
  private var closed = false

  init(start: ContinuousClock.Instant, seconds: TimeInterval) {
    self.start = start
    self.end = start.advanced(by: .seconds(max(0, seconds)))
  }

  func permits(wallValid: Bool, tick: ContinuousClock.Instant) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if !wallValid || tick < start || tick >= end { closed = true }
    return !closed
  }
}

/// One ledger per CareStore, isolated on the main actor there. No durable model change.
/// A preview gets one edition. Opening or cancelling system sharing is not a new issue.
struct HandoffLedger {
  private var latest: [UUID: HandoffEdition] = [:]

  private var previews: [UUID: CareHandoff] = [:]

  /// Switching A → B → A or reopening must not silently supersede a sent card.
  /// Expired cached cards stay expired; only a deliberate regeneration can replace them.
  mutating func preview(from library: Library, for id: UUID, now: Date, revision: Int,
                        tick: ContinuousClock.Instant = ContinuousClock().now) -> CareHandoff? {
    guard library.activePets.contains(where: { $0.id == id }) else { return nil }
    if let old = previews[id], old.revision == revision {
      _ = old.isFresh(at: now, revision: revision, tick: tick)
      return old
    }
    return issue(from: library, for: id, now: now, revision: revision, tick: tick)
  }

  /// Called for a successfully stored edit, including archive or deletion.
  mutating func clearPreviews() {
    previews.removeAll()
  }

  mutating func issue(from library: Library, for id: UUID, now: Date, revision: Int,
                      tick: ContinuousClock.Instant = ContinuousClock().now) -> CareHandoff? {
    let edition: HandoffEdition
    if let last = latest[id], last.number < Int.max {
      edition = HandoffEdition(series: last.series, number: last.number + 1)
    } else {
      var next = HandoffEdition.first()
      while latest.values.contains(where: { $0.series == next.series }) { next = .first() }
      edition = next
    }
    guard let card = library.handoff(for: id, now: now, revision: revision, edition: edition, tick: tick)
      else { return nil }
    latest[id] = edition
    previews[id] = card
    return card
  }

  /// Only eligibility to share/compare. Never an automatic handover, even on a match.
  func isCurrent(_ card: CareHandoff, at now: Date, revision: Int,
                 tick: ContinuousClock.Instant = ContinuousClock().now) -> Bool {
    latest[card.petID] == card.edition && previews[card.petID] == card
      && card.isFresh(at: now, revision: revision, tick: tick)
  }

  /// Only the tapped, displayed, selected and still-active pet's current edition.
  /// A payload is permission to open the system sheet, NOT evidence of receipt.
  func payloadForTap(_ tapped: CareHandoff, displayed: CareHandoff?, selected: UUID?,
                     library: Library, revision: Int, foreground: Bool, now: Date,
                     tick: ContinuousClock.Instant = ContinuousClock().now) -> String? {
    guard isCurrent(tapped, at: now, revision: revision, tick: tick),
          foreground, tapped == displayed, tapped.petID == selected,
          library.activePets.contains(where: { $0.id == tapped.petID }) else { return nil }
    return tapped.text
  }
}

/// A one-pet, read-only projection. Never serialize the Library for sharing.
struct CareHandoff: Equatable {
  let petID: UUID
  let created: Date
  let revision: Int
  let validUntil: Date
  let edition: HandoffEdition
  let text: String

  fileprivate let lifetime: HandoffLifetime

  func isFresh(at time: Date, revision current: Int,
               tick: ContinuousClock.Instant = ContinuousClock().now) -> Bool {
    lifetime.permits(wallValid: time >= created && time < validUntil, tick: tick)
      && current == revision
  }
}

extension Library {
  func handoff(for id: UUID, now: Date, revision: Int,
               edition: HandoffEdition = .first(),
               tick: ContinuousClock.Instant = ContinuousClock().now) -> CareHandoff? {
    guard let pet = activePets.first(where: { $0.id == id }) else { return nil }
    let start = Dates.calendar.startOfDay(for: now)
    let end = Dates.day(now, plus: 1)
    let name = pet.name.components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }.joined(separator: " ")
    // The day window also determines when a previously hidden row can affect the card.
    // A clock crossing does not increment the library revision.
    var limit = min(now.addingTimeInterval(900), end)
    func visible(_ date: Date) -> Bool {
      guard date >= start, date < end else { return false }
      guard date <= now else {
        limit = min(limit, date)
        return false
      }
      return true
    }
    let today = entries.filter {
      $0.pet == id && ($0.kind == .meal || $0.kind == .water) && visible($0.date)
    }
    var lines = [
      "照护交接｜" + String(name.prefix(60)),
      "核对码：" + edition.reference,
      "字母相同只看最高版，不按消息先后。字母不同，先向发卡人核对。",
      "分享不等于接手。请回复完整核对码和是否接手；旧版回复无效。",
      "截至 " + Dates.format(now, "yyyy-MM-dd HH:mm:ss") + "（北京时间）· 本机记录",
      "", "今天的饮食"
    ]
    func quantities(_ tuples: [(Double?, String, Date)], units: Set<String>) -> String {
      var totals: [String: Double] = [:]
      var latest: Date?
      for (amount, unit, date) in tuples {
        guard let amount, amount.isFinite, amount >= 0, units.contains(unit) else { continue }
        totals[unit, default: 0] += amount
        latest = max(latest ?? date, date)
      }
      guard let latest else { return "无可汇总记录" }
      return DailyDiet.display(totals) + "（最近 " + Dates.format(latest, "HH:mm") + "）"
    }
    let units = Set(Kind.meal.units)
    lines.append("人工喂食：" + quantities(today.filter { $0.kind == .meal }.map { ($0.amount, $0.unit, $0.date) }, units: units))
    let device = events.filter {
      $0.pet == id && $0.mode == .event && visible($0.date)
    }
    lines.append("设备出粮：" + quantities(device.filter { !$0.uncertain }.map { ($0.amount, $0.unit == "g" ? "克" : $0.unit, $0.date) }, units: units))
    if device.contains(where: { $0.uncertain }) { lines.append("有来源未确认的设备记录，未计入。") }
    lines.append("手记饮水：" + quantities(today.filter { $0.kind == .water }.map { ($0.amount, $0.unit, $0.date) }, units: ["毫升"]))
    lines.append("人工喂食与设备出粮可能指同一餐，不能相加，也不代表实际吃下。")
    let kinds = Set(Kind.care + [.medicine])
    let rows = occurrences(from: start, to: end)
      .filter { $0.plan.pet == id && $0.plan.rule != .asNeeded && kinds.contains($0.plan.kind) && $0.date < end }
    let pending = rows.filter { $0.mark == nil || $0.mark?.outcome == .moved }
    let closed = rows.filter { $0.mark?.outcome == .done || $0.mark?.outcome == .skipped }
    func appendGroup(_ title: String, items: [Occurrence]) {
      lines.append(""); lines.append(title + "（" + String(items.count) + "）")
      if items.isEmpty { lines.append("本机无此类安排") }
      for item in items.prefix(6) {
        let state: String
        switch item.mark?.outcome {
        case .done: state = "已记完成"
        case .skipped: state = "已记跳过"
        case .moved: state = item.date <= now ? "改期后待核对" : "已改期，未到时"
        case nil: state = item.date <= now ? "待核对" : "未到时"
        }
        let recorded: String
        if let mark = item.mark, mark.outcome != .moved {
          let format = Dates.calendar.isDate(mark.changed, inSameDayAs: now) ? "HH:mm" : "M月d日 HH:mm"
          recorded = "（登记 " + Dates.format(mark.changed, format) + "）"
        } else { recorded = "" }
        lines.append(Dates.format(item.date, "HH:mm") + "  " + item.plan.kind.rawValue + " · " + state + recorded)
      }
      if items.count > 6 {
        let meds = items.dropFirst(6).filter { $0.plan.kind == .medicine }.count
        let detail = meds > 0 ? "（含 " + String(meds) + " 项用药）" : ""
        lines.append("另有 " + String(items.count - 6) + " 项" + detail + "，请在原档案查看。")
      }
    }
    appendGroup("今天未确认的安排 · 按计划时间", items: pending)
    appendGroup("今天已处理的安排 · 按计划时间", items: closed)
    lines += ["", "只列本日定时照护与用药计划，不含往日待办、护理到期提醒或按需安排。未记录不等于没做；给药前请核对原档案并和上一位照护人确认。",
              "这是静态摘要，不会同步。之后的修改请另行告知。"]
    let nextChange = pending.first(where: { $0.date > now })?.date ?? end
    // The exported card has second precision. Quantize the final, earliest boundary
    // once, downward, using Date's own reference epoch to avoid a lossy epoch shift.
    // The text, wall clock and monotonic lifetime must use the same exclusive instant.
    let boundary = min(limit, nextChange)
    limit = Date(timeIntervalSinceReferenceDate: boundary.timeIntervalSinceReferenceDate.rounded(.down))
    // Below one full second a card could expire before the first UI refresh.
    // Refuse it instead of extending expiry past a record, a due time or midnight.
    guard limit.timeIntervalSince(now) >= 1 else { return nil }
    lines.insert("核对期限：" + Dates.format(limit, "yyyy-MM-dd HH:mm:ss") +
                 "（北京时间）。到时请索取新摘要；如有更新，以双方重新核对为准。", at: 5)
    return CareHandoff(petID: id, created: now, revision: revision, validUntil: limit,
                       edition: edition, text: lines.joined(separator: "\n"),
                       lifetime: HandoffLifetime(start: tick, seconds: limit.timeIntervalSince(now)))
  }
}
