import Foundation
import Observation

struct FeedReading {
  var state: String
  var entry: Dispense?
  static func parse(_ row: [String: Any], for f: Feeder) -> FeedReading? {
    guard row["entity_id"] as? String == f.entity, let state = row["state"] as? String else {
      return nil
    }
    guard !["unknown", "unavailable"].contains(state), f.mode != .status else {
      return FeedReading(state: state)
    }
    let attrs = row["attributes"] as? [String: Any] ?? [:]
    let isEventEntity = f.entity.hasPrefix("event.")
    let timeText =
      f.timeAttribute.isEmpty
      ? (isEventEntity ? state : row["last_changed"] as? String) : attrs[f.timeAttribute] as? String
    guard let timeText, let date = timestamp(timeText) else { return FeedReading(state: state) }
    let raw: Any? = f.amountAttribute.isEmpty ? state : attrs[f.amountAttribute]
    let number = (raw as? NSNumber)?.doubleValue ?? (raw as? String).flatMap(Double.init)
    let amount = number.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    if f.mode == .total || f.mode == .intake {
      guard amount != nil else { return FeedReading(state: state) }
    }
    if f.mode == .event && !isEventEntity && amount == nil && f.timeAttribute.isEmpty {
      return FeedReading(state: state)
    }
    let stable = attrs[f.eventAttribute].map { String(describing: $0) }
    let source =
      f.server.absoluteString + "|" + (f.device.isEmpty ? f.entity : f.device) + "|" + f.entity
    let discriminator =
      stable ?? "\(date.timeIntervalSince1970)|\(amount.map { String($0) } ?? state)"
    let id = MediaVault.hash(Data((source + "|" + f.mode.rawValue + "|" + discriminator).utf8))
    let unit = (attrs["unit_of_measurement"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? f.unit
    let record = Dispense(
      id: id, feeder: source, date: date, mode: f.mode, amount: amount, unit: unit,
      pet: f.mode == .total ? nil : f.pet,
      uncertain: stable == nil && !isEventEntity && f.timeAttribute.isEmpty)
    return FeedReading(state: state, entry: record)
  }
  static func timestamp(_ text: String) -> Date? {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = f.date(from: text) { return date }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: text)
  }
}
protocol FeederSource {
  func currentState(_ binding: Feeder) async throws -> String
  func history(_ binding: Feeder, from: Date, to: Date) async throws -> [FeedReading]
}
struct HomeFeederSource: FeederSource {
  func currentState(_ f: Feeder) async throws -> String {
    var request = URLRequest(url: f.server.appendingPathComponent("api/states/" + f.entity))
    request.setValue(
      "Bearer " + (try await HomeAPI.access(f.server)), forHTTPHeaderField: "Authorization")
    let bytes = try await HomeAPI.fetch(request)
    guard let row = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
      let state = row["state"] as? String
    else { throw CareError("实体没有可读取的状态。") }
    return state
  }
  func history(_ f: Feeder, from: Date, to: Date) async throws -> [FeedReading] {
    try await HomeAPI.stateRows(f, from: from, to: to).compactMap { FeedReading.parse($0, for: f) }
  }
}
@Observable @MainActor final class FeedSync {
  var busy: Set<UUID> = []
  var messages: [UUID: String] = [:]
  @ObservationIgnored private var watchers: [UUID: Task<Void, Never>] = [:]
  @ObservationIgnored private var sockets: [UUID: URLSessionWebSocketTask] = [:]
  private var epochs: [UUID: UUID] = [:]
  private var source: any FeederSource
  init(source: any FeederSource = HomeFeederSource()) { self.source = source }
  func merge(
    _ readings: [FeedReading], binding: Feeder, through: Date?, since: Date?, store: CareStore
  ) throws {
    try store.update { data in
      guard
        let index = data.feeders.firstIndex(where: {
          $0.id == binding.id && $0.entity == binding.entity && $0.server == binding.server
        })
      else { return }
      var known = Set(data.events.map(\.id))
      for reading in readings {
        if var item = reading.entry, known.insert(item.id).inserted {
          if let p = item.pet, !data.activePets.contains(where: { $0.id == p }) { item.pet = nil }
          data.events.append(item)
        }
      }
      if let state = readings.last?.state { data.feeders[index].lastState = state }
      if let through {
        data.feeders[index].cursor = max(data.feeders[index].cursor ?? .distantPast, through)
        if data.feeders[index].coverageStart == nil { data.feeders[index].coverageStart = since }
        if readings.isEmpty {
          data.feeders[index].gap = "查询区间内无历史变化；可与米家记录核对。"
        } else if data.feeders[index].gap.isEmpty {
          data.feeders[index].gap = "历史取决于 HA 的保留设置。"
        }
      }
    }
  }
  func refresh(_ f: Feeder, store: CareStore, now: Date = Date()) async {
    guard !busy.contains(f.id) else { return }
    let epoch = epochs[f.id] ?? UUID()
    epochs[f.id] = epoch
    busy.insert(f.id)
    defer { if epochs[f.id] == epoch { busy.remove(f.id) } }
    var start = f.cursor?.addingTimeInterval(-120) ?? Dates.day(now, plus: -7)
    do {
      let current = try await source.currentState(f)
      guard epochs[f.id] == epoch else { return }
      try merge([FeedReading(state: current)], binding: f, through: nil, since: nil, store: store)
      if f.mode == .status {
        try merge([], binding: f, through: now, since: start, store: store)
        messages[f.id] = "设备状态已更新"
        return
      }
      while start < now {
        try Task.checkCancellation()
        guard store.library.feeders.contains(where: { $0.id == f.id }) else { return }
        let end = min(start.addingTimeInterval(86400), now)
        let read = try await source.history(f, from: start, to: end)
        try Task.checkCancellation()
        guard epochs[f.id] == epoch else { return }
        try merge(read, binding: f, through: end, since: start, store: store)
        start = end
      }
      messages[f.id] = "同步完成"
    } catch { if !Task.isCancelled { messages[f.id] = error.localizedDescription } }
  }
  func watch(_ store: CareStore) {
    let ids = Set(store.library.feeders.map(\.id))
    for id in Array(watchers.keys) where !ids.contains(id) { stop(id) }
    for f in store.library.feeders where watchers[f.id] == nil {
      watchers[f.id] = Task { @MainActor [weak self] in
        guard let self else { return }
        while !Task.isCancelled {
          do {
            let ws = try await HomeAPI.socket(f.server)
            guard !Task.isCancelled else {
              ws.cancel(with: .goingAway, reason: nil)
              return
            }
            sockets[f.id] = ws
            try await HomeAPI.send(
              [
                "id": 1, "type": "subscribe_trigger",
                "trigger": ["platform": "state", "entity_id": f.entity],
              ], ws)
            guard try await HomeAPI.receive(ws)["success"] as? Bool == true else {
              throw CareError("实时订阅受限，可用历史查询同步。")
            }
            if let actual = store.library.feeders.first(where: { $0.id == f.id }) {
              await refresh(actual, store: store)
            }
            while !Task.isCancelled {
              let message = try await HomeAPI.receive(ws)
              guard let actual = store.library.feeders.first(where: { $0.id == f.id }),
                let event = message["event"] as? [String: Any],
                let variables = event["variables"] as? [String: Any],
                let trigger = variables["trigger"] as? [String: Any],
                let row = trigger["to_state"] as? [String: Any],
                let read = FeedReading.parse(row, for: actual)
              else { continue }
              try merge([read], binding: actual, through: nil, since: nil, store: store)
            }
          } catch {
            guard !Task.isCancelled else { return }
            sockets.removeValue(forKey: f.id)?.cancel(with: .goingAway, reason: nil)
            if let actual = store.library.feeders.first(where: { $0.id == f.id }) {
              await refresh(actual, store: store)
            }
            if messages[f.id] == "同步完成" { messages[f.id] = "历史已同步，实时订阅稍后重试。" }
            try? await Task.sleep(for: .seconds(90))
          }
        }
      }
    }
  }
  func stop(_ id: UUID) {
    epochs[id] = UUID()
    busy.remove(id)
    watchers.removeValue(forKey: id)?.cancel()
    sockets.removeValue(forKey: id)?.cancel(with: .goingAway, reason: nil)
  }
  func stopAll() { for id in Set(watchers.keys).union(busy) { stop(id) } }
}
