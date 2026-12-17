import LocalAuthentication
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

struct SettingsView: View {
  @Environment(CareStore.self) var store
  @Environment(FeedSync.self) var sync
  @AppStorage("applicationLock") var lock = false
  @State var authState = ""
  @State var importing = false
  @State var exporting = false
  @State var clear = false
  @State var replace = false
  @State var backup: BackupFile?
  @State var pending: Archive?
  @AppStorage("unscheduledAlerts") var failedAlerts = 0
  var d: Library { store.library }
  func preference<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> {
    Binding(
      get: { store.library.preferences[keyPath: key] },
      set: { v in store.perform { try store.update { $0.preferences[keyPath: key] = v } } })
  }
  var body: some View {
    Form {
      Section("家庭档案") {
        LabeledContent("宠物", value: "\(d.pets.count) 位")
        LabeledContent("记录", value: "\(d.entries.count) 条")
        LabeledContent(
          "照片与附件",
          value: ByteCountFormatter.string(
            fromByteCount: Int64(
              Dictionary(grouping: d.assets, by: \.fileName).values.reduce(0) {
                $0 + ($1.first?.size ?? 0)
              }), countStyle: .file))
        Picker("体重显示", selection: preference(\.weightUnit)) {
          Text("公斤").tag("公斤")
          Text("市斤").tag("市斤")
        }
      }
      Section("提醒与隐私") {
        Toggle("照护通知", isOn: preference(\.alerts))
        Button("检查或开启系统通知") {
          Task {
            _ = try? await ReminderService.shared.request()
            await status()
            await ReminderService.shared.sync(d)
          }
        }
        Text(authState).font(.footnote)
        Toggle("锁屏隐藏药名", isOn: preference(\.privateAlerts))
        Stepper("疫苗提前 \(d.preferences.leadDays) 天", value: preference(\.leadDays), in: 0...60)
        if let date = UserDefaults.standard.object(forKey: "reminderCoverage") as? Date {
          Text("最近一次排程已安排至 " + Dates.format(date)).font(.footnote)
        }
        if failedAlerts > 0 { Text("\(failedAlerts) 个通知等待下次重排").foregroundStyle(.red) }
        ForEach(d.activePets) { p in
          Toggle(
            p.name + "的提醒",
            isOn: Binding(
              get: { !d.preferences.mutedPets.contains(p.id) },
              set: { on in
                store.perform {
                  try store.update {
                    $0.preferences.mutedPets.removeAll { $0 == p.id }
                    if !on { $0.preferences.mutedPets.append(p.id) }
                  }
                }
              }))
        }
        Toggle(
          "使用设备身份验证解锁",
          isOn: Binding(
            get: { lock },
            set: { v in
              Task {
                do {
                  if try await LAContext().evaluatePolicy(
                    .deviceOwnerAuthentication, localizedReason: "更改爱宠记应用锁")
                  {
                    lock = v
                  }
                } catch { store.failure = "设备验证未完成。" }
              }
            }))
      }
      Section {
        NavigationLink("设备与同步") { DevicesView() }
        NavigationLink("家庭紧急联系人") { ContactsView() }
        NavigationLink("照护计划") { PlansView() }
        NavigationLink("家庭花费") { ExpensesView() }
      }
      Section("备份与导出") {
        ForEach(d.pets) { p in NavigationLink(p.name + "的导出与分享") { ShareCenter(pet: p) } }
        Button("导出完整备份") {
          store.perform {
            backup = BackupFile(data: try Archive(d, vault: store.media).encode())
            exporting = true
          }
        }
        Button("从备份恢复") { importing = true }
        Button("清除全部本地数据", role: .destructive) { clear = true }
      }
    }.pageList().navigationTitle("我的").task { await status() }
      .fileExporter(
        isPresented: $exporting, document: backup, contentType: .data,
        defaultFilename: "爱宠记-\(Dates.format(.now,"yyyyMMdd")).lovepetbackup"
      ) { r in
        if case .failure(let e) = r { store.failure = e.localizedDescription }
        backup = nil
      }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { r in
        store.perform {
          let url = try r.get()
          let access = url.startAccessingSecurityScopedResource()
          defer { if access { url.stopAccessingSecurityScopedResource() } }
          pending = try Archive.read(Data(contentsOf: url, options: .mappedIfSafe))
          replace = true
        }
      }
      .confirmationDialog(
        "用备份中的 \(pending?.library.pets.count ?? 0) 只宠物、\(pending?.library.entries.count ?? 0) 条记录替换当前档案？",
        isPresented: $replace, titleVisibility: .visible
      ) {
        Button("确认恢复", role: .destructive) {
          guard let pending else { return }
          changeData { try pending.restore(store) }
          self.pending = nil
        }
      }
      .confirmationDialog(
        "永久清除 \(d.pets.count) 只宠物、\(d.entries.count) 条记录、全部附件、设备连接和提醒？", isPresented: $clear,
        titleVisibility: .visible
      ) {
        Button("永久清除", role: .destructive) {
          changeData {
            try store.update { $0 = Library() }
            store.media.clean(keeping: [])
            lock = false
          }
        }
      }
  }
  func changeData(_ action: () throws -> Void) {
    let servers = Set(d.feeders.map(\.server))
    sync.stopAll()
    store.perform {
      try action()
      for server in servers.union(d.feeders.map(\.server)) { HomeKeys.remove(server) }
      UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }
    sync.watch(store)
  }
  func status() async {
    let settings = await UNUserNotificationCenter.current().notificationSettings()
    switch settings.authorizationStatus {
    case .denied: authState = "系统通知已关闭，可在 iPhone 设置中开启。"
    case .notDetermined: authState = "尚未申请系统通知。"
    default: authState = "系统通知已授权。"
    }
  }
}
struct ContactsView: View {
  @Environment(CareStore.self) var store
  @Environment(Router.self) var router
  var body: some View {
    List {
      if store.library.contacts.isEmpty {
        ContentUnavailableView(
          "保存常用电话", systemImage: "phone", description: Text("把常去医院和夜间急诊存在这里，离线也能查。"))
      }
      ForEach(store.library.contacts) { c in
        Section(c.role) {
          Text(c.name).font(.headline)
          if !c.phone.isEmpty {
            let cleaned = c.phone.filter { "0123456789+*#,".contains($0) }
            if let u = URL(string: "tel:" + cleaned), !cleaned.isEmpty {
              Link(c.phone, destination: u)
            }
          }
          if !c.address.isEmpty {
            Button(c.address) {
              var comp = URLComponents(string: "https://maps.apple.com/")!
              comp.queryItems = [URLQueryItem(name: "q", value: c.address)]
              if let u = comp.url { UIApplication.shared.open(u) }
            }.contextMenu { Button("复制地址") { UIPasteboard.general.string = c.address } }
          }
          if !c.hours.isEmpty { Text(c.hours) }
          if !c.note.isEmpty { Text(c.note) }
          Button("编辑联系人") { router.editor = .contact(c) }
        }
      }
      Button("添加联系人") { router.editor = .contact(Contact()) }
    }.pageList().navigationTitle("紧急联系")
  }
}
struct ContactEditor: View {
  @State var contact: Contact
  @Environment(CareStore.self) var store
  @Environment(\.dismiss) var dismiss
  var body: some View {
    Form {
      TextField("名称（必填）", text: $contact.name)
      Picker("身份", selection: $contact.role) {
        ForEach(["常去医院", "夜间急诊", "家人", "寄养或上门喂养", "其他"], id: \.self) { Text($0) }
      }
      TextField("电话（分机前加逗号）", text: $contact.phone).keyboardType(.phonePad)
      TextField("地址", text: $contact.address)
      TextField("营业时间", text: $contact.hours)
      TextField("备注", text: $contact.note, axis: .vertical)
      if store.library.contacts.contains(where: { $0.id == contact.id }) {
        Button("删除联系人", role: .destructive) {
          if store.perform({ try store.update { $0.contacts.removeAll { $0.id == contact.id } } }) {
            dismiss()
          }
        }
      }
    }.pageList().navigationTitle("联系人").toolbar {
      ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
      ToolbarItem(placement: .confirmationAction) {
        Button("保存") {
          if store.perform({ try store.update { $0.contacts.put(contact) } }) { dismiss() }
        }.disabled(contact.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
  }
}
