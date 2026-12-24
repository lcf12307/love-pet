import XCTest
@testable import LovePet

final class BafangTests: XCTestCase {
  func testArtIsPackagedAndAllSixtyFramesDecode() throws {
    XCTAssertEqual(BafangMotion.allCases.count, 10)
    for motion in BafangMotion.allCases {
      #if os(macOS)
      let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../LovePet/BafangArt/\(motion.rawValue).webp")
      #else
      let url = try XCTUnwrap(Bundle.main.url(forResource: motion.rawValue, withExtension: "webp")
        ?? Bundle.main.url(forResource: motion.rawValue, withExtension: "webp", subdirectory: "BafangArt"))
      #endif
      let frames = BafangArt.decode(url)
      XCTAssertEqual(frames.count, 6, motion.rawValue)
      XCTAssertTrue(frames.allSatisfy { $0.width == 512 && $0.height == 512 })
    }
  }

  func testAnimationTimingAndSafeInteractions() {
    XCTAssertEqual((0..<6).map { BafangMotion.idle.milliseconds(for: $0) },
                   [1800, 300, 120, 100, 180, 2100])
    XCTAssertEqual(BafangMotion.games, [.left, .right, .spin, .heart])
    for motion in BafangMotion.allCases where motion != .idle {
      let duration = (0..<6).map { motion.milliseconds(for: $0) }.reduce(0, +) * motion.repetitions
      XCTAssertTrue((1000...4200).contains(duration))
    }
    XCTAssertEqual(BafangMotion.vaccine.repetitions, 1)
    XCTAssertEqual(BafangMotion.nails.repetitions, 1)
  }

  func testOnlyNewAcknowledgedCareForAnActiveMatchingPetReacts() {
    let a = Pet(name: "Mochi"), b = Pet(name: "Pip")
    let pets = [a, b]
    let pairs: [(Kind, BafangMotion)] = [
      (.meal, .food), (.diary, .heart), (.bath, .bath), (.nails, .nails), (.vaccine, .vaccine),
    ]
    for (kind, motion) in pairs {
      let e = Entry(pet: a.id, kind: kind, amount: kind == .meal ? 10 : nil)
      XCTAssertEqual(BafangMotion.reaction(to: e, corrected: false, selected: a.id, activePets: pets), motion)
      XCTAssertEqual(BafangMotion.reaction(to: e, corrected: false, selected: nil, activePets: pets), motion)
      XCTAssertNil(BafangMotion.reaction(to: e, corrected: true, selected: a.id, activePets: pets))
      XCTAssertNil(BafangMotion.reaction(to: e, corrected: false, selected: b.id, activePets: pets))
      XCTAssertNil(BafangMotion.reaction(to: e, corrected: false, selected: nil, activePets: [b]))
    }
    let snack = Entry(pet: b.id, kind: .meal, amount: 5, category: "午后零食")
    XCTAssertEqual(BafangMotion.reaction(to: snack, corrected: false, selected: b.id, activePets: pets), .snack)
    let medicine = Entry(pet: b.id, kind: .medicine)
    XCTAssertNil(BafangMotion.reaction(to: medicine, corrected: false, selected: nil, activePets: pets))
  }

  func testFutureOrZeroQuantityCannotImplyFeeding() {
    let pet = Pet(name: "Mochi")
    let now = Date()
    for amount: Double? in [0, nil, -1, .infinity] {
      let meal = Entry(pet: pet.id, kind: .meal, date: now, amount: amount)
      XCTAssertNil(BafangMotion.reaction(to: meal, corrected: false, selected: nil, activePets: [pet], now: now))
    }
    let future = Entry(pet: pet.id, kind: .meal, date: now.addingTimeInterval(60), amount: 10)
    XCTAssertNil(BafangMotion.reaction(to: future, corrected: false, selected: nil, activePets: [pet], now: now))
  }
}
