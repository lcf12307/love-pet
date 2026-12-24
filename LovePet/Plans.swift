import CareGuides
import SwiftUI
import UIKit
import UserNotifications

struct PlanEditor: View {
  @Environment(CareStore.self) var store
  @Environment(Router.self) var router
  @Environment(\.dismiss) var dismiss
  @State var plan: Plan
  @State private var selectedPet: UUID?
  @State var value = ""
  @State var stock = ""
  @State var cost = ""
  @State var issue = ""

  init(plan: Plan, choosePet: Bool = false) {
    _plan = State(initialValue: plan)
    _selectedPet = State(initialValue: choosePet ? nil : plan.pet)
  }

  var body: some View {
    Form {
      Section("安排") {
        Picker("宠物", selection: $selectedPet) {
          Text("请选择宠物").tag(nil as UUID?).disabled(true)
          ForEach(store.library.activePets) { Text($0.name).tag(Optional($0.id)) }
        }.accessibilityIdentifier("plan.pet")
        Picker("事项", selection: $plan.kind) {
          ForEach(Kind.care + [.medicine]) { Text($0.rawValue).tag($0) }
        }
        TextField(plan.kind == .medicine ? "药名（必填）" : "名称，如晚餐", text: $plan.title)
          .accessibilityIdentifier("plan.title")
        if plan.kind == .medicine {
          TextField("医嘱剂量与单位", text: $plan.dose)
          TextField("开药兽医", text: $plan.prescriber)
          TextField("当前库存（剂量单位数）", text: $stock).keyboardType(.decimalPad)
            .accessibilityIdentifier("plan.stock")
          TextField("每次消耗库存单位数", text: $cost).keyboardType(.decimalPad)
            .accessibilityIdentifier("plan.cost")
          NavigationLink("用药打卡教程") { CareGuideArticle(id: "meds") }
        } else if plan.kind == .meal || plan.kind == .water {
          TextField("食品或饮品", text: $plan.food)
          TextField("计划量", text: $value).accessibilityIdentifier("plan.amount").keyboardType(
            .decimalPad)
          Picker("单位", selection: $plan.unit) { ForEach(plan.kind.units, id: \.self) { Text($0) } }
        }
      }
      Section("时间") {
        Picker("重复", selection: $plan.rule) {
          ForEach(RepeatRule.allCases, id: \.self) { Text($0.rawValue) }
        }.accessibilityIdentifier("plan.repeat")
        DatePicker("开始", selection: $plan.start, displayedComponents: [.date, .hourAndMinute])
        OptionalDay(label: "设置结束日", date: $plan.end)
        if plan.rule == .interval {
          Stepper("每 \(plan.interval) 小时", value: $plan.interval, in: 1...168)
        }
        if plan.rule == .weekdays {
          ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
            Toggle(
              ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][day - 1],
              isOn: Binding(
                get: { plan.weekdays.contains(day) },
                set: { enabled in
                  plan.weekdays.removeAll { $0 == day }
                  if enabled { plan.weekdays.append(day) }
                }))
          }
        }
        if [.daily, .weekdays].contains(plan.rule) {
          ForEach(plan.minutes.indices, id: \.self) { i in
            HStack {
              DatePicker(
                "时刻 \(i+1)",
                selection: Binding(
                  get: {
                    Dates.day(.now, plus: 0).addingTimeInterval(Double(plan.minutes[i]) * 60)
                  },
                  set: { date in
                    let c = Dates.calendar
                    plan.minutes[i] =
                      c.component(.hour, from: date) * 60 + c.component(.minute, from: date)
                  }), displayedComponents: .hourAndMinute)
              if plan.minutes.count > 1 {
                Button(role: .destructive) {
                  plan.minutes.remove(at: i)
                } label: {
                  Image(systemName: "minus.circle")
                }.buttonStyle(.borderless).accessibilityLabel("删除时刻")
              }
            }
          }
          Button("增加一个时刻") { plan.minutes.append(((plan.minutes.last ?? 480) + 480) % 1440) }
        }
        if plan.rule != .asNeeded { Toggle("到点提醒", isOn: $plan.notify) }
      }
      TextField("备注", text: $plan.note, axis: .vertical)
      if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
    }.pageList().navigationTitle(plan.kind == .medicine ? "用药计划" : "照护计划")
      .onAppear {
        value = plan.amount.map(Dates.number) ?? ""
        stock = plan.stock.map(Dates.number) ?? ""
        cost = plan.costPerDose.map(Dates.number) ?? ""
      }
      .onChange(of: plan.kind) { plan.unit = plan.kind.units.first ?? "" }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("保存") { save() }.disabled(selectedPet == nil)
        }
      }
  }
  func save() {
    do {
      guard let selectedPet, store.library.activePets.contains(where: { $0.id == selectedPet })
      else { throw CareError("请重新选择宠物。") }
      var p = plan
      p.pet = selectedPet
      p.dose = p.dose.trimmingCharacters(in: .whitespacesAndNewlines)
      p.title = p.title.trimmingCharacters(in: .whitespacesAndNewlines)
      if p.title.isEmpty || (p.kind == .medicine && p.dose.isEmpty) {
        throw CareError("请填写名称，用药还需填写医嘱剂量。")
      }
      if let end = p.end, Dates.day(end, plus: 1) <= p.start { throw CareError("结束日早于开始日。") }
      if p.rule == .weekdays && p.weekdays.isEmpty { throw CareError("请选择星期。") }
      func number(_ s: String) throws -> Double? {
        if s.isEmpty { return nil }
        guard let n = Double(s), n.isFinite, n >= 0 else { throw CareError("数量必须是有效的非负数。") }
        return n
      }
      p.amount = try number(value)
      p.stock = try number(stock)
      p.costPerDose = try number(cost)
      if p.stock != nil && (p.costPerDose ?? 0) <= 0 { throw CareError("请填写每次消耗的库存单位数。") }
      p.start = Date(timeIntervalSince1970: floor(p.start.timeIntervalSince1970 / 60) * 60)
      p.minutes = Array(Set(p.minutes)).sorted()
      if [.daily, .weekdays].contains(p.rule) { p.start = Dates.day(p.start, plus: 0) }
      try store.update { d in
        if let i = d.plans.firstIndex(where: { $0.id == p.id }) {
          let old = d.plans[i]
          if old.rule != p.rule || old.start != p.start || old.minutes != p.minutes
            || old.weekdays != p.weekdays || old.interval != p.interval || old.pet != p.pet
            || old.kind != p.kind
          {
            d.plans[i].stopped = Date()
            p.id = UUID()
            p.start = max(p.start, Date())
          }
        }
        d.plans.put(p)
      }
      if p.kind == .medicine {
        router.savedPlan = p.id
      }
      if p.notify && p.rule != .asNeeded && store.library.preferences.alerts
        && !store.library.preferences.mutedPets.contains(p.pet)
      {
        Task {
          _ = try? await ReminderService.shared.request()
          await ReminderService.shared.sync(store.library)
        }
      }
      dismiss()
    } catch { issue = error.localizedDescription }
  }
}
struct TaskEditor: View {
  let item: Occurrence
  @Environment(CareStore.self) var store
  @Environment(Router.self) var router
  @Environment(\.dismiss) var dismiss
  @State var amount = ""
  @State var note = ""
  @State var actual = Date()
  @State var move = false
  @State var newDate = Date().addingTimeInterval(600)
  @State private var confirmingMedicationUndo = false
  @State private var undoMessage: String?

