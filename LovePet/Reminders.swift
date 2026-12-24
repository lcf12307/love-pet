import Foundation
import Observation
import UserNotifications

struct NoticeAction: Identifiable {
  var id = UUID()
  var action: String
  var plan: UUID
  var date: Date
}

@Observable @MainActor final class NotificationActions: NSObject, UNUserNotificationCenterDelegate {
  var queue: [NoticeAction] = []
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .sound])
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let info = response.notification.request.content.userInfo
    guard let key = info["plan"] as? String, let plan = UUID(uuidString: key),
      let date = info["at"] as? Double
    else {
      completionHandler()
      return
    }
    let item = NoticeAction(
      action: response.actionIdentifier, plan: plan, date: Date(timeIntervalSince1970: date))
    Task { @MainActor in
      self.queue.append(item)
      completionHandler()
    }
  }
  func apply(_ store: CareStore) {
    while !queue.isEmpty {
      let action = queue.removeFirst()
      guard
        let plan = store.library.plans.first(where: { $0.id == action.plan && $0.stopped == nil }),
        plan.times(from: action.date, to: action.date).contains(action.date)
      else { continue }
      let key = Occurrence.key(plan.id, action.date)
      let mark = store.library.marks.first { $0.id == key }
      let item = Occurrence(plan: plan, original: action.date, mark: mark)
      store.perform {
        switch action.action {
        case "GIVEN": try store.setOutcome(item, .done)
        case "SKIP": try store.setOutcome(item, .skipped)
        case "LATER": try store.setOutcome(item, .moved, movedTo: Date().addingTimeInterval(600))
        default: break
        }
      }
    }
  }
}
struct AlertItem {
  var id: String
  var date: Date
  var title: String
  var body: String
  var occurrence: Occurrence?
}
enum ReminderSchedule {
  static func alerts(_ d: Library, now: Date) -> [AlertItem] {
    guard d.preferences.alerts else { return [] }
    let active = Set(d.activePets.map(\.id)).subtracting(d.preferences.mutedPets)
    let upcoming = d.occurrences(from: now, to: Dates.day(now, plus: 61))
    var result: [AlertItem] = []
    for item in upcoming
    where item.plan.notify && active.contains(item.plan.pet)
      && (item.mark == nil || item.mark?.outcome == .moved)
    {
      let med = item.plan.kind == .medicine
      result.append(
        AlertItem(
          id: "care." + item.id, date: item.date, title: med ? "该给宠物喂药了" : "宠物照护提醒",
          body: d.preferences.privateAlerts
            ? "打开爱宠记查看本次安排。"
            : "\(d.name(item.plan.pet)) · \(item.plan.title) \(med ? item.plan.dose : "")",
          occurrence: med ? item : nil))
    }
    for entry in d.dueEntries where active.contains(entry.pet) {
      guard let date = entry.due,
        let due = Dates.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date)
      else { continue }
      let early = Dates.calendar.date(
        byAdding: .day, value: entry.kind == .vaccine ? -d.preferences.leadDays : 0, to: due)!
      let at = early > now ? early : due
      if at > now {
        result.append(
          AlertItem(
            id: "care.due." + entry.id.uuidString, date: at, title: "健康事项提醒",
            body: d.preferences.privateAlerts
              ? "打开爱宠记查看到期事项。"
              : "\(d.name(entry.pet)) · \(entry.heading) · \(Dates.format(due,"M月d日"))到期"))
      }
    }
    return result.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
  }
}

