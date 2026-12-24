import AVFoundation
import CareGuides
import Charts
import PhotosUI
import QuickLook
import SwiftUI

struct AssetImage: View {
  @Environment(CareStore.self) var store
  let asset: Asset
  var pixels = 480
  @State private var image: UIImage?
  var body: some View {
    Group {
      if let image {
        Image(uiImage: image).resizable().scaledToFit()
      } else {
        Image(systemName: asset.suffix == "pdf" ? "doc.richtext" : "photo").foregroundStyle(
          .secondary)
      }
    }.task(id: asset.fileName) {
      let vault = store.media
      image = await Task.detached { vault.thumbnail(asset, pixels: pixels) }.value
    }
  }
}
struct AssetPicker: View {
  @Environment(CareStore.self) var store
  @Binding var assets: [Asset]
  var single = false
  var documents = false
  var busy: Binding<Bool> = .constant(false)
  @State private var photos: [PhotosPickerItem] = []
  @State private var camera = false
  @State private var importing = false
  @State private var loading = false
  @State private var issue = ""
  var body: some View {
    ForEach(Array(assets.enumerated()), id: \.element.id) { i, a in
      HStack {
        AssetImage(asset: a).frame(width: 56, height: 54)
        Text(i == 0 && !documents ? "封面" : a.originalName).lineLimit(2)
        Spacer()
        if i > 0 {
          Button {
            assets.swapAt(i, i - 1)
          } label: {
            Image(systemName: "arrow.up")
          }.accessibilityLabel("前移").buttonStyle(.borderless)
        }
        Button(role: .destructive) {
          assets.removeAll { $0.id == a.id }
        } label: {
          Image(systemName: "minus.circle")
        }.buttonStyle(.borderless).accessibilityLabel("移除附件")
      }
    }
    PhotosPicker(
      selection: $photos, maxSelectionCount: single ? 1 : 20, selectionBehavior: .ordered,
      matching: .images
    ) { Label("从相册选择", systemImage: "photo.on.rectangle") }
    .disabled(loading).onChange(of: photos) { _, items in
      guard !items.isEmpty else { return }
      loading = true
      busy.wrappedValue = true
      Task {
        defer {
          photos = []
          loading = false
          busy.wrappedValue = false
        }
        for item in items {
          do {
            guard let bytes = try await item.loadTransferable(type: Data.self) else {
              throw CareError("照片下载失败，请重试。")
            }
            try append(bytes, "相册照片")
          } catch { issue = error.localizedDescription }
        }
      }
    }
    Button {
      Task {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
          issue = "此设备没有可用相机，可以从相册添加。"
          return
        }
        if await AVCaptureDevice.requestAccess(for: .video) {
          camera = true
        } else {
          issue = "相机权限已关闭，可从相册添加，或前往系统设置开启。"
        }
      }
    } label: {
      Label("拍照", systemImage: "camera")
    }
    if documents { Button("选择病历照片或 PDF") { importing = true } }
    if loading { ProgressView("正在导入照片") }
    if !issue.isEmpty { Text(issue).font(.footnote).foregroundStyle(.red) }
    Color.clear.frame(height: 0).listRowInsets(EdgeInsets())
      .fullScreenCover(isPresented: $camera) {
        CameraCapture { data in
          camera = false
          if let data {
            do { try append(data, "拍摄照片") } catch { issue = error.localizedDescription }
          }
        }.ignoresSafeArea()
      }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.image, .pdf]) { result in
        do {
          let url = try result.get()
          let access = url.startAccessingSecurityScopedResource()
          defer { if access { url.stopAccessingSecurityScopedResource() } }
          try append(Data(contentsOf: url), url.lastPathComponent)
        } catch { issue = error.localizedDescription }
      }
  }
  func append(_ bytes: Data, _ name: String) throws {
    let a = try store.media.ingest(bytes, name: name)
    if single { assets = [a] } else { assets.append(a) }
  }
}
struct PetEditor: View {
  @Environment(CareStore.self) var store
  @Environment(\.dismiss) var dismiss
  @State var importingMedia = false
  @State var pet: Pet
  var body: some View {
    Form {
      Section("基本资料") {
        TextField("名字（必填）", text: $pet.name).accessibilityIdentifier("pet.name")
        Picker("物种", selection: $pet.species) {
          ForEach(["猫", "狗", "兔", "鸟", "其他"], id: \.self) { Text($0) }
        }
        TextField("品种", text: $pet.breed)
        TextField("毛色与特征", text: $pet.color)
        Picker("性别", selection: $pet.sex) { ForEach(["未知", "公", "母"], id: \.self) { Text($0) } }
        Toggle("已绝育", isOn: $pet.neutered)
      }
      Section("纪念日") {
        OptionalDay(label: "生日", date: $pet.birthday)
        if pet.birthday != nil { Toggle("年龄为估算", isOn: $pet.estimatedAge) }
        OptionalDay(label: "到家日", date: $pet.arrived)
      }
      Section("身份信息") {
        TextField("芯片编号", text: $pet.chip)
        TextField("犬证编号及签发地", text: $pet.license)
        OptionalDay(label: "犬证到期", date: $pet.licenseExpiry)
      }
      Section("头像") {
        AssetPicker(
          assets: Binding(get: { pet.photo.map { [$0] } ?? [] }, set: { pet.photo = $0.first }),
          single: true, busy: $importingMedia)
      }
    }.pageList().navigationTitle("宠物档案").toolbar {
      ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
      ToolbarItem(placement: .confirmationAction) {
        Button("保存") {
          pet.name = pet.name.trimmingCharacters(in: .whitespacesAndNewlines)
          if store.perform({ try store.update { $0.pets.put(pet) } }) { dismiss() }
        }.disabled(
          importingMedia || pet.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
  }
}
struct OptionalDay: View {
  let label: String
  @Binding var date: Date?
  var body: some View {
    Toggle(label, isOn: Binding(get: { date != nil }, set: { date = $0 ? Date() : nil }))
    if let value = date {
      DatePicker(
        label, selection: Binding(get: { date ?? value }, set: { date = $0 }),
        displayedComponents: .date)
    }
  }
}
struct EntryEditor: View {
  @Environment(CareStore.self) var store
  @Environment(Router.self) var router
  @Environment(\.dismiss) var dismiss
  @State var importingMedia = false
  @State var entry: Entry
  @State private var selectedPet: UUID?
  @State var quantity: String
  @State var visitCost: String = ""
  @State private var intervalDays = ""
  @State private var intervalDrafts: [UUID: String] = [:]
  @State var issue = ""
  let startWithCamera: Bool
  @State private var cameraOpen = false
  @State private var attemptedCamera = false
  init(entry: Entry, startWithCamera: Bool = false, choosePet: Bool = false) {
    self.startWithCamera = startWithCamera
    var e = entry
    if e.kind == .weight && e.unit == "克" {
      e.amount = e.amount.map { $0 / 1000 }
      e.unit = "公斤"
    }
    if e.unit.isEmpty { e.unit = e.kind.units.first ?? "" }
    _entry = State(initialValue: e)
    _intervalDays = State(initialValue: e.repeatDays.map(String.init) ?? "")
    _selectedPet = State(initialValue: choosePet ? nil : e.pet)
    _quantity = State(
      initialValue: e.cents.map { Dates.number(Double($0) / 100) } ?? e.amount.map(Dates.number)
        ?? "")
  }
  var body: some View {
    Form {
      Section {
        if entry.occurrence != nil {
          LabeledContent("宠物", value: store.library.name(entry.pet))
          Label("来自照护计划", systemImage: "calendar")
        } else {
          Picker("宠物", selection: $selectedPet) {
            Text("请选择宠物").tag(nil as UUID?).disabled(true)
            ForEach(store.library.pets.filter { !$0.archived || $0.id == selectedPet }) {
              Text($0.name).tag(Optional($0.id))
            }
          }.accessibilityIdentifier("entry.pet")
        }
        DatePicker(entry.kind.isRoutine ? "实际完成" : "发生时间", selection: $entry.date)
        if entry.occurrence == nil {
          TextField(entry.kind == .diary ? "日记标题" : "名称", text: $entry.title)
            .accessibilityIdentifier("entry.title")
        }
      }
      if !entry.kind.units.isEmpty {
        Section(entry.kind == .water ? "实测或估计喝水量" : "数值") {
          TextField("实际数值", text: $quantity).keyboardType(.decimalPad)
              .accessibilityIdentifier("entry.quantity")
          if entry.kind.units.count > 1 {
            Picker("单位", selection: $entry.unit) {
              ForEach(entry.kind.units, id: \.self) { Text($0) }
            }
          } else {
            Text(entry.unit)
          }
        }
      }
      switch entry.kind {
      case .vaccine, .parasite, .visit, .medicine:
        Section("医疗记录") {
          if entry.kind == .vaccine {
            Menu("常见名称") {
              ForEach(["猫三联", "犬联苗", "狂犬疫苗"], id: \.self) { name in
                Button(name) { entry.title = name }
              }
            }
            NavigationLink("阅读初免教程") { CareGuideArticle(id: "vaccine") }
          }
          if entry.kind == .parasite { TextField("体内、体外或内外同驱", text: $entry.category) }
          if entry.kind == .medicine {
            TextField("医嘱剂量与单位", text: $entry.category)
            NavigationLink("阅读用药教程") { CareGuideArticle(id: "meds") }
          }
          TextField("医院或兽医", text: $entry.practitioner)
          if entry.kind == .vaccine || entry.kind == .parasite { TextField("批号", text: $entry.lot) }
          OptionalDay(label: "下次到期或复诊", date: $entry.due)
          if entry.kind == .visit {
            TextField("就诊费用（元）", text: $visitCost).keyboardType(.decimalPad)
          }
        }
      case .symptom:
        Section("观察") {
          Picker("程度", selection: $entry.category) {
            ForEach(["", "轻微", "中等", "严重"], id: \.self) { Text($0.isEmpty ? "未填写" : $0).tag($0) }
          }
        }
      case .expense: TextField("分类，如食品、医疗、洗护", text: $entry.category)
      case .diary: TextField("里程碑，如第一次到家", text: $entry.category)
      case .meal: TextField("食品及餐别", text: $entry.category)
      default: EmptyView()
      }
      if entry.kind.isRoutine {
        Section("下次提醒") {
          TextField("间隔天数（可留空）", text: $intervalDays)
            .keyboardType(.numberPad)
            .accessibilityIdentifier("entry.repeatDays")
          if let days = Int(intervalDays), (1...3650).contains(days) {
            LabeledContent("按本次完成时间计算", value: Dates.format(Dates.day(entry.date, plus: days), "M月d日"))
          }
        }
      }
      Section(entry.kind == .diary ? "写下今天" : "备注") {
        TextField("写几句话", text: $entry.note, axis: .vertical).lineLimit(3...8)
          .accessibilityIdentifier("entry.note")
      }
      if entry.kind == .diary || Kind.health.contains(entry.kind) {
        Section(entry.kind == .diary ? "成长照片" : "附件") {
          AssetPicker(assets: $entry.assets, documents: entry.kind != .diary, busy: $importingMedia)
        }
      }
    }.pageList()
      .safeAreaInset(edge: .top, spacing: 0) {
        if !issue.isEmpty {
          Text(issue).font(.footnote).foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding().background(Ink.page)
            .accessibilityIdentifier("entry.issue")
        }
      }
      .navigationTitle((store.library.entries.contains { $0.id == entry.id } ? "修正" : "记") + entry.kind.rawValue)
      .toolbar {
      ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
      ToolbarItem(placement: .confirmationAction) {
        Button("保存") { save() }.disabled(importingMedia || selectedPet == nil)
      }
    }.onChange(of: selectedPet) { old, new in
      guard entry.kind.isRoutine,
        !store.library.entries.contains(where: { $0.id == entry.id }) else { return }
      if let old { intervalDrafts[old] = intervalDays }
      guard let new else { intervalDays = ""; return }
      let prior = store.library.latestRoutine(for: new, kind: entry.kind)?.repeatDays
      intervalDays = intervalDrafts[new] ?? prior.map(String.init) ?? ""
    }.task(id: selectedPet) {
      guard startWithCamera, selectedPet != nil, !attemptedCamera else { return }
      attemptedCamera = true
      if UIImagePickerController.isSourceTypeAvailable(.camera),
        await AVCaptureDevice.requestAccess(for: .video)
      {
        cameraOpen = true
      } else {
        issue = "当前相机不可用，仍可写下日记或从相册选择照片。"
      }
    }.fullScreenCover(isPresented: $cameraOpen) {
      CameraCapture { bytes in
        cameraOpen = false
        if let bytes {
          do { entry.assets.append(try store.media.ingest(bytes, name: "成长照")) } catch {
            issue = error.localizedDescription
          }
        }
      }.ignoresSafeArea()
    }.onAppear {
      if let c = store.library.entries.first(where: { $0.relatedVisit == entry.id })?.cents {
        visitCost = Dates.number(Double(c) / 100)
      }
    }
  }
  func save() {
    do {
      guard let selectedPet else { throw CareError("请先选择宠物。") }
      var e = entry
      e.pet = selectedPet
      let previous = store.library.entries.first { $0.id == e.id }
      if e.kind.isRoutine {
        guard e.date <= Date() else { throw CareError("请填写已经完成的时间。") }
        let input = intervalDays.trimmingCharacters(in: .whitespacesAndNewlines)
        let days = Int(input)
        guard input.isEmpty || days.map({ (1...3650).contains($0) }) == true else {
          throw CareError("间隔请填写 1 至 3650 天，或留空。")
        }
        e.repeatDays = days
        e.due = days.map { Dates.day(e.date, plus: $0) }
      }
      if !e.kind.units.isEmpty {
        let allowsZero = e.kind == .meal || e.kind == .water
        guard let n = Double(quantity), n.isFinite, n < 100_000_000,
          allowsZero ? n >= 0 : n > 0
        else {
          throw CareError(allowsZero ? "请填写有效的实际数量，可填 0。" : "请填写有效的正数。")
        }
        if e.kind == .condition && (n.rounded() != n || !(1...9).contains(n)) {
          throw CareError("体况评分为 1 至 9 的整数。")
        }
        if e.kind == .expense {
          e.cents = Int((n * 100).rounded())
        } else if e.kind == .weight {
          e.amount = n * (e.unit == "市斤" ? 500 : 1000)
          e.unit = "克"
        } else {
          e.amount = n
        }
      }
      if [.medicine, .vaccine, .parasite, .symptom].contains(e.kind)
        && e.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        throw CareError("请填写名称。")
      }
      if e.kind == .diary && e.assets.isEmpty
        && (e.title + e.note).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        throw CareError("请添加一张照片或写一句话。")
      }
      try store.update { d in
        guard d.pets.contains(where: { $0.id == e.pet && (!$0.archived || previous?.pet == e.pet) })
        else { throw CareError("这只宠物已归档或移除，请重新选择。") }
        if e.occurrence != nil {
          guard let current = d.entries.first(where: { $0.id == e.id }),
            current.occurrence == e.occurrence, current.pet == e.pet
          else { throw CareError("这次打卡已变更，请重新打开记录。") }
        }
        d.saveEntry(e)
        if e.kind == .visit {
          var fee = d.entries.first { $0.relatedVisit == e.id } ?? Entry(pet: e.pet, kind: .expense)
          if visitCost.isEmpty {
            d.entries.removeAll { $0.relatedVisit == e.id }
          } else {
            guard let n = Double(visitCost), n.isFinite, n >= 0, n < 100_000_000 else {
              throw CareError("请核对就诊费用。")
            }
            fee.pet = e.pet
            fee.date = e.date
            fee.cents = Int((100 * n).rounded())
            fee.title = e.heading
            fee.category = "医疗"
            fee.relatedVisit = e.id
            d.entries.put(fee)
          }
        }
      }
      if e.due != nil && store.library.preferences.alerts {
        Task {
          _ = try? await ReminderService.shared.request()
          await ReminderService.shared.sync(store.library)
        }
      }
      router.savedRecord = SavedRecord(e, petName: store.library.name(e.pet), corrected: previous != nil)
      dismiss()
    } catch { issue = error.localizedDescription }
  }
}
struct EntryRow: View {
  let e: Entry
  @Environment(CareStore.self) var store
  var body: some View {
    HStack {
      Image(systemName: e.kind.icon).frame(width: 26)
      VStack(alignment: .leading) {
        Text(e.heading).font(.headline)
        Text(store.library.name(e.pet) + " · " + Dates.format(e.date)).font(.caption)
          .foregroundStyle(.secondary)
      }
      Spacer()
      Text(e.displayQuantity(store.library.preferences.weightUnit)).font(.subheadline)
    }
  }
}
extension Entry {
  func displayQuantity(_ preference: String) -> String {
    if let grams {
      return Dates.number(grams / (preference == "市斤" ? 500 : 1000)) + " " + preference
    }
    return quantity
  }
}
struct EntryDetail: View {
  let id: UUID
  var presentedFromSave = false
  @Environment(CareStore.self) var store
  @Environment(Router.self) var router
  @State var preview: URL?
  @State var share: URL?
  @State var deleting = false
  @Environment(\.dismiss) var dismiss
  var body: some View {
    if let e = store.library.entries.first(where: { $0.id == id }) {
      List {
        Section {
          Text(e.heading).font(.title.bold())
          LabeledContent("宠物", value: store.library.name(e.pet))
          LabeledContent("时间", value: Dates.format(e.date, "yyyy年M月d日 HH:mm"))
          if let occurrence = e.occurrence,
            let mark = store.library.marks.first(where: { $0.id == occurrence })
          {
            LabeledContent("计划原定", value: Dates.format(mark.original))
          }
          if !e.quantity.isEmpty { Text(e.displayQuantity(store.library.preferences.weightUnit)) }
          ForEach(
            [e.category, e.practitioner, e.lot, e.note].filter { !$0.isEmpty }.indices, id: \.self
          ) { i in Text([e.category, e.practitioner, e.lot, e.note].filter { !$0.isEmpty }[i]) }
          if let due = e.due { LabeledContent("下次到期", value: Dates.format(due, "yyyy年M月d日")) }
        }
        ForEach(e.assets) { a in
          Button {
            preview = store.media.url(a)
          } label: {
            if a.suffix == "pdf" {
              Label(a.originalName, systemImage: "doc")
            } else {
              AssetImage(asset: a, pixels: 960).frame(maxWidth: .infinity)
            }
          }
        }
        if e.kind == .diary {
          Button("分享这一篇") {
            store.perform {
              share = try Exports.diary(e, library: store.library, vault: store.media)
            }
          }
        }
        if let share { ShareLink("发送文件", item: share) }
      }.pageList().quickLookPreview($preview).navigationTitle(e.kind.rawValue)
        .toolbar {
          if e.occurrence == nil || Kind.care.contains(e.kind) {
            if presentedFromSave {
              NavigationLink("修正记录") { EntryEditor(entry: e) }
            } else {
              Button("修正记录") { router.editor = .entry(e) }
            }
          }
          if e.occurrence == nil {
            Menu {
              Button("删除记录", role: .destructive) { deleting = true }
            } label: {
              Label("记录操作", systemImage: "ellipsis.circle")
            }
          }
        }
        .confirmationDialog("删除这条记录和仅由它引用的附件？", isPresented: $deleting, titleVisibility: .visible) {
          Button("删除", role: .destructive) {
            if store.perform({
              try store.update { d in
                let ids = Set(
                  d.entries.filter { $0.id == e.id || $0.relatedVisit == e.id }.map(\.id))
                d.entries.removeAll { ids.contains($0.id) }
                for i in d.events.indices where d.events[i].meal.map(ids.contains) == true {
                  d.events[i].meal = nil
                }
              }
              store.media.clean(keeping: store.library.assets)
            }) {
              dismiss()
            }
          }
        }
    } else {
      ContentUnavailableView("记录已移除", systemImage: "tray")
    }
  }
}
