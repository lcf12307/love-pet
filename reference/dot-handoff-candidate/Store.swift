import Foundation
import Observation
import SwiftData

enum PetSchema: VersionedSchema {
  static var versionIdentifier = Schema.Version(1, 0, 0)
  static var models: [any PersistentModel.Type] { [Row.self] }

  @Model final class Row {
    @Attribute(.unique) var key: String
    var kind: String
    var payload: Data
    init(_ key: String, _ kind: String, _ payload: Data) {
      self.key = key
      self.kind = kind
      self.payload = payload
    }
  }
}
enum Migrations: SchemaMigrationPlan {
  static var schemas: [any VersionedSchema.Type] { [PetSchema.self] }
  static var stages: [MigrationStage] { [] }
}

@Observable @MainActor final class CareStore {
  private(set) var library = Library()
  var failure: String?
  var ready = false
  var revision = 0
  var handoffLedger = HandoffLedger()
  @ObservationIgnored private var context: ModelContext?
  @ObservationIgnored private var rows: [String: PetSchema.Row] = [:]
  @ObservationIgnored private let encoder = JSONEncoder()
  let media: MediaVault

  init(directory: URL) {
    media = MediaVault(directory: directory.appendingPathComponent("Media", isDirectory: true))
    do {
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: true,
        attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
      let schema = Schema(versionedSchema: PetSchema.self)
      let config = ModelConfiguration(
        schema: schema, url: directory.appendingPathComponent("Care.store"), cloudKitDatabase: .none
      )
      let container = try ModelContainer(
        for: schema, migrationPlan: Migrations.self, configurations: config)
      let db = ModelContext(container)
      db.autosaveEnabled = false
      context = db
      let decoder = JSONDecoder()
      for row in try db.fetch(FetchDescriptor<PetSchema.Row>()) {
        rows[row.key] = row
        switch row.kind {
        case "pet": library.pets.append(try decoder.decode(Pet.self, from: row.payload))
        case "entry": library.entries.append(try decoder.decode(Entry.self, from: row.payload))
        case "plan": library.plans.append(try decoder.decode(Plan.self, from: row.payload))
        case "mark": library.marks.append(try decoder.decode(Mark.self, from: row.payload))
        case "contact": library.contacts.append(try decoder.decode(Contact.self, from: row.payload))
        case "feeder": library.feeders.append(try decoder.decode(Feeder.self, from: row.payload))
        case "event": library.events.append(try decoder.decode(Dispense.self, from: row.payload))
        case "preferences":
          library.preferences = try decoder.decode(Preferences.self, from: row.payload)
        default: throw CareError("数据库包含较新版本的数据，请更新应用后再打开。")
        }
      }
      try library.validate()
      media.clean(keeping: library.assets)
      ready = true
    } catch { failure = "无法打开本地档案。原数据已保留。\n" + error.localizedDescription }
  }

  func update(_ edit: (inout Library) throws -> Void) throws {
    guard ready, let context else { throw CareError("本地档案暂时无法写入。") }
    var next = library
    try edit(&next)
    guard next != library else { return }
    var changedRows = rows
    func write<T: Encodable>(_ key: String, kind: String, value: T) throws {
      let bytes = try encoder.encode(value)
      if let row = rows[key] {
        row.payload = bytes
      } else {
        let row = PetSchema.Row(key, kind, bytes)
        context.insert(row)
        changedRows[key] = row
      }
    }
    func reconcile<T: Codable & Equatable & Identifiable>(_ kind: String, _ old: [T], _ new: [T])
      throws
    {
      guard old != new else { return }
      let oldByID = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
      let ids = Set(new.map(\.id))
      guard ids.count == new.count else { throw CareError("记录标识重复。") }
      for item in new where oldByID[item.id] != item {
        try write("\(kind)/\(item.id)", kind: kind, value: item)
      }
      for id in oldByID.keys where !ids.contains(id) {
        if let row = changedRows.removeValue(forKey: "\(kind)/\(id)") { context.delete(row) }
      }
    }
    do {
      try reconcile("pet", library.pets, next.pets)
      try reconcile("entry", library.entries, next.entries)
      try reconcile("plan", library.plans, next.plans)
      try reconcile("mark", library.marks, next.marks)
      try reconcile("contact", library.contacts, next.contacts)
      try reconcile("feeder", library.feeders, next.feeders)
      try reconcile("event", library.events, next.events)
      if library.preferences != next.preferences {
        try write("preferences", kind: "preferences", value: next.preferences)
      }
      try context.save()
      rows = changedRows
      library = next
      revision += 1
      handoffLedger.clearPreviews()
    } catch {
      context.rollback()
      throw error
    }
  }

