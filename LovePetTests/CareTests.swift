import UIKit
import XCTest

@testable import LovePet

@MainActor final class CareTests: XCTestCase {
  func folder() -> URL { URL.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
  func testDailyDietSeparatesPetsSourcesAndUnits() {
    let pet = Pet(name: "八方"), other = Pet(name: "二宝")
    let now = Dates.calendar.startOfDay(for: Date()).addingTimeInterval(3600)
    let first = now.addingTimeInterval(-120)
    var library = Library()
    library.pets = [pet, other]
    library.entries = [
      Entry(pet: pet.id, kind: .meal, date: first, amount: 35, unit: "克"),
      Entry(pet: pet.id, kind: .meal, date: first, amount: 1, unit: "罐"),
      Entry(pet: pet.id, kind: .water, date: first, amount: 30, unit: "毫升"),
      Entry(pet: pet.id, kind: .water, date: now, amount: 25, unit: "毫升"),
      Entry(pet: other.id, kind: .water, date: now, amount: 99, unit: "毫升"),
      Entry(pet: pet.id, kind: .water, date: Dates.day(first, plus: -1), amount: 99, unit: "毫升")
    ]
    library.events = [
      Dispense(id: "out", feeder: "test", date: first, mode: .event, amount: 40, unit: "g", pet: pet.id),
      Dispense(id: "unassigned", feeder: "test", date: first, mode: .event, amount: 20, unit: "克"),
      Dispense(id: "total", feeder: "test", date: first, mode: .total, amount: 500, unit: "克"),
      Dispense(id: "first", feeder: "test", date: first, mode: .intake, amount: 2, unit: "克", pet: pet.id),
      Dispense(id: "last", feeder: "test", date: now, mode: .intake, amount: 5, unit: "克", pet: pet.id)
    ]
    let summary = library.dailyDiet(for: pet.id, now: now)
    XCTAssertEqual(summary.fed, ["克": 35, "罐": 1])
    XCTAssertEqual(summary.dispensed, ["克": 40])
    XCTAssertEqual(summary.water, 55)
    XCTAssertEqual(summary.intake?.amount, 5)
    XCTAssertEqual(library.dailyDiet(for: other.id, now: now).water, 99)
    XCTAssertNil(library.dailyDiet(for: pet.id, now: Dates.day(now, plus: 1)).water)
  }

  func testRoutineHistoryRemindersAndOlderEntryDecode() throws {
    let now = Date(), pet = Pet(name: "八方")
    let old = Entry(pet: pet.id, kind: .nails, date: Dates.day(now, plus: -4),
                    due: Dates.day(now, plus: 10), repeatDays: 14)
    var library = Library()
    library.pets = [pet]
    library.entries = [old]
    let draft = library.routineDraft(for: pet.id, kind: .nails, completed: now)
    XCTAssertEqual(draft.repeatDays, 14)
    var latest = draft
    latest.due = Dates.day(now, plus: 14)
    library.entries.append(latest)
    XCTAssertEqual(library.dueEntries.map(\.id), [latest.id])
    XCTAssertEqual(ReminderSchedule.alerts(library, now: now).count, 1)
    library.preferences.mutedPets = [pet.id]
    XCTAssertTrue(ReminderSchedule.alerts(library, now: now).isEmpty)
    latest.due = nil
    latest.repeatDays = nil
    library.entries[1] = latest
    XCTAssertTrue(library.dueEntries.isEmpty)
    library.entries.removeLast()
    XCTAssertEqual(library.dueEntries.map(\.id), [old.id])

    let legacy = Entry(pet: pet.id, kind: .groom)
    let data = try JSONEncoder().encode(legacy)
    XCTAssertEqual(try JSONDecoder().decode(Entry.self, from: data), legacy)
  }

  func testDoseIdempotenceStockSnoozeAndRestart() async throws {
    let dir = folder()
    let store = CareStore(directory: dir)
    let pet = Pet(name: "八方")
    let at = Dates.day(Date(), plus: 1).addingTimeInterval(28800)
    let plan = Plan(
      pet: pet.id, kind: .medicine, title: "按医嘱", start: at, rule: .once, dose: "遵处方", stock: 3,
      costPerDose: 1)
    try store.update {
      $0.pets.append(pet)
      $0.plans.append(plan)
    }
    let item = Occurrence(plan: plan, original: at)
    try store.setOutcome(item, .moved, movedTo: at.addingTimeInterval(600))
    XCTAssertEqual(
      ReminderSchedule.alerts(store.library, now: Date()).first?.date, at.addingTimeInterval(600))
    try store.setOutcome(item, .done)
    try store.setOutcome(item, .done)
    try store.setOutcome(item, .skipped)
    let reopened = CareStore(directory: dir)
    XCTAssertEqual(reopened.library.plans.first?.stock, 2)
    XCTAssertEqual(reopened.library.entries.count, 1)
    XCTAssertEqual(reopened.library.marks.first?.outcome, .done)
    try reopened.setOutcome(item, nil)
    XCTAssertEqual(reopened.library.plans.first?.stock, 3)
    XCTAssertTrue(reopened.library.entries.isEmpty)
  }
  func testHistoryRetryOfflineAndAttribution() async throws {
    let store = CareStore(directory: folder())
    let p = Pet(name: "一号")
    let other = Pet(name: "二号")
    let f = Feeder(
      server: URL(string: "https://ha.example")!, device: "feeder", entity: "event.dispense",
      name: "喂食器", mode: .event, unit: "份", amountAttribute: "portion", eventAttribute: "event_id")
    let now = Date()
    let sync = FeedSync()
    try store.update {
      $0.pets = [p, other]
      $0.feeders = [f]
    }
    func reading(_ id: String) -> FeedReading {
      FeedReading.parse(
        [
          "entity_id": f.entity, "state": "2026-12-02T12:34:00Z",
          "attributes": ["portion": 2, "event_id": id],
        ], for: f)!
    }
    try sync.merge(
      [reading("b"), reading("a")], binding: f, through: now, since: now.addingTimeInterval(-60),
      store: store)
    try sync.merge([reading("a")], binding: f, through: now, since: nil, store: store)
    XCTAssertEqual(store.library.events.count, 2)
    XCTAssertNil(store.library.events.first?.pet)
    XCTAssertTrue(store.library.entries.isEmpty)
    XCTAssertEqual(store.library.events.first?.unit, "份")
    XCTAssertEqual(store.library.feeders.first?.cursor, now)
    var total = f
    total.mode = .total
    let sum = FeedReading.parse(
      ["entity_id": f.entity, "state": "2026-12-02T12:34:00Z", "attributes": ["portion": 40]],
      for: total)
    XCTAssertEqual(sum?.entry?.mode, .total)
  }
  func testMediaBackupCorruptionAndCrossPetRestore() async throws {
    let first = CareStore(directory: folder())
    let destination = CareStore(directory: folder())
    let p = Pet(name: "八方")
    let q = Pet(name: "团团")
    let png = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).pngData { ctx in
      UIColor.yellow.setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
    }
    let asset = try first.media.ingest(png, name: "到家.png")
    let e = Entry(pet: p.id, kind: .diary, title: "到家", assets: [asset])
    try first.update {
      $0.pets = [p, q]
      $0.entries = [e, Entry(pet: q.id, kind: .meal, title: "晚餐", amount: 35, unit: "克")]
    }
    let archive = try Archive(first.library, vault: first.media)
    let copy = try Archive.read(archive.encode())
    try copy.restore(destination)
    XCTAssertEqual(destination.library, first.library)
    XCTAssertEqual(try Data(contentsOf: destination.media.url(asset)), png)
    var damaged = archive
    damaged.files[asset.fileName] = Data([0])
    XCTAssertThrowsError(try Archive.read(damaged.encode()))
    XCTAssertEqual(destination.library.entries.count, 2)
    let pdf = try Exports.diary(e, library: destination.library, vault: destination.media)
    XCTAssertTrue(try Data(contentsOf: pdf).starts(with: Data("%PDF".utf8)))
    XCTAssertTrue(
      String(decoding: Exports.csv([["=单元格", "a,b", "引号\""]]), as: UTF8.self).contains("'=单元格"))
  }
  func testRecurrenceEndArchiveAndLeadTime() async throws {
    let p = Pet(name: "周周")
    let start = Dates.day(Date(), plus: 0)
    var plan = Plan(
      pet: p.id, kind: .medicine, title: "早晚", start: start, end: start, minutes: [480, 1200],
      dose: "遵处方")
    XCTAssertEqual(plan.times(from: start, to: Dates.day(start, plus: 3)).count, 2)
    plan.rule = .interval
    plan.interval = 6
    XCTAssertEqual(plan.times(from: start, to: Dates.day(start, plus: 1)).count, 4)
    plan.stopped = start
    XCTAssertTrue(plan.times(from: start, to: Dates.day(start, plus: 1)).isEmpty)
    var lib = Library()
    lib.pets = [p]
    lib.entries = [Entry(pet: p.id, kind: .vaccine, title: "疫苗", due: Dates.day(start, plus: 20))]
    XCTAssertEqual(ReminderSchedule.alerts(lib, now: start).count, 1)
    lib.pets[0].archived = true
    XCTAssertTrue(ReminderSchedule.alerts(lib, now: start).isEmpty)
  }
}

