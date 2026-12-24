import Foundation

struct Pet: Codable, Identifiable, Equatable {
  var id = UUID()
  var name = ""
  var species = "猫"
  var breed = ""
  var color = ""
  var sex = "未知"
  var neutered = false
  var birthday: Date?
  var estimatedAge = false
  var arrived: Date?
  var chip = ""
  var license = ""
  var licenseExpiry: Date?
  var photo: Asset?
  var archived = false

  var subtitle: String {
    [species, breed, birthday.map { "\(estimatedAge ? "约" : "")\(Dates.age($0))" } ?? ""]
      .filter { !$0.isEmpty }.joined(separator: "  ·  ")
  }
}

enum Kind: String, Codable, CaseIterable, Identifiable {
  case meal = "喂食"
  case water = "饮水"
  case walk = "遛狗"
  case litter = "铲屎"
  case groom = "洗护"
  case nails = "剪指甲"
  case bath = "洗澡"
  case internalDeworm = "内驱"
  case externalDeworm = "外驱"
  case vaccine = "疫苗"
  case parasite = "驱虫"
  case medicine = "用药"
  case visit = "就诊"
  case symptom = "症状"
  case weight = "体重"
  case condition = "体况"
  case heart = "心率"
  case breath = "呼吸"
  case temperature = "体温"
  case diary = "成长日记"
  case expense = "花费"
  var id: Self { self }
  static let routines: [Self] = [.nails, .internalDeworm, .externalDeworm, .bath]
  static let care: [Self] = [.meal, .water, .walk, .litter, .groom] + routines
  var isRoutine: Bool { Self.routines.contains(self) }
  static let health: [Self] = [
    .vaccine, .parasite, .medicine, .visit, .symptom, .weight, .condition, .heart, .breath,
    .temperature,
  ]
  var icon: String {
    switch self {
    case .meal: "fork.knife"
    case .water: "drop"
    case .walk: "figure.walk"
    case .litter: "tray"
    case .groom: "comb"
    case .nails: "scissors"
    case .bath: "shower"
    case .internalDeworm: "shield"
    case .externalDeworm: "sparkles"
    case .vaccine: "syringe"
    case .parasite: "shield"
    case .medicine: "pills"
    case .visit: "stethoscope"
    case .symptom: "waveform.path.ecg"
    case .weight: "scalemass"
    case .condition: "figure.stand"
    case .heart: "heart"
    case .breath: "lungs"
    case .temperature: "thermometer.medium"
    case .diary: "photo.on.rectangle"
    case .expense: "creditcard"
    }
  }
  var units: [String] {
    switch self {
    case .meal: ["克", "份", "袋", "罐"]
    case .water: ["毫升"]
    case .weight: ["公斤", "市斤"]
    case .condition: ["分"]
    case .heart, .breath: ["次/分"]
    case .temperature: ["℃"]
    case .expense: ["元"]
    default: []
    }
  }
}

struct Asset: Codable, Equatable, Identifiable, Hashable {
  var id = UUID()
  var digest: String
  var suffix: String
  var size: Int
  var originalName: String
  var captured: Date?
  var fileName: String { digest + "." + suffix }
}

struct Entry: Codable, Identifiable, Equatable {
  var id = UUID()
  var pet: UUID
  var kind: Kind
  var date = Date()
  var title = ""
  var note = ""
  var amount: Double?
  var unit = ""
  var cents: Int?
  var category = ""
  var practitioner = ""
  var lot = ""
  var due: Date?
  var repeatDays: Int?
  var assets: [Asset] = []
  var occurrence: String?
  var relatedVisit: UUID?
  var heading: String { title.isEmpty ? kind.rawValue : title }
  var quantity: String {
    if let cents { return String(format: "¥ %.2f", Double(cents) / 100) }
    if let amount { return "\(Dates.number(amount)) \(unit)" }
    return category
  }
  var grams: Double? { kind == .weight && unit == "克" ? amount : nil }
}

enum RepeatRule: String, Codable, CaseIterable {
  case once = "仅一次"
  case daily = "每天"
  case weekdays = "指定星期"
  case interval = "间隔小时"
  case asNeeded = "按需"
}
struct Plan: Codable, Identifiable, Equatable {
  var id = UUID()
  var pet: UUID
  var kind = Kind.meal
  var title = ""
  var start = Date()
  var end: Date?
  var rule = RepeatRule.daily
  var minutes: [Int] = [8 * 60]
  var weekdays: [Int] = [2, 3, 4, 5, 6]
  var interval = 12
  var dose = ""
  var amount: Double?
  var unit = "克"
  var food = ""
  var stock: Double?
  var costPerDose: Double?
  var prescriber = ""
  var note = ""
  var stopped: Date?
  var notify = true
}

