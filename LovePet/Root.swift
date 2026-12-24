import BackgroundTasks
import CareGuides
import LocalAuthentication
import SwiftUI

enum Ink {
  static let page = Color(red: 1, green: 0.992, blue: 0.963)
  static let text = Color(red: 0.14, green: 0.145, blue: 0.13)
  static let yellow = Color(red: 1, green: 0.85, blue: 0.24)
  static let mint = Color(red: 0.72, green: 0.92, blue: 0.86)
  static let wash = Color(red: 0.95, green: 0.945, blue: 0.91)
}
extension View {
  func slab(_ fill: Color = Ink.wash) -> some View {
    padding(16).frame(maxWidth: .infinity, alignment: .leading)
      .background {
        RoundedRectangle(cornerRadius: 18).fill(Ink.text).offset(x: 2, y: 3)
        RoundedRectangle(cornerRadius: 18).fill(fill)
      }
      .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Ink.text, lineWidth: 1.5))
  }
  func pageList() -> some View { scrollContentBackground(.hidden).background(Ink.page) }
}
struct DarkButton: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.headline).frame(maxWidth: .infinity, minHeight: 44)
      .foregroundStyle(.white).background(Ink.text, in: RoundedRectangle(cornerRadius: 12)).opacity(
        configuration.isPressed ? 0.78 : 1)
  }
}
enum Editor: Identifiable {
  case pet(Pet)
  case entry(Entry, choosePet: Bool = false)
  case detail(UUID)
  case photo(Entry, choosePet: Bool = false)
  case plan(Plan, choosePet: Bool = false)
  case occurrence(Occurrence)
  case contact(Contact)
  var id: String {
    switch self {
    case .pet(let p): "p" + p.id.uuidString
    case .photo(let e, _): "photo" + e.id.uuidString
    case .entry(let e, _): "e" + e.id.uuidString
    case .detail(let id): "detail" + id.uuidString
    case .plan(let p, _): "s" + p.id.uuidString
    case .occurrence(let o): "o" + o.id
    case .contact(let c): "c" + c.id.uuidString
    }
  }
}
@Observable final class Router {
  var editor: Editor?
  var tab = 0
  var savedRecord: SavedRecord?
  var savedPlan: UUID?
}
struct SavedRecord: Equatable {
  let entry: Entry
  let corrected: Bool
  var id: UUID { entry.id }
  let message: String