private final class ReconnectFixture: FeederSource {
  var calls = 0
  var interrupt = true
  func currentState(_ binding: Feeder) async throws -> String { "在线" }
  func history(_ binding: Feeder, from: Date, to: Date) async throws -> [FeedReading] {
    calls += 1
    if calls == 2 && interrupt { throw URLError(.notConnectedToInternet) }
    let event = Dispense(
      id: "fixture-event", feeder: binding.entity, date: from, mode: .event, amount: 40, unit: "克")
    return [FeedReading(state: "40", entry: event)]
  }
}

extension CareTests {
  func testInterruptedHistoryResumesAtCommittedCursor() async throws {
    let directory = folder()
    let store = CareStore(directory: directory)
    let f = Feeder(
      server: URL(string: "https://ha.example")!, device: "fixture", entity: "event.meal",
      name: "试验设备", mode: .event, unit: "克")
    try store.update { $0.feeders = [f] }
    let source = ReconnectFixture()
    let sync = FeedSync(source: source)
    let now = Date()
    await sync.refresh(f, store: store, now: now)
    let partial = try XCTUnwrap(store.library.feeders.first?.cursor)
    XCTAssertLessThan(partial, now)
    let reopened = CareStore(directory: directory)
    XCTAssertEqual(reopened.library.feeders.first?.cursor, partial)
    source.interrupt = false
    await sync.refresh(reopened.library.feeders[0], store: reopened, now: now)
    XCTAssertEqual(reopened.library.feeders.first?.cursor, now)
    XCTAssertEqual(reopened.library.events.count, 1)
    XCTAssertTrue(reopened.library.entries.isEmpty)
  }
}