enum Outcome: String, Codable {
  case done = "已完成"
  case skipped = "已跳过"
  case moved = "已改期"
}
struct Mark: Codable, Identifiable, Equatable {
  var id: String
  var plan: UUID
  var original: Date
  var outcome: Outcome
  var changed: Date
  var movedTo: Date?
  var consumed: Double?
}
struct Occurrence: Identifiable {
  var plan: Plan
  var original: Date
  var mark: Mark?
  var date: Date { mark?.movedTo ?? original }
  var id: String { Self.key(plan.id, original) }
  static func key(_ id: UUID, _ original: Date) -> String {
    "\(id.uuidString)/\(Int(original.timeIntervalSince1970))"
  }
}
struct Contact: Codable, Identifiable, Equatable {
  var id = UUID()
  var name = ""
  var role = "常去医院"
  var phone = ""
  var address = ""
  var hours = ""
  var note = ""
}
enum FeedMode: String, Codable, CaseIterable {
  case event = "逐次出粮"
  case total = "设备累计"
  case status = "设备状态"
  case intake = "设备估算进食"
}
struct Feeder: Codable, Identifiable, Equatable {
  var id = UUID()
  var server: URL
  var device: String
  var entity: String
  var name: String
  var mode: FeedMode
  var unit: String
  var amountAttribute = ""
  var timeAttribute = ""
  var eventAttribute = ""
  var pet: UUID?
  var cursor: Date?
  var coverageStart: Date?
  var lastState = ""
  var gap = ""
}
struct Dispense: Codable, Identifiable, Equatable {
  var id: String
  var feeder: String
  var date: Date
  var mode: FeedMode
  var amount: Double?
  var unit: String
  var pet: UUID?
  var meal: UUID?
  var uncertain = false
}
struct Preferences: Codable, Equatable {
  var alerts = true
  var leadDays = 14
  var privateAlerts = true
  var mutedPets: [UUID] = []
  var weightUnit = "公斤"
}
struct DailyDiet {
  var fed: [String: Double] = [:]
  var dispensed: [String: Double] = [:]
  var water: Double?
  var intake: Dispense?

  static func display(_ amounts: [String: Double]) -> String {
    let values = amounts.sorted { $0.key < $1.key }.map { "\(Dates.number($0.value)) \($0.key)" }
    return values.isEmpty ? "—" : values.joined(separator: " · ")
  }
}

struct Library: Codable, Equatable {
  var pets: [Pet] = []
  var entries: [Entry] = []
  var plans: [Plan] = []
  var marks: [Mark] = []
  var contacts: [Contact] = []
  var feeders: [Feeder] = []
  var events: [Dispense] = []
  var preferences = Preferences()
  var activePets: [Pet] { pets.filter { !$0.archived } }
  func name(_ id: UUID?) -> String { pets.first { $0.id == id }?.name ?? "待分配" }
  var assets: [Asset] { pets.compactMap(\.photo) + entries.flatMap(\.assets) }
  mutating func saveEntry(_ entry: Entry) {
    entries.put(entry)
    // Correcting a meal's owner must not reassign the feeder reading.
    if entry.kind == .meal {
      for index in events.indices
      where events[index].meal == entry.id && events[index].pet != entry.pet {
        events[index].meal = nil
      }
    }
  }

  func validMeal(_ id: UUID?, for pet: UUID?) -> UUID? {
    guard let id, let pet else { return nil }
    return entries.contains { $0.id == id && $0.pet == pet && $0.kind == .meal } ? id : nil
  }