  init(_ entry: Entry, petName: String, corrected: Bool = false) {
    self.entry = entry
    self.corrected = corrected
    let description = [entry.heading, entry.quantity].filter { !$0.isEmpty }.joined(separator: " ")
    message = (corrected ? "已更新" : "已保存到") + petName + "的档案 · " + description
  }
}
struct ErrorDisplay: ViewModifier {
  @Environment(CareStore.self) var store
  func body(content: Content) -> some View {
    content.alert(
      "操作提示",
      isPresented: Binding(get: { store.failure != nil }, set: { if !$0 { store.failure = nil } })
    ) {
      Button("知道了") { store.failure = nil }
    } message: {
      Text(store.failure ?? "")
    }
  }
}
struct RootView: View {
  @Environment(CareStore.self) var store
  @Environment(FeedSync.self) var sync
  @Environment(NotificationActions.self) var actions
  @Environment(\.scenePhase) var phase
  @State private var router = Router()
  @AppStorage("applicationLock") var lock = false
  @State private var unlocked = false
  @State private var authError = ""
  var body: some View {
    Group {
      if lock && !unlocked {
        VStack(spacing: 18) {
          Image(systemName: "lock.fill").font(.largeTitle)
          Text("爱宠记已锁定").font(.title.bold())
          Button("解锁档案") { Task { await unlock() } }.buttonStyle(DarkButton())
          if !authError.isEmpty { Text(authError) }
        }.padding(30).task { await unlock() }
      } else if store.ready {
        TabView(selection: $router.tab) {
          NavigationStack { TodayView() }.toolbar(.hidden, for: .tabBar).tag(0)
          NavigationStack { PetsView() }.toolbar(.hidden, for: .tabBar).tag(1)
          NavigationStack { HealthView() }.toolbar(.hidden, for: .tabBar).tag(2)
          NavigationStack { SettingsView() }.toolbar(.hidden, for: .tabBar).tag(3)
        }.safeAreaInset(edge: .bottom, spacing: 0) {
          VStack(spacing: 0) {
            Divider()
            if let record = router.savedRecord,
              store.library.entries.contains(where: { $0.id == record.id })
            {
              saveConfirmation(record)
            }
            HStack(spacing: 6) {
              ForEach(Array(["今日", "宠物", "健康", "我的"].enumerated()), id: \.offset) { index, title in
                let selected = router.tab == index
                Button {
                  router.tab = index
                } label: {
                  VStack(spacing: 3) {
                    Image(
                      systemName: [
                        "calendar", "pawprint.fill", "cross.case", "person.crop.circle",
                      ][index])
                    Text(title).font(.caption)
                  }.frame(maxWidth: .infinity, minHeight: 48)
                    .background(
                      selected ? Ink.yellow : Ink.page, in: RoundedRectangle(cornerRadius: 12)
                    )
                    .overlay(
                      RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Ink.text : .clear))
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
              }
            }.padding(.horizontal, 14).padding(.vertical, 5)
          }.background(Ink.page)
        }.sheet(item: $router.editor) { editor in
          NavigationStack {
            switch editor {
            case .pet(let p): PetEditor(pet: p)
            case .entry(let e, let choosePet): EntryEditor(entry: e, choosePet: choosePet)
            case .photo(let e, let choosePet):
              EntryEditor(entry: e, startWithCamera: true, choosePet: choosePet)
            case .detail(let id):
              EntryDetail(id: id, presentedFromSave: true)
                .toolbar {
                  ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { router.editor = nil }
                  }
                }
            case .plan(let p, let choosePet): PlanEditor(plan: p, choosePet: choosePet)
            case .contact(let c): ContactEditor(contact: c)
            case .occurrence(let o): TaskEditor(item: o)
            }
          }.modifier(ErrorDisplay())
        }.task { actions.apply(store) }
      } else {
        ContentUnavailableView(
          "本地档案无法打开", systemImage: "externaldrive.badge.exclamationmark",
          description: Text("原有文件已保留，请检查可用空间并重新打开。"))
      }
    }
    .environment(router).tint(Ink.text).preferredColorScheme(.light)
    .environment(\.locale, Locale(identifier: "zh_CN")).environment(
      \.timeZone, Dates.calendar.timeZone
    )
    .modifier(ErrorDisplay())
    .task(id: store.revision) {
      if store.ready { await ReminderService.shared.sync(store.library) }
    }
    .onChange(of: actions.queue.count) { if !lock || unlocked { actions.apply(store) } }
    .onChange(of: phase, initial: true) {
      if phase == .active && store.ready {
        sync.watch(store)
        Task { await ReminderService.shared.sync(store.library) }
      }
      if phase == .background {
        unlocked = false
        sync.stopAll()
        Self.scheduleRefresh()
      }
    }
    .onChange(of: store.library.feeders.map(\.id)) { if phase == .active { sync.watch(store) } }
  }
  private func saveConfirmation(_ record: SavedRecord) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
        Text(record.message).accessibilityIdentifier("save.message")
      }.font(.subheadline.weight(.semibold))
      HStack {
        Button("查看记录") { router.editor = .detail(record.id) }
          .font(.subheadline.bold()).frame(minHeight: 44)
        Spacer()
        Button {
          router.savedRecord = nil
        } label: {
          Image(systemName: "xmark").frame(width: 44, height: 44)
        }.accessibilityLabel("关闭保存提示")
      }
    }.padding(.horizontal, 20).padding(.top, 10)
      .frame(maxWidth: .infinity, alignment: .leading).background(Ink.mint)
  }
  static func scheduleRefresh() {
    let r = BGAppRefreshTaskRequest(identifier: "app.lovepet.care.refresh")
    r.earliestBeginDate = Date().addingTimeInterval(3600)
    try? BGTaskScheduler.shared.submit(r)
  }
  private func unlock() async {
    do {
      unlocked = try await LAContext().evaluatePolicy(
        .deviceOwnerAuthentication, localizedReason: "查看宠物档案")
      if unlocked { actions.apply(store) }
    } catch { authError = "验证未完成，可再次解锁。" }
  }
}
struct PetFilter: View {
  var pets: [Pet]
  @Binding var selection: UUID?
  var body: some View {
    Picker("宠物", selection: $selection) {
      Text("全部宠物").tag(nil as UUID?)
      ForEach(pets) { Text($0.name).tag(Optional($0.id)) }
    }.pickerStyle(.menu)
  }
}
struct TodayView: View {
  @Environment(CareStore.self) var store
  @Environment(Router.self) var router
  @State var selected: UUID?
  private var d: Library { store.library }
  var body: some View {
    TimelineView(.periodic(from: .now, by: 60)) { clock in
      let now = clock.date
      let start = Dates.calendar.startOfDay(for: now)
      let items = d.occurrences(
        from: Dates.day(now, plus: -30), to: Dates.day(now, plus: 8).addingTimeInterval(-1)
      )
      .filter { selected == nil || $0.plan.pet == selected }
      let today = items.filter { Dates.calendar.isDate($0.date, inSameDayAs: now) }
      let pending = items.filter { $0.mark == nil || $0.mark?.outcome == .moved }
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          HStack {
            Text(Dates.format(now, "M月d日　EEEE")).font(.subheadline)
            Spacer()
            NavigationLink("紧急联系") { ContactsView() }.font(.subheadline.bold()).padding(8)
              .background(Ink.wash, in: Capsule())
          }
          HStack {
            Text("今日照护").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Spacer()
            if !d.activePets.isEmpty {
              NavigationLink {
                RecentCareView(selected: selected)
              } label: {
                Label("近七天", systemImage: "calendar").font(.headline).frame(minHeight: 44)
              }.accessibilityIdentifier("today.recent")
            }
          }
          if d.activePets.count > 1 { PetFilter(pets: d.activePets, selection: $selected) }
          if let next = pending.first, next.date <= now { nextTask(next, now: now) }
          BafangStage(
            firstVisit: d.activePets.isEmpty, selected: selected, activePets: d.activePets,
            saved: router.savedRecord, foreground: router.tab == 0
          )
          if d.activePets.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
              Text("家里的第一位成员").font(.title2.bold())
              Text("建好档案，就能记下它的每一天。").font(.subheadline)
              Button("添加第一只宠物") { router.editor = .pet(Pet()) }.buttonStyle(DarkButton())
            }.slab(Ink.yellow)
          } else {
            if let next = pending.first, next.date > now { nextTask(next, now: now) }
            quickActions
            if pending.isEmpty {
              Button("添加照护计划", systemImage: "calendar.badge.plus") { newPlan() }
                .font(.headline).frame(minHeight: 44)
            }
            if !today.isEmpty {
              HStack {
                Text("今天的安排").font(.title2.bold())
                Spacer()
                Text("\(today.filter{$0.mark?.outcome == .done}.count) / \(today.count)")
              }
              ForEach(today) { row($0) }
            }
            ForEach(d.activePets.filter { selected == nil || selected == $0.id }) { pet in
              dietCard(pet, now: now)
              NavigationLink {
                CareRoutinesView(pet: pet)
              } label: {
                VStack(alignment: .leading, spacing: 7) {
                  Label("\(pet.name)的护理", systemImage: "heart.text.square").font(.title3.bold())
                  if let next = d.dueEntries.filter({ $0.pet == pet.id && $0.kind.isRoutine })
                    .compactMap({ entry in entry.due.map { (entry.heading, $0) } })
                    .min(by: { $0.1 < $1.1 }) {
                    Text("\(next.0) · \(Dates.format(next.1, "M月d日"))到期").font(.subheadline)
                  }
                }.slab(Ink.yellow)
              }.buttonStyle(.plain)
            }
            let overdue = pending.filter { $0.date < start }
            if !overdue.isEmpty {
              Text("此前待处理").font(.headline)
              ForEach(overdue.prefix(20)) { row($0) }
            }
            let future = pending.filter { $0.date >= Dates.day(now, plus: 1) }
            if !future.isEmpty {
              Text("未来七天").font(.headline)
              ForEach(future.prefix(14)) { row($0) }
            }
            let due = d.dueEntries.filter { e in
              e.due.map { $0 < Dates.day(now, plus: 8) } == true
                && (selected == nil || e.pet == selected)
            }.sorted { $0.due! < $1.due! }
            ForEach(due) { e in
              NavigationLink {
                EntryDetail(id: e.id)
              } label: {
                Label(
                  "\(d.name(e.pet)) · \(e.heading)　\(Dates.format(e.due!,"M月d日"))到期",
                  systemImage: "bell")
              }
            }
            Button("新增计划") { newPlan() }.font(.headline)

          }
          NavigationLink {
            CareGuidesView()
          } label: {
            HStack {
              Image(systemName: "books.vertical")
              Text("养宠课堂").font(.headline)
              Spacer()
              Image(systemName: "chevron.right")
            }.slab(Ink.mint)
          }
        }.padding(20)
      }.background(Ink.page)
    }.onChange(of: d.activePets.map(\.id)) {
      if !d.activePets.contains(where: { $0.id == selected }) { selected = nil }
    }
  }
  private func dietCard(_ pet: Pet, now: Date) -> some View {
    let diet = d.dailyDiet(for: pet.id, now: now)
    return VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        Text("今日饮食").font(.title2.bold()).accessibilityAddTraits(.isHeader)
        Spacer()
        NavigationLink {
          PetProfile(id: pet.id)
        } label: {
          Text(pet.name).font(.subheadline.bold())
        }.accessibilityLabel(pet.name + "的档案")
      }
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: 12) { dietMetrics(diet) }
        VStack(alignment: .leading, spacing: 12) { dietMetrics(diet) }
      }
      Text("设备估算进食 · " + (diet.intake.flatMap { reading in
        reading.amount.map { Dates.number($0) + " " + reading.unit }
      } ?? "暂无数据"))
        .font(.footnote).foregroundStyle(.secondary)
      Button("记饮水") { router.editor = .entry(Entry(pet: pet.id, kind: .water)) }
        .buttonStyle(DarkButton()).accessibilityIdentifier("today.logWater")
    }.slab(Ink.mint)
  }

  @ViewBuilder private func dietMetrics(_ diet: DailyDiet) -> some View {
    dietMetric("人工实喂", value: DailyDiet.display(diet.fed))
    dietMetric("设备出粮", value: DailyDiet.display(diet.dispensed))
    dietMetric("手记饮水", value: diet.water.map { Dates.number($0) + " 毫升" } ?? "—")
  }

  private func dietMetric(_ name: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(name).font(.caption)
      Text(value).font(.title3.bold())
    }.fixedSize(horizontal: true, vertical: false)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
  }

  private func nextTask(_ next: Occurrence, now: Date) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("\(next.date <= now ? "待处理" : "下一项")  ·  \(d.name(next.plan.pet))的\(next.plan.title)")
        .font(.headline)
      HStack {
        Text(Dates.format(next.date, "HH:mm")).font(.system(.largeTitle, design: .rounded).weight(.heavy))
        Spacer()
        Image(systemName: next.plan.kind.icon).font(.title)
      }
      Text([
        Dates.format(next.date, "M月d日"), next.plan.dose, next.plan.food,
        next.plan.amount.map { Dates.number($0) + next.plan.unit } ?? "",
      ].filter { !$0.isEmpty }.joined(separator: "  ·  ")).font(.subheadline)
      Button(next.plan.kind == .meal ? "记录这顿餐　→" : "处理这项安排　→") {
        router.editor = .occurrence(next)
      }.buttonStyle(DarkButton()).padding(.top, 4)
    }.slab(Ink.yellow)
  }

  private var quickActions: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) { recordMeal; recordPhoto; recordCare }
      VStack(spacing: 10) { recordMeal; recordPhoto; recordCare }
    }
  }
  private var recordMeal: some View {
    Button("记一餐") { newEntry(.meal) }.buttonStyle(DarkButton())
  }
  private var recordPhoto: some View {
    Button {
      newEntry(.diary, camera: true)
    } label: {
      Text("拍成长照").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
        .background(Ink.wash, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.text))
    }.accessibilityIdentifier("today.photo")
  }
  private var recordCare: some View {
    Menu {
      ForEach(Kind.care.filter { $0 != .meal } + [.vaccine, .diary, .expense]) { kind in
        Button(kind.rawValue, systemImage: kind.icon) { newEntry(kind) }
      }
    } label: {
      Text("记照护")
        .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
        .background(Ink.wash, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.text))
    }
  }
  @ViewBuilder func row(_ o: Occurrence) -> some View {
    Button {
      router.editor = .occurrence(o)
    } label: {
      HStack {
        Text(Dates.format(o.date, "M/d HH:mm")).font(.subheadline.monospacedDigit())
        VStack(alignment: .leading) {
          Text(o.plan.title).bold()
          Text(d.name(o.plan.pet)).font(.caption)
        }
        Spacer()
        Text(o.mark?.outcome.rawValue ?? "待完成").font(.caption).padding(6).background(
          o.mark?.outcome == .done ? Ink.mint : Ink.wash, in: Capsule())
      }
      .frame(minHeight: 44)
    }
    Divider()
  }
  func newPlan() {
    if let id = selected ?? d.activePets.first?.id {
      router.editor = .plan(Plan(pet: id), choosePet: selected == nil && d.activePets.count > 1)
    }
  }
  func newEntry(_ kind: Kind, camera: Bool = false) {
    guard let id = selected ?? d.activePets.first?.id else { return }
    let choosePet = selected == nil && d.activePets.count > 1
    let entry = kind.isRoutine && !choosePet
      ? d.routineDraft(for: id, kind: kind) : Entry(pet: id, kind: kind)
    router.editor = camera ? .photo(entry, choosePet: choosePet) : .entry(entry, choosePet: choosePet)
  }
}
