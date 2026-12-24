import XCTest

@testable import LovePet

@MainActor final class RecentCareTests: XCTestCase {
  private var now: Date {
    Dates.calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 1))!
  }

  func testSevenLocalDaysIncludeMidnightButNotFutureOrEarlierRecords() {
    let pet = Pet(name: "八方")
    var library = Library(pets: [pet])
    let midnight = Dates.day(now, plus: 0)
    let oldest = Dates.day(now, plus: -6)
    library.entries = [
      Entry(pet: pet.id, kind: .diary, date: oldest.addingTimeInterval(-1)),
      Entry(pet: pet.id, kind: .diary, date: oldest),
      Entry(pet: pet.id, kind: .water, date: midnight.addingTimeInterval(-1)),
      Entry(pet: pet.id, kind: .meal, date: midnight),
      Entry(pet: pet.id, kind: .visit, date: now),
      Entry(pet: pet.id, kind: .medicine, date: now.addingTimeInterval(1)),
    ]
    library.events = [
      Dispense(id: "future", feeder: "a", date: now.addingTimeInterval(2), mode: .event, unit: "g")
    ]
    let today = RecentCare(library, selected: nil, day: nil, now: now)
    XCTAssertEqual(today.days.map { Dates.format($0, "M/d") }, [
      "12/27", "12/28", "12/29", "12/30", "12/31", "1/1", "1/2",
    ])
    XCTAssertEqual(today.day, midnight)
    XCTAssertEqual(today.records(.all).map(\.date), [now, midnight])
    let totals = today.days.map {
      RecentCare(library, selected: nil, day: $0, now: now).count(.all)
    }
    XCTAssertEqual(totals, [1, 0, 0, 0, 0, 1, 2])
    let rolled = RecentCare(library, selected: nil, day: oldest, now: Dates.day(now, plus: 1))
    XCTAssertEqual(rolled.day, Dates.day(now, plus: 1))
    XCTAssertTrue(rolled.records(.all).isEmpty)
  }

  func testOnlyAllPetsShowsUnassignedEventsAndNeitherShowsArchivedOrMissingPets() {
    let pet = Pet(name: "八方"), other = Pet(name: "二宝"), archived = Pet(name: "三宝", archived: true)
    var library = Library(pets: [pet, other, archived])
    let ids = [pet.id, other.id, archived.id, UUID()]
    for id in ids {
      library.entries.append(Entry(pet: id, kind: .diary, date: now))
      library.events.append(Dispense(
        id: id.uuidString, feeder: "a", date: now, mode: .event, amount: 3, unit: "份", pet: id))
    }
    library.events.append(Dispense(
      id: "shared", feeder: "a", date: now, mode: .total, amount: 55, unit: "g"))
    let all = RecentCare(library, selected: nil, day: nil, now: now)
    XCTAssertEqual(all.count(.all), 5)
    XCTAssertEqual(all.count(.manual), 2)
    XCTAssertEqual(all.count(.device), 3)
    let single = RecentCare(library, selected: pet.id, day: nil, now: now)
    XCTAssertEqual(single.count(.all), 2)
    guard case .manual(let entry) = single.records(.manual).first,
      case .device(let event, let linked) = single.records(.device).first
    else { return XCTFail("缺少当前宠物的记录") }
    XCTAssertEqual(entry.pet, pet.id)
    XCTAssertEqual(event.pet, pet.id)
    XCTAssertFalse(linked)
    XCTAssertEqual(Set(single.records(.all).map(\.id)).count, 2)
    for id in ids.suffix(2) {
      XCTAssertTrue(RecentCare(library, selected: id, day: nil, now: now).records(.all).isEmpty)
    }
  }

  func testLinkedEventsRemainDistinctAndValidateMealOwnerKindAndTime() {
    let pet = Pet(name: "八方"), other = Pet(name: "二宝")
    let meal = Entry(pet: pet.id, kind: .meal, date: now.addingTimeInterval(-60), amount: 20, unit: "克")
    let yesterday = Entry(pet: pet.id, kind: .meal, date: Dates.day(now, plus: -1))
    let future = Entry(pet: pet.id, kind: .meal, date: now.addingTimeInterval(20))
    let water = Entry(pet: pet.id, kind: .water, date: yesterday.date)
    let theirs = Entry(pet: other.id, kind: .meal, date: yesterday.date)
    var library = Library(pets: [pet, other], entries: [meal, yesterday, future, water, theirs])
    let links = [meal.id, yesterday.id, future.id, water.id, theirs.id, UUID()]
    library.events = links.enumerated().map { index, id in
      Dispense(id: String(index), feeder: "b", date: now.addingTimeInterval(-30 * Double(index)),
               mode: .event, amount: 25, unit: "g", pet: pet.id, meal: id, uncertain: index == 5)
    }
    let history = RecentCare(library, selected: nil, day: nil, now: now)
    XCTAssertEqual(history.count(.manual), 1)
    XCTAssertEqual(history.count(.device), 6)
    XCTAssertEqual(history.records(.all).map(\.date), history.records(.all).map(\.date).sorted(by: >))
    let linked = history.records(.device).compactMap { item -> String? in
      guard case .device(let event, true) = item else { return nil }
      return event.id
    }
    XCTAssertEqual(linked, ["0", "1"])
    guard case .device(let event, false) = history.records(.device).last else {
      return XCTFail("缺少待核对的设备上报")
    }
    XCTAssertTrue(event.uncertain)
    XCTAssertEqual(library.dailyDiet(for: pet.id, now: now).fed, ["克": 20])
  }

  func testChangingMealOwnerOnlyDetachesMismatchedReadings() {
    let a = Pet(name: "Mochi"), b = Pet(name: "Pip")
    var meal = Entry(pet: a.id, kind: .meal, date: now, amount: 10)
    let reading = Dispense(id: "first", feeder: "local", date: now, mode: .event,
                           unit: "g", pet: a.id, meal: meal.id)
    var library = Library(pets: [a, b], entries: [meal], events: [reading])
    XCTAssertEqual(library.validMeal(meal.id, for: a.id), meal.id)
    library.saveEntry(meal)
    XCTAssertEqual(library.events.first?.meal, meal.id)
    meal.pet = b.id
    library.saveEntry(meal)
    XCTAssertNil(library.events.first?.meal)
    XCTAssertEqual(library.events.first?.pet, a.id)
    XCTAssertNil(library.validMeal(meal.id, for: a.id))
    XCTAssertEqual(library.validMeal(meal.id, for: b.id), meal.id)
    XCTAssertEqual(library.entries.count, 1)
  }
}