  func latestRoutine(for pet: UUID, kind: Kind) -> Entry? {
    entries.filter { $0.pet == pet && $0.kind == kind }
      .max { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
  }
  func routineDraft(for pet: UUID, kind: Kind, completed: Date = .now) -> Entry {
    var record = Entry(pet: pet, kind: kind, date: completed)
    record.repeatDays = latestRoutine(for: pet, kind: kind)?.repeatDays
    return record
  }
  var dueEntries: [Entry] {
    let active = activePets
    let activeIDs = Set(active.map(\.id))
    let regular = entries.filter { !$0.kind.isRoutine && $0.due != nil && activeIDs.contains($0.pet) }
    let recurrent = active.flatMap { pet in
      Kind.routines.compactMap { latestRoutine(for: pet.id, kind: $0) }.filter { $0.due != nil }
    }
    return regular + recurrent
  }
  func dailyDiet(for pet: UUID, now: Date) -> DailyDiet {
    let calendar = Dates.calendar
    var result = DailyDiet()
    for entry in entries where entry.pet == pet && entry.date <= now
      && calendar.isDate(entry.date, inSameDayAs: now)
    {
      guard let amount = entry.amount, amount.isFinite, amount >= 0 else { continue }
      if entry.kind == .meal && !entry.unit.isEmpty { result.fed[entry.unit, default: 0] += amount }
      if entry.kind == .water && entry.unit == "毫升" { result.water = (result.water ?? 0) + amount }
    }
    for event in events where event.pet == pet && event.date <= now
      && calendar.isDate(event.date, inSameDayAs: now)
    {
      guard let amount = event.amount, amount.isFinite, amount >= 0, !event.unit.isEmpty else { continue }
      switch event.mode {
      case .event:
        result.dispensed[event.unit == "g" ? "克" : event.unit, default: 0] += amount
      case .intake:
        if result.intake.map({ ($0.date, $0.id) < (event.date, event.id) }) ?? true {
          result.intake = event
        }
      case .status, .total:
        break
      }
    }
    return result
  }
  private func markIsFinal(_ mark: Mark?) -> Bool {
    mark?.outcome == .done || mark?.outcome == .skipped
  }
  func occurrences(from lower: Date, to upper: Date) -> [Occurrence] {
    let marksByID = Dictionary(uniqueKeysWithValues: marks.map { ($0.id, $0) })
    let active = Set(activePets.map(\.id))
    var result: [Occurrence] = []
    for plan in plans where active.contains(plan.pet) {
      var times = Set(plan.times(from: lower, to: upper))
      for mark in marks
      where mark.plan == plan.id && (lower...upper).contains(mark.movedTo ?? mark.original) {
        times.insert(mark.original)
      }
      for time in times {
        let item = Occurrence(
          plan: plan, original: time, mark: marksByID[Occurrence.key(plan.id, time)])
        if (lower...upper).contains(item.date), plan.stopped == nil || markIsFinal(item.mark) {
          result.append(item)
        }
      }
    }
    return result.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
  }
}

enum Dates {
  static var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    c.locale = Locale(identifier: "zh_CN")
    c.firstWeekday = 2
    return c
  }
  static func format(_ date: Date, _ pattern: String = "M月d日 HH:mm") -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.calendar = calendar
    f.timeZone = calendar.timeZone
    f.dateFormat = pattern
    return f.string(from: date)
  }
  static func number(_ v: Double) -> String {
    v.formatted(
      .number.locale(Locale(identifier: "zh_CN")).grouping(.never).precision(.fractionLength(0...3))
    )
  }
  static func age(_ birth: Date) -> String {
    let m = max(0, calendar.dateComponents([.month], from: birth, to: Date()).month ?? 0)
    return m >= 12 ? "\(m/12) 岁" : "\(m) 个月"
  }
  static func day(_ date: Date, plus count: Int) -> Date {
    calendar.date(byAdding: .day, value: count, to: calendar.startOfDay(for: date))!
  }
}

extension Plan {
  func times(from lower: Date, to upper: Date) -> [Date] {
    let until = min(
      upper, end.map { Dates.day($0, plus: 1).addingTimeInterval(-1) } ?? upper,
      stopped?.addingTimeInterval(-1) ?? upper)
    guard lower <= until, start <= until, rule != .asNeeded else { return [] }
    let c = Dates.calendar
    if rule == .once { return start >= lower ? [start] : [] }
    if rule == .interval {
      let step = Double(max(1, interval)) * 3600
      var at = start.addingTimeInterval(max(0, ceil(lower.timeIntervalSince(start) / step)) * step)
      var times: [Date] = []
      while at <= until {
        times.append(at)
        at.addTimeInterval(step)
      }
      return times
    }
    var day = c.startOfDay(for: max(lower, start))
    var times: [Date] = []
    while day <= until {
      if rule == .daily || weekdays.contains(c.component(.weekday, from: day)) {
        for minute in Set(minutes).sorted() where (0..<1440).contains(minute) {
          let at = day.addingTimeInterval(Double(minute) * 60)
          if at >= max(lower, start) && at <= until { times.append(at) }
        }
      }
      day = Dates.day(day, plus: 1)
    }
    return times
  }
}

struct CareError: LocalizedError {
  var message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
extension Array where Element: Identifiable {
  mutating func put(_ item: Element) {
    if let i = firstIndex(where: { $0.id == item.id }) { self[i] = item } else { append(item) }
  }
}
