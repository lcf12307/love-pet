import Foundation
import ImageIO

/// The companion reads an acknowledged save. It has no reference to the store or the feeder.
enum BafangMotion: String, CaseIterable {
  case idle = "01-sit"
  case left = "02-left-paw"
  case right = "03-right-paw"
  case spin = "04-spin"
  case food = "05-kibble"
  case snack = "06-treat"
  case bath = "07-bath"
  case nails = "08-claws"
  case vaccine = "09-vaccine"
  case heart = "10-heart"

  static let games: [Self] = [.left, .right, .spin, .heart]

  var title: String {
    switch self {
    case .idle: "等你来玩"
    case .left: "握左手"
    case .right: "握右手"
    case .spin: "转圈"
    case .food: "吃猫粮"
    case .snack: "吃零食"
    case .bath: "洗澡"
    case .nails: "剪指甲"
    case .vaccine: "打疫苗"
    case .heart: "抱爱心"
    }
  }

  func milliseconds(for frame: Int) -> Int {
    switch self {
    case .idle: [1800, 300, 120, 100, 180, 2100][frame]
    case .left, .right, .snack: 200
    case .spin: 167
    case .food: 250
    case .bath, .nails, .vaccine, .heart: 333
    }
  }

  var repetitions: Int {
    switch self {
    case .nails, .vaccine: 1
    case .spin: 4
    case .snack, .left, .right: 3
    default: 2
    }
  }

  static func reaction(
    to entry: Entry, corrected: Bool, selected: UUID?, activePets: [Pet], now: Date = .now
  ) -> Self? {
    guard !corrected, entry.date <= now, selected == nil || entry.pet == selected,
      activePets.contains(where: { $0.id == entry.pet && !$0.archived })
    else { return nil }
    switch entry.kind {
    case .meal:
      guard let amount = entry.amount, amount.isFinite, amount > 0 else { return nil }
      return entry.category.contains("零食") || entry.title.contains("零食") ? .snack : .food
    case .diary: return .heart
    case .bath: return .bath
    case .nails: return .nails
    case .vaccine: return .vaccine
    default: return nil
    }
  }
}

/// One decoded sheet per active motion. No network or frame-by-frame disk reads.
actor BafangArt {
  static let shared = BafangArt()
  private var last: (motion: BafangMotion, frames: [CGImage])?

  func frames(for motion: BafangMotion, in bundle: Bundle = .main) -> [CGImage] {
    if last?.motion == motion { return last?.frames ?? [] }
    let url = bundle.url(forResource: motion.rawValue, withExtension: "webp")
      ?? bundle.url(forResource: motion.rawValue, withExtension: "webp", subdirectory: "BafangArt")
    guard let url else { return [] }
    let frames = Self.decode(url)
    if frames.count == 6 { last = (motion, frames) }
    return frames
  }

  nonisolated static func decode(_ url: URL) -> [CGImage] {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(
        source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
      image.width == 1536, image.height == 1024
    else { return [] }
    return (0..<6).compactMap { index in
      image.cropping(to: CGRect(x: index % 3 * 512, y: index / 3 * 512, width: 512, height: 512))
    }
  }
}
