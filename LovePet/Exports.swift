import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct BackupFile: FileDocument {
  static var readableContentTypes: [UTType] { [.data] }
  var data: Data
  init(data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws {
    guard let bytes = configuration.file.regularFileContents else { throw CareError("备份文件无法读取。") }
    data = bytes
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}
struct Archive: Codable {
  var version: Int
  var library: Library
  var files: [String: Data]
  init(_ library: Library, vault: MediaVault) throws {
    version = 1
    self.library = library
    files = [:]
    for a in library.assets where files[a.fileName] == nil {
      let bytes = try Data(contentsOf: vault.url(a), options: .mappedIfSafe)
      guard MediaVault.hash(bytes) == a.digest else { throw CareError("原件校验失败：" + a.originalName) }
      files[a.fileName] = bytes
    }
  }
  func encode() throws -> Data {
    let e = PropertyListEncoder()
    e.outputFormat = .binary
    return try e.encode(self)
  }
  static func read(_ bytes: Data) throws -> Archive {
    let a = try PropertyListDecoder().decode(Self.self, from: bytes)
    guard a.version == 1 else { throw CareError("此备份版本暂不支持。") }
    try a.library.validate()
    guard
      Set(a.library.marks.compactMap { $0.outcome == .done ? $0.id : nil })
        == Set(a.library.entries.compactMap(\.occurrence))
    else { throw CareError("计划打卡与记录不匹配。") }
    guard Set(a.library.assets.map(\.fileName)) == Set(a.files.keys) else {
      throw CareError("备份附件清单不匹配。")
    }
    for asset in a.library.assets {
      guard let data = a.files[asset.fileName], data.count == asset.size,
        MediaVault.hash(data) == asset.digest
      else { throw CareError("备份附件损坏。") }
    }
    return a
  }
  @MainActor func restore(_ store: CareStore) throws {
    for a in library.assets { try store.media.install(files[a.fileName]!, as: a) }
    try store.update { $0 = library }
    store.media.clean(keeping: library.assets)
  }
}
enum Exports {
  static func temporary(_ data: Data, name: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent(name)
    try data.write(to: url, options: [.atomic, .completeFileProtection])
    return url
  }
  static func csv(_ rows: [[String]]) -> Data {
    let lines = rows.map { row in
      row.map { value in
        let risk =
          value.trimmingCharacters(in: .whitespacesAndNewlines).first.map { "=+-@".contains($0) }
          ?? false
        return "\"" + (risk ? "'" : "") + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
      }.joined(separator: ",")
    }.joined(separator: "\r\n")
    return Data(("\u{feff}" + lines).utf8)
  }
  static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
  static func report(_ title: String, lines: [String], photos: [UIImage] = []) -> Data {
    UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
      var y: CGFloat = 0
      func start() {
        ctx.beginPage()
        y = 42
      }
      func draw(_ text: String, size: CGFloat, bold: Bool = false) {
        let at = NSAttributedString(
          string: text,
          attributes: [
            .font: bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size),
            .foregroundColor: UIColor.black,
          ])
        let framesetter = CTFramesetterCreateWithAttributedString(at)
        var index = 0
        while index < at.length {
          if y > 760 { start() }
          let room = 804 - y
          let path = CGPath(rect: CGRect(x: 0, y: 0, width: 511, height: room), transform: nil)
          let frame = CTFramesetterCreateFrame(
            framesetter, CFRange(location: index, length: 0), path, nil)
          let range = CTFrameGetVisibleStringRange(frame)
          guard range.length > 0 else {
            start()
            continue
          }
          let cg = ctx.cgContext
          cg.saveGState()
          cg.translateBy(x: 42, y: y + room)
          cg.scaleBy(x: 1, y: -1)
          CTFrameDraw(frame, cg)
          cg.restoreGState()
          let height = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, range, nil, CGSize(width: 511, height: CGFloat.greatestFiniteMagnitude),
            nil
          ).height
          y += ceil(height) + 10
          index += range.length
        }
      }
      start()
      draw(title, size: 28, bold: true)
      for photo in photos {
        let ratio = min(511 / photo.size.width, 300 / photo.size.height)
        let size = CGSize(width: photo.size.width * ratio, height: photo.size.height * ratio)
        if y + size.height > 804 { start() }
        photo.draw(in: CGRect(origin: CGPoint(x: 42, y: y), size: size))
        y += size.height + 12
      }
      for line in lines where !line.isEmpty { draw(line, size: 14) }
    }
  }
  static func diary(_ e: Entry, library: Library, vault: MediaVault) throws -> URL {
    let photos = e.assets.compactMap { vault.thumbnail($0, pixels: 1600) }
    return try temporary(
      report(
        e.heading,
        lines: [library.name(e.pet), Dates.format(e.date, "yyyy年M月d日"), e.category, e.note],
        photos: photos), name: "成长日记.pdf")
  }
  static func posterImage(_ data: Data) throws -> Data {
    guard let doc = CGPDFDocument(CGDataProvider(data: data as CFData)!), let page = doc.page(at: 1)
    else { throw CareError("无法生成海报。") }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 2
    format.opaque = true
    return UIGraphicsImageRenderer(size: Self.page.size, format: format).jpegData(
      withCompressionQuality: 0.92
    ) { ctx in
      UIColor.white.setFill()
      ctx.fill(Self.page)
      ctx.cgContext.translateBy(x: 0, y: Self.page.height)
      ctx.cgContext.scaleBy(x: 1, y: -1)
      ctx.cgContext.drawPDFPage(page)
    }
  }
}
struct ShareCenter: View {
  let pet: Pet
  @Environment(CareStore.self) var store
  @State var format = "就医摘要"
  @State var contacts = false
  @State var notes = true
  @State var location = ""
  @State var phone = ""
  @State var output: URL?
  let formats = ["就医摘要", "寄养交接", "中文 CSV", "寻宠启事 PDF", "寻宠启事图片"]
  var lost: Bool { format.hasPrefix("寻宠") }
  var entries: [Entry] {
    store.library.entries.filter { $0.pet == pet.id }.sorted { $0.date > $1.date }
  }
  var lines: [String] {
    var list = [pet.name + " · " + pet.subtitle, pet.color]
    if lost {
      list += ["走失地点 " + location, "联系电话 " + phone]
    } else {
      let rows = entries.filter { format != "就医摘要" || Kind.health.contains($0.kind) }
      list += rows.map {
        [
          Dates.format($0.date), $0.heading,
          $0.displayQuantity(store.library.preferences.weightUnit), $0.category, $0.practitioner,
          $0.lot, $0.due.map { "下次 " + Dates.format($0, "M月d日") } ?? "", notes ? $0.note : "",
        ].filter { !$0.isEmpty }.joined(separator: " · ")
      }
      list += store.library.plans.filter { $0.pet == pet.id && $0.stopped == nil }.map {
        "计划 · \($0.title) · \($0.dose) · \($0.rule.rawValue) "
          + $0.minutes.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }.joined(separator: "、")
      }
      if contacts { list += store.library.contacts.map { "\($0.role) · \($0.name) · \($0.phone)" } }
    }
    return list.filter { !$0.isEmpty }
  }
  var body: some View {
    Form {
      Picker("用途", selection: $format) { ForEach(formats, id: \.self) { Text($0) } }
      if lost {
        TextField("走失地点", text: $location)
        TextField("海报联系电话", text: $phone)
      } else {
        Toggle("包含备注", isOn: $notes)
        if format != "中文 CSV" { Toggle("包含紧急联系人", isOn: $contacts) }
      }
      Section("预览") { ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element) } }
      Button("生成文件") {
        store.perform {
          if format == "中文 CSV" {
            var rows = [["宠物", "日期", "类型", "名称", "数量", "单位", "分类", "兽医", "批号", "下次日期", "备注"]]
            rows += entries.map {
              [
                pet.name, Dates.format($0.date, "yyyy-MM-dd HH:mm"), $0.kind.rawValue, $0.heading,
                $0.cents.map { Dates.number(Double($0) / 100) } ?? $0.amount.map(Dates.number)
                  ?? "", $0.cents == nil ? $0.unit : "元", $0.category, $0.practitioner, $0.lot,
                $0.due.map { Dates.format($0, "yyyy-MM-dd") } ?? "", notes ? $0.note : "",
              ]
            }
            output = try Exports.temporary(Exports.csv(rows), name: "照护记录.csv")
          } else {
            let photos =
              pet.photo.flatMap { store.media.thumbnail($0, pixels: 1200) }.map { [$0] } ?? []
            let data = Exports.report(lost ? "寻找" + pet.name : format, lines: lines, photos: photos)
            output = try Exports.temporary(
              format == "寻宠启事图片" ? Exports.posterImage(data) : data,
              name: format + (format == "寻宠启事图片" ? ".jpg" : ".pdf"))
          }
        }
      }.disabled(lost && (location.isEmpty || phone.isEmpty))
      if let output { ShareLink("分享或存入文件", item: output) }
    }.pageList().navigationTitle("导出与分享").onChange(of: lines) { output = nil }.onChange(of: format)
    { output = nil }
  }
}
