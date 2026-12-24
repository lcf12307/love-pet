import SafariServices
import SwiftUI

struct LoginBrowser: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: Context) -> SFSafariViewController {
    SFSafariViewController(url: url)
  }
  func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}
struct DevicesView: View {
  @Environment(CareStore.self) var store
  @Environment(FeedSync.self) var sync
  @State var adding = false
  var body: some View {
    List {
      Section {
        if store.library.feeders.isEmpty {
          ContentUnavailableView(
            "连接家中的喂食器", systemImage: "antenna.radiowaves.left.and.right",
            description: Text("从 Home Assistant 读取小米等设备已经上报的记录。"))
        }
        ForEach(store.library.feeders) { f in
          VStack(alignment: .leading, spacing: 6) {
            Text(f.name).font(.headline)
            Text(f.entity).font(.caption)
            Text(f.mode.rawValue + " · " + store.library.name(f.pet))
            if let date = f.cursor { Text("历史查询至 " + Dates.format(date)) }
            if let start = f.coverageStart { Text("查询起点 " + Dates.format(start)) }
            if !f.lastState.isEmpty { Text("设备状态 " + f.lastState) }
            Text(sync.messages[f.id] ?? f.gap).font(.footnote).foregroundStyle(.secondary)
            Button(sync.busy.contains(f.id) ? "同步中" : "立即同步") {
              Task { await sync.refresh(f, store: store) }
            }.disabled(sync.busy.contains(f.id))
          }.swipeActions {
            Button("解除绑定", role: .destructive) {
              sync.stop(f.id)
              store.perform {
                try store.update { $0.feeders.removeAll { $0.id == f.id } }
                if !store.library.feeders.contains(where: { $0.server == f.server }) {
                  HomeKeys.remove(f.server)
                }
              }
            }
          }
        }
        Button("连接 Home Assistant") { adding = true }
      }
      Section("设备记录") {
        ForEach(store.library.events.sorted { $0.date > $1.date }) { e in
          NavigationLink {
            FeedEventEditor(id: e.id)
          } label: {
            VStack(alignment: .leading) {
              Text(e.mode.rawValue + " · " + (e.amount.map(Dates.number) ?? "数量未上报") + " " + e.unit)
              Text(
                Dates.format(e.date) + " · " + store.library.name(e.pet)
                  + (e.meal == nil ? "" : " · 已关联餐次")
              ).font(.caption)
            }
          }
        }
      }
    }.pageList().navigationTitle("设备与同步").sheet(isPresented: $adding) {
      NavigationStack { BindingEditor() }
    }
  }
}
struct BindingEditor: View {
  @Environment(CareStore.self) var store
  @Environment(\.dismiss) var dismiss
  @State var link = ""
  @State var device = ""
  @State var entity = ""
  @State var name = ""
  @State var unit = "克"
  @State var amountField = ""
  @State var timeField = ""
  @State var idField = ""
  @State var token = ""
  @State var manualToken = false
  @State var issue = ""
  @State var working = false
  @State var mode = FeedMode.event
  @State var pet: UUID?
  @State var entities: [String] = []
  @State var login = HomeLogin()
  var body: some View {
    Form {
      Section("家庭平台") {
        TextField("HTTPS 地址或 HA 设备页链接", text: $link).autocorrectionDisabled()
          .textInputAutocapitalization(.never).keyboardType(.URL)
        Button("在 HA 登录页授权") {
          perform {
            let server = try HomeAPI.origin(link)
            login.begin(server)
          }
        }
        DisclosureGroup("已有本机测试令牌", isExpanded: $manualToken) {
          SecureField("访问令牌", text: $token)
          Button("保存到本机钥匙串") {
            perform {
              guard !token.isEmpty else { throw CareError("请填写令牌。") }
              let server = try HomeAPI.origin(link)
              try HomeKeys.write(ConnectionToken(access: token), server: server)
              token = ""
              manualToken = false
              issue = "连接信息已保存"
            }
          }
        }
        if login.connected { Text("授权已保存") }
        if let error = login.error { Text(error).foregroundStyle(.red) }
        Text("应用查询状态、订阅和历史。授权范围由你的 HA 账户决定。").font(.footnote)
      }
      Section("选择设备") {
        TextField("设备注册 ID", text: $device).textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        Button("读取该设备的实体") {
          Task {
            working = true
            defer { working = false }
            do {
              entities = try await HomeAPI.entities(HomeAPI.origin(link), device: device)
              issue = entities.isEmpty ? "未找到实体，可手动填写。" : ""
            } catch { issue = error.localizedDescription }
          }
        }.disabled(working || device.isEmpty)
        if !entities.isEmpty {
          Menu("选择实体") { ForEach(entities, id: \.self) { e in Button(e) { entity = e } } }
        }
        TextField("实体 ID，例如 event.feeder", text: $entity).textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        TextField("显示名称", text: $name)
        Picker("实体含义", selection: $mode) {
          ForEach(FeedMode.allCases, id: \.self) { Text($0.rawValue) }
        }
        if mode != .status {
          TextField("设备原始单位", text: $unit)
          TextField("数量属性（默认取实体值）", text: $amountField)
          TextField("事件时间属性（可选）", text: $timeField)
          TextField("稳定事件 ID 属性（可选）", text: $idField)
        }
        Picker("喂养归属", selection: $pet) {
          Text("共用设备，逐餐确认").tag(nil as UUID?)
          ForEach(store.library.activePets) { Text($0.name).tag(Optional($0.id)) }
        }
        Text("逐次出粮应选择实际出粮完成实体。日累计、食盆估重、计划开关请选择对应含义。").font(.footnote)
      }
      if !issue.isEmpty { Text(issue) }
      Button("保存绑定") {
        perform {
          let server = try HomeAPI.origin(link)
          _ = try HomeKeys.read(server)
          let key = entity.trimmingCharacters(in: .whitespacesAndNewlines)
          guard key.range(of: "^[a-z0-9_]+\\.[a-z0-9_]+$", options: .regularExpression) != nil
          else { throw CareError("请填写有效的实体 ID。") }
          let f = Feeder(
            server: server, device: device, entity: key, name: name.isEmpty ? key : name,
            mode: mode, unit: unit, amountAttribute: amountField, timeAttribute: timeField,
            eventAttribute: idField, pet: pet)
          try store.update { d in
            guard !d.feeders.contains(where: { $0.server == server && $0.entity == key }) else {
              throw CareError("此实体已绑定。")
            }
            d.feeders.append(f)
          }
          dismiss()
        }
      }
    }.pageList().navigationTitle("绑定喂食器").toolbar { Button("关闭") { dismiss() } }
      .onChange(of: link) {
        if let parts = URL(string: link)?.pathComponents, let i = parts.firstIndex(of: "device"),
          parts.indices.contains(i + 1)
        {
          device = parts[i + 1]
        }
      }
      .sheet(
        isPresented: Binding(get: { login.loginURL != nil }, set: { if !$0 { login.cancel() } })
      ) { if let url = login.loginURL { LoginBrowser(url: url).ignoresSafeArea() } }
      .onDisappear { if login.loginURL == nil { login.cancel() } }
  }
  func perform(_ fn: () throws -> Void) {
    do {
      issue = ""
      try fn()
    } catch { issue = error.localizedDescription }
  }
}
struct FeedEventEditor: View {
  let id: String
  @Environment(CareStore.self) var store
  @Environment(\.dismiss) var dismiss
  @State var pet: UUID?
  @State var meal: UUID?
  var body: some View {
    if let event = store.library.events.first(where: { $0.id == id }) {
      Form {
        Section("设备上报") {
          Text(event.mode.rawValue)
          Text(Dates.format(event.date, "yyyy年M月d日 HH:mm:ss"))
          Text((event.amount.map(Dates.number) ?? "未上报") + " " + event.unit)
          if event.uncertain { Text("来源缺少独立事件编号，请核对发生时间。") }
          if event.mode == .event { Text("这是机器投放的数量，实际进食量可另行记录。").font(.footnote) }
        }
        if [.event, .intake].contains(event.mode) {
          Picker("归属宠物", selection: $pet) {
            Text("待分配").tag(nil as UUID?)
            ForEach(store.library.pets) { Text($0.name).tag(Optional($0.id)) }
          }
          Picker("关联已记餐次", selection: $meal) {
            Text("暂不关联").tag(nil as UUID?)
            ForEach(
              store.library.entries.filter { $0.kind == .meal && $0.pet == pet }.sorted {
                $0.date > $1.date
              }
            ) { e in Text(e.heading + " · " + Dates.format(e.date)).tag(Optional(e.id)) }
          }
          Button("保存归属") {
            if store.perform({
              try store.update { d in
                guard let index = d.events.firstIndex(where: { $0.id == id }),
                  d.validMeal(meal, for: pet) == meal
                else { throw CareError("设备记录或餐次已变更，请重新打开。") }
                d.events[index].pet = pet
                d.events[index].meal = meal
                d.events[index].uncertain = false
              }
            }) {
              dismiss()
            }
          }
        }
      }.pageList().navigationTitle("设备记录").onAppear {
        pet = event.pet
        meal = store.library.validMeal(event.meal, for: event.pet)
      }
      .onChange(of: pet) {
        meal = store.library.validMeal(meal, for: pet)
      }
    }
  }
}