  @discardableResult func perform(_ work: () throws -> Void) -> Bool {
    do {
      try work()
      return true
    } catch {
      failure = error.localizedDescription
      return false
    }
  }

  func setOutcome(
    _ item: Occurrence, _ outcome: Outcome?, movedTo: Date? = nil, entry: Entry? = nil,
    now: Date = Date()
  ) throws {
    try update { data in
      guard let index = data.plans.firstIndex(where: { $0.id == item.plan.id }),
        data.activePets.contains(where: { $0.id == item.plan.pet })
      else { throw CareError("计划或宠物已归档。") }
      let plan = data.plans[index]
      let old = data.marks.first { $0.id == item.id }
      if old?.outcome == outcome && old?.movedTo == movedTo { return }
      if outcome != nil, let old, [.done, .skipped].contains(old.outcome) { return }
      if let stopped = plan.stopped, now >= stopped, outcome != nil { throw CareError("此计划已停止。") }
      if let cost = old?.consumed, let stock = data.plans[index].stock {
        data.plans[index].stock = stock + cost
      }
      let deleted = Set(data.entries.filter { $0.occurrence == item.id }.map(\.id))
      data.entries.removeAll { $0.occurrence == item.id }
      for i in data.events.indices where data.events[i].meal.map(deleted.contains) == true {
        data.events[i].meal = nil
      }
      data.marks.removeAll { $0.id == item.id }
      guard let outcome else { return }
      var consumed: Double?
      if outcome == .done {
        var log =
          entry
          ?? Entry(
            pet: plan.pet, kind: plan.kind, date: now, title: plan.title, note: plan.note,
            amount: plan.amount, unit: plan.unit,
            category: plan.kind == .medicine ? plan.dose : plan.food)
        log.occurrence = item.id
        data.entries.put(log)
        if let stock = data.plans[index].stock, let cost = plan.costPerDose {
          consumed = min(max(stock, 0), cost)
          data.plans[index].stock = stock - (consumed ?? 0)
        }
      }
      data.marks.append(
        Mark(
          id: item.id, plan: plan.id, original: item.original, outcome: outcome,
          changed: now, movedTo: movedTo, consumed: consumed))
    }
  }

  func deletePet(_ id: UUID) throws {
    try update { d in
      let plans = Set(d.plans.filter { $0.pet == id }.map(\.id))
      let entries = Set(d.entries.filter { $0.pet == id }.map(\.id))
      d.pets.removeAll { $0.id == id }
      d.entries.removeAll { $0.pet == id }
      d.plans.removeAll { $0.pet == id }
      d.marks.removeAll { plans.contains($0.plan) }
      for i in d.feeders.indices where d.feeders[i].pet == id { d.feeders[i].pet = nil }
      for i in d.events.indices {
        if d.events[i].pet == id { d.events[i].pet = nil }
        if d.events[i].meal.map(entries.contains) == true { d.events[i].meal = nil }
      }
      d.preferences.mutedPets.removeAll { $0 == id }
    }
    media.clean(keeping: library.assets)
  }
}

extension Library {
  func validate() throws {
    func unique<T: Identifiable>(_ values: [T]) -> Bool {
      Set(values.map(\.id)).count == values.count
    }
    let petIDs = Set(pets.map(\.id))
    let planIDs = Set(plans.map(\.id))
    let entryIDs = Set(entries.map(\.id))
    guard unique(pets), unique(entries), unique(plans), unique(contacts), unique(feeders),
      unique(events), unique(marks),
      entries.allSatisfy({
        petIDs.contains($0.pet) && ($0.relatedVisit.map(entryIDs.contains) ?? true)
      }),
      plans.allSatisfy({
        petIDs.contains($0.pet) && $0.interval > 0 && $0.minutes.allSatisfy((0..<1440).contains)
      }),
      marks.allSatisfy({
        planIDs.contains($0.plan) && $0.id == Occurrence.key($0.plan, $0.original)
      }),
      feeders.allSatisfy({ f in
        (f.pet.map(petIDs.contains) ?? true)
          && (try? HomeAPI.origin(f.server.absoluteString)) == f.server
          && f.entity.range(of: "^[a-z0-9_]+\\.[a-z0-9_]+$", options: .regularExpression) != nil
      }),
      events.allSatisfy({
        ($0.pet.map(petIDs.contains) ?? true) && ($0.meal.map(entryIDs.contains) ?? true)
      }),
      assets.allSatisfy(MediaVault.isSafe)
    else { throw CareError("档案关联或附件清单无效。") }
  }
}