  var body: some View {
    let p = item.plan
    let old = store.library.marks.first { $0.id == item.id }
    Form {
      Section {
        Text(store.library.name(p.pet) + "的" + p.title).font(.title2.bold())
        LabeledContent("原定", value: Dates.format(item.original))
        if let moved = old?.movedTo { LabeledContent("已改至", value: Dates.format(moved)) }
        if !p.dose.isEmpty { LabeledContent("医嘱剂量", value: p.dose) }
        if let undoMessage {
          Label(undoMessage, systemImage: "checkmark.circle")
            .accessibilityIdentifier("task.undo.result")
        }
      }
      if old?.outcome == .done || old?.outcome == .skipped {
        Section {
          Text(p.kind == .medicine && old?.outcome == .done ? "本次已确认给药" : old!.outcome.rawValue)
          if let entry = store.library.entries.first(where: { $0.occurrence == item.id }) {
            if !entry.quantity.isEmpty { Text(entry.quantity) }
            if Kind.care.contains(entry.kind) {
              NavigationLink("修正记录") { EntryEditor(entry: entry) }
            }
          }
          if p.kind == .medicine && old?.outcome == .done {
            Button("撤销这次给药", role: .destructive) { confirmingMedicationUndo = true }
          } else {
            Button("撤销这次打卡") { apply(nil) }
          }
        }
      } else {
        if p.kind == .meal || p.kind == .water {
          Section("实际" + p.kind.rawValue + "量") {
            HStack {
              TextField("实际数量", text: $amount).accessibilityIdentifier("task.amount").keyboardType(
                .decimalPad
              ).font(.largeTitle.bold())
              Text(p.unit)
              Button {
                amount = Dates.number(max(0, (Double(amount) ?? 0) - 5))
              } label: {
                Image(systemName: "minus").frame(width: 44, height: 44)
              }.buttonStyle(.borderless).accessibilityLabel("减少五个单位").accessibilityIdentifier(
                "task.minus")
              Button {
                amount = Dates.number((Double(amount) ?? 0) + 5)
              } label: {
                Image(systemName: "plus").frame(width: 44, height: 44)
              }.buttonStyle(.borderless).accessibilityLabel("增加五个单位")
            }
            if let n = p.amount {
              Text("计划 \(Dates.number(n)) \(p.unit) · 每次调整 5 \(p.unit)").font(.caption)
            }
          }.listRowBackground(Ink.yellow)
        }
        DatePicker("实际时间", selection: $actual)
        TextField("备注", text: $note)
        Button(p.kind == .medicine ? "确认已喂药" : "保存到\(store.library.name(p.pet))的档案") {
          apply(.done)
        }.buttonStyle(DarkButton())
        Section {
          Toggle("改期", isOn: $move)
          if move {
            DatePicker("改到", selection: $newDate, in: Date()...)
            Button("保存改期") { apply(.moved) }
          }
          Button("本次跳过") { apply(.skipped) }
        }
      }
    }.pageList().navigationTitle(p.kind == .meal ? "记一顿" : "照护打卡").onAppear {
      amount = p.amount.map(Dates.number) ?? ""
      note = p.note
    }
    .toolbar { Button("关闭") { dismiss() } }
    .alert("撤销这次给药？", isPresented: $confirmingMedicationUndo) {
      Button("取消", role: .cancel) {}
      Button("确认撤销", role: .destructive) { apply(nil) }
    } message: {
      Text("这条用药记录将被移除。本次扣减过的库存会补回。")
    }
  }
  func apply(_ outcome: Outcome?) {
    let p = item.plan
    let previousMark = store.library.marks.first { $0.id == item.id }
    if store.perform({
      let n = Double(amount)
      if outcome == .done && [.meal, .water].contains(p.kind)
        && (n == nil || n! < 0 || n! >= 100_000_000 || !n!.isFinite)
      {
        throw CareError("请填写本次实际数量。")
      }
      let e = Entry(
        pet: p.pet, kind: p.kind, date: actual, title: p.title, note: note, amount: n, unit: p.unit,
        category: p.kind == .medicine ? p.dose : p.food)
      try store.setOutcome(item, outcome, movedTo: outcome == .moved ? newDate : nil, entry: e)
    }) {
      if outcome == nil, p.kind == .medicine, previousMark?.outcome == .done {
        let stock = store.library.plans.first { $0.id == p.id }?.stock
        if let stock, let consumed = previousMark?.consumed, consumed > 0 {
          undoMessage = "已撤销这次给药，库存已恢复至 \(Dates.number(stock))。"
        } else {
          undoMessage = "已撤销这次给药。"
        }
        actual = Date()
        return
      }
      if outcome == .done, previousMark?.outcome != .done,
        let saved = store.library.entries.first(where: { $0.occurrence == item.id })
      {
        router.savedRecord = SavedRecord(saved, petName: store.library.name(saved.pet))
      }
      dismiss()
    }
  }
}
struct PlansView: View {
  @Environment(CareStore.self) var store
  @Environment(Router.self) var router
  var pet: UUID?
  var medicinesOnly = false
  var body: some View {
    let plans = store.library.plans.filter {
      (pet == nil || $0.pet == pet) && (!medicinesOnly || $0.kind == .medicine)
    }
    let activePets = store.library.activePets.filter { pet == nil || $0.id == pet }
    List {
      if let saved = plans.first(where: { $0.id == router.savedPlan }) {
        Label("已保存\(store.library.name(saved.pet))的用药计划 · \(saved.title)", systemImage: "checkmark.circle")
          .accessibilityIdentifier("plan.saved")
      }
      if medicinesOnly && plans.contains(where: { plan in
        plan.notify && plan.rule != .asNeeded && plan.stopped == nil
          && activePets.contains(where: { $0.id == plan.pet })
          && !store.library.preferences.mutedPets.contains(plan.pet)
      }) {
        reminderStatus
      }
      if plans.isEmpty {
        Text(medicinesOnly ? "还没有用药计划" : "还没有照护计划").foregroundStyle(.secondary)
      }
      ForEach(plans) { p in
        Section(p.title) {
          Text(store.library.name(p.pet) + " · " + p.rule.rawValue + " " + p.dose)
          if p.notify && p.rule != .asNeeded && p.stopped == nil,
            store.library.preferences.mutedPets.contains(p.pet)
          {
            Text("此宠物的提醒已关闭").font(.footnote)
          }
          if let stock = p.stock {
            Text("库存 \(Dates.number(stock))" + (stock < (p.costPerDose ?? 1) * 3 ? " · 记得补充" : ""))
          }
          if p.stopped == nil && store.library.activePets.contains(where: { $0.id == p.pet }) {
            Button("编辑计划") { router.editor = .plan(p) }
            if p.rule == .asNeeded {
              Button("记一次") {
                router.editor = .occurrence(Occurrence(plan: p, original: Date(), mark: nil))
              }
            }
            Button("停止今后提醒", role: .destructive) {
              store.perform {
                try store.update { d in
                  var v = p
                  v.stopped = Date()
                  d.plans.put(v)
                }
              }
            }
          } else {
            Text("已停止")
          }
        }
      }
      if let id = activePets.first?.id {
        Button("添加计划") {
          router.editor = .plan(
            Plan(pet: id, kind: medicinesOnly ? .medicine : .meal),
            choosePet: pet == nil && activePets.count > 1)
        }
      } else if store.library.pets.isEmpty {
        Button("添加第一只宠物") { router.editor = .pet(Pet()) }
      }
    }.pageList().navigationTitle(medicinesOnly ? "用药计划" : "照护计划")
  }

  private var reminderStatus: some View {
    let service = ReminderService.shared
    return Section("系统通知") {
      if !store.library.preferences.alerts {
        Text("爱宠记的照护通知已关闭，仍可在「今日」确认给药。")
      } else if service.authorizationStatus == .denied {
        Text("系统通知已关闭，仍可在「今日」确认给药。")
        if let url = URL(string: UIApplication.openSettingsURLString) {
          Link("打开系统设置", destination: url)
        }
      } else if service.authorizationStatus == nil || service.authorizationStatus == .notDetermined {
        Text("允许系统通知后才能收到给药提醒。")
        Button("开启系统通知") {
          Task {
            _ = try? await service.request()
            await service.sync(store.library)
          }
        }
      } else {
        Text("系统通知已允许。")
      }
      if let issue = service.authorizationIssue { Text(issue).foregroundStyle(.red) }
    }
  }
}