@Observable @MainActor final class ReminderService {
  static let shared = ReminderService()
  @ObservationIgnored private var worker: Task<Void, Never>?
  @ObservationIgnored private var latest: Library?
  private(set) var authorizationStatus: UNAuthorizationStatus?
  private(set) var authorizationIssue: String?
  private(set) var coverage: Date?
  private let center = UNUserNotificationCenter.current()
  func register() {
    let opts: UNNotificationActionOptions = [.foreground, .authenticationRequired]
    let actions = [("GIVEN", "已喂药"), ("LATER", "稍后十分钟"), ("SKIP", "跳过")].map {
      UNNotificationAction(identifier: $0.0, title: $0.1, options: opts)
    }
    center.setNotificationCategories([
      UNNotificationCategory(identifier: "DOSE", actions: actions, intentIdentifiers: [])
    ])
  }
  func request() async throws -> Bool {
    do {
      let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
      authorizationIssue = nil
      authorizationStatus = await center.notificationSettings().authorizationStatus
      return granted
    } catch {
      authorizationIssue = "暂时无法申请系统通知，请稍后重试。"
      throw error
    }
  }
  func sync(_ library: Library) async {
    latest = library
    if let worker {
      await worker.value
      return
    }
    let task = Task { @MainActor in
      while let next = latest {
        latest = nil
        await reconcile(next)
      }
      worker = nil
    }
    worker = task
    await task.value
  }
  private func reconcile(_ d: Library) async {
    let settings = await center.notificationSettings()
    authorizationStatus = settings.authorizationStatus
    let old = await center.pendingNotificationRequests()
    let allowed = [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
    let capacity = max(0, 60 - old.filter { !$0.identifier.hasPrefix("care.") }.count)
    let all = allowed ? ReminderSchedule.alerts(d, now: Date()) : []
    let candidates: [AlertItem]
    if all.count > capacity {
      candidates = Dictionary(grouping: all) { Int($0.date.timeIntervalSince1970) }.values
        .compactMap { group in
          guard let first = group.first else { return nil }
          if group.count == 1 { return first }
          let drugCount = group.filter { $0.occurrence != nil }.count
          return AlertItem(
            id: "care.group." + String(Int(first.date.timeIntervalSince1970)), date: first.date,
            title: drugCount > 0 ? "有待确认的给药安排" : "照护事项提醒",
            body: "此时有 \(group.count) 项安排，请打开爱宠记逐项确认。")
        }.sorted { $0.date < $1.date }
    } else {
      candidates = all
    }
    let drugIDs = Set(
      all.filter { $0.occurrence != nil }.map { Int($0.date.timeIntervalSince1970) })
    let doses = candidates.filter { drugIDs.contains(Int($0.date.timeIntervalSince1970)) }.prefix(
      capacity)
    let other = candidates.filter { !drugIDs.contains(Int($0.date.timeIntervalSince1970)) }.prefix(
      capacity - doses.count)
    let alerts = Array(doses) + Array(other)
    let ids = Set(alerts.map(\.id))
    center.removePendingNotificationRequests(
      withIdentifiers: old.map(\.identifier).filter { $0.hasPrefix("care.") && !ids.contains($0) })
    let byID = Dictionary(uniqueKeysWithValues: old.map { ($0.identifier, $0) })
    var dates: [Date] = []
    for item in alerts {
      let content = UNMutableNotificationContent()
      content.title = item.title
      content.body = item.body
      content.sound = .default
      if let task = item.occurrence {
        content.categoryIdentifier = "DOSE"
        content.userInfo = [
          "plan": task.plan.id.uuidString, "at": task.original.timeIntervalSince1970,
        ]
      }
      var components = Dates.calendar.dateComponents(
        [.year, .month, .day, .hour, .minute, .second], from: item.date)
      components.timeZone = Dates.calendar.timeZone
      let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
      if let prev = byID[item.id], prev.content.title == item.title, prev.content.body == item.body,
        (prev.trigger as? UNCalendarNotificationTrigger)?.dateComponents == components
      {
        dates.append(item.date)
        continue
      }
      do {
        try await center.add(
          UNNotificationRequest(identifier: item.id, content: content, trigger: trigger))
        dates.append(item.date)
      } catch { continue }
    }
    let scheduled = Set(dates)
    let firstGap = candidates.map(\.date).filter { !scheduled.contains($0) }.min()
    coverage = firstGap.map { gap in dates.filter { $0 < gap }.max() } ?? dates.max()
    UserDefaults.standard.set(coverage, forKey: "reminderCoverage")
    UserDefaults.standard.set(max(0, candidates.count - dates.count), forKey: "unscheduledAlerts")
  }
}
