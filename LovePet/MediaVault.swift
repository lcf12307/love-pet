import CryptoKit
import ImageIO
import UIKit
import UniformTypeIdentifiers

struct MediaVault {
  let directory: URL
  static func isSafe(_ a: Asset) -> Bool {
    a.digest.count == 64
      && a.digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
      && ["jpg", "png", "heic", "heif", "gif", "tiff", "webp", "pdf", "avif", "bmp"].contains(
        a.suffix)
      && a.size > 0
  }
  func url(_ a: Asset) -> URL { directory.appendingPathComponent(a.fileName) }
  func ingest(_ data: Data, name: String) throws -> Asset {
    var captured: Date?
    let ext: String
    if let source = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetCount(source) > 0,
      let type = CGImageSourceGetType(source),
      let suffix = UTType(type as String)?.preferredFilenameExtension
    {
      ext = suffix == "jpeg" ? "jpg" : suffix
      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
      let exif = props?[kCGImagePropertyExifDictionary as String] as? [String: Any]
      if let stamp = exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        captured = f.date(from: stamp)
      }
    } else if data.starts(with: Data("%PDF-".utf8)),
      CGPDFDocument(CGDataProvider(data: data as CFData)!) != nil
    {
      ext = "pdf"
    } else {
      throw CareError("无法读取这份图片或 PDF，请重新选择。")
    }
    let a = Asset(
      digest: Self.hash(data), suffix: ext, size: data.count, originalName: name, captured: captured
    )
    try install(data, as: a)
    return a
  }
  static func hash(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  func install(_ data: Data, as a: Asset) throws {
    guard Self.isSafe(a), data.count == a.size, Self.hash(data) == a.digest else {
      throw CareError("附件校验失败。")
    }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = url(a)
    if let old = try? Data(contentsOf: file, options: .mappedIfSafe), Self.hash(old) == a.digest {
      return
    }
    try data.write(
      to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }
  func clean(keeping assets: [Asset]) {
    let validDigests = Set(assets.map(\.digest))
    let cached = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("CarePreviews")
    for file
      in (try? FileManager.default.contentsOfDirectory(at: cached, includingPropertiesForKeys: nil))
      ?? [] where !validDigests.contains(String(file.lastPathComponent.prefix(64)))
    {
      try? FileManager.default.removeItem(at: file)
    }
    let names = Set(assets.map(\.fileName))
    for file
      in (try? FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: nil)) ?? []
    where !names.contains(file.lastPathComponent) {
      try? FileManager.default.removeItem(at: file)
    }
  }
  func thumbnail(_ a: Asset, pixels: Int) -> UIImage? {
    guard a.suffix != "pdf" else { return nil }
    let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("CarePreviews")
    let target = cache.appendingPathComponent("\(a.digest)-\(pixels).jpg")
    if let existing = UIImage(contentsOfFile: target.path) { return existing }
    guard let src = CGImageSourceCreateWithURL(url(a) as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
      return nil
    }
    let ui = UIImage(cgImage: image)
    try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    try? ui.jpegData(compressionQuality: 0.86)?.write(
      to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    return ui
  }
  func sharePhoto(_ a: Asset) throws -> URL {
    guard let image = UIImage(contentsOfFile: url(a).path),
      let bytes = image.jpegData(compressionQuality: 0.92)
    else { throw CareError("无法导出照片。") }
    return try Exports.temporary(bytes, name: "成长照.jpg")
  }
}
