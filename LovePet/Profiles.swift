import CareGuides
import Charts
import SwiftUI

struct PetsView: View {
  @Environment(CareStore.self) var store
  @Environment(Router.self) var router
  var body: some View {
    List {
      ForEach([false, true], id: \.self) { archived in
        let pets = store.library.pets.filter { $0.archived == archived }.sorted {
          $0.name < $1.name
        }
        if !pets.isEmpty {
          Section(archived ? "已归档" : "家庭成员") {
            ForEach(pets) { p in
              NavigationLink {
                PetProfile(id: p.id)
              } label: {
                HStack(spacing: 14) {
                  PetAvatar(p: p)
                  VStack(alignment: .leading) {
                    Text(p.name).font(.title3.bold())
                    Text(p.subtitle).font(.subheadline)
                  }
                }
              }
            }
          }
        }
      }
      Button("添加宠物") { router.editor = .pet(Pet()) }
    }.pageList().navigationTitle("我的宠物")
  }
}
struct PetAvatar: View {
  let p: Pet
  var body: some View {
    ZStack {
      Circle().fill(Ink.yellow)
      if let a = p.photo {
        AssetImage(asset: a).clipShape(Circle())
      } else {
        Image(systemName: "pawprint.fill").font(.title)
      }
    }.frame(width: 54, height: 54).overlay(Circle().stroke(Ink.text))
  }
}
struct PetProfile: View {
  let id: UUID
  @Environment(CareStore.self) var store
  @Environment(Router.self) var router
  @Environment(\.dismiss) var dismiss
  @State var deletion = false
  @State var archive = false
  var body: some View {
    if let p = store.library.pets.first(where: { $0.id == id }) {
      let records = store.library.entries.filter { $0.pet == id }.sorted { $0.date > $1.date }
      List {
        Section {
          HStack {
            VStack(alignment: .leading, spacing: 6) {
              Text(p.name).font(.largeTitle.bold())
              Text(p.subtitle)
            }
            Spacer()
            PetAvatar(p: p)
          }
          if let w = records.first(where: { $0.kind == .weight }) {
            NavigationLink {
              HealthView(pet: id, initial: .weight)
            } label: {
              VStack(alignment: .leading) {
                Text("最近体重")
                Text(w.displayQuantity(store.library.preferences.weightUnit)).font(.title.bold())
                Text(Dates.format(w.date, "M月d日记录")).font(.caption)
              }
            }.listRowBackground(Ink.mint)
          }
          if let birth = p.birthday { LabeledContent("生日", value: Dates.format(birth, "M月d日")) }
          if !p.color.isEmpty { LabeledContent("毛色", value: p.color) }
          let missing = [
            p.photo == nil ? "照片" : nil, p.chip.isEmpty ? "芯片编号" : nil,
            records.contains { $0.kind == .weight } ? nil : "体重",
          ].compactMap { $0 }
          if !missing.isEmpty { Text("待补充 · " + missing.joined(separator: "、")).font(.footnote) }
        }
        Section {
          NavigationLink("日常护理") { CareRoutinesView(pet: p) }
          NavigationLink("成长日记") { DiaryView(pet: id) }
          NavigationLink("健康簿") { HealthView(pet: id) }
          NavigationLink("照护计划") { PlansView(pet: id) }
          NavigationLink("花费明细") { ExpensesView(pet: id) }
          NavigationLink("摘要、导出与寻宠启事") { ShareCenter(pet: p) }
        }
        Section("照护时间线") {
          if records.isEmpty { Text("还没有记录").foregroundStyle(.secondary) }
          ForEach(records) { e in
            NavigationLink {
              EntryDetail(id: e.id)
            } label: {
              EntryRow(e: e)
            }
          }
          ForEach(
            store.library.events.filter { $0.pet == id && $0.meal == nil }.sorted {
              $0.date > $1.date
            }
          ) { ev in
            NavigationLink {
              FeedEventEditor(id: ev.id)
            } label: {
              Label(
                ev.mode.rawValue + " · " + Dates.format(ev.date),
                systemImage: "dot.radiowaves.left.and.right")
            }
          }
        }
      }.pageList().navigationTitle("宠物档案").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          Menu {
            Button("编辑档案") { router.editor = .pet(p) }
            if !p.archived {
              ForEach(Kind.care + [.diary, .expense]) { k in
                Button("记" + k.rawValue) {
                  router.editor = .entry(k.isRoutine ? store.library.routineDraft(for: id, kind: k) : Entry(pet: id, kind: k))
                }
              }
            }
            Button(p.archived ? "恢复档案" : "归档并停止提醒") { archive = true }
            Button("删除宠物", role: .destructive) { deletion = true }
          } label: {
            Label("档案操作", systemImage: "ellipsis.circle")
          }
        }
        .confirmationDialog(
          p.archived ? "恢复档案？" : "归档并停止未来提醒？", isPresented: $archive, titleVisibility: .visible
        ) {
          Button("确认") {
            store.perform {
              try store.update { d in
                var v = p
                v.archived.toggle()
                d.pets.put(v)
                if v.archived {
                  for i in d.plans.indices where d.plans[i].pet == id && d.plans[i].stopped == nil {
                    d.plans[i].stopped = Date()
                  }
                }
              }
            }
          }
        }
        .confirmationDialog(
          "删除\(p.name)和关联的 \(records.count) 条记录？", isPresented: $deletion, titleVisibility: .visible
        ) {
          Button("永久删除", role: .destructive) {
            if store.perform({ try store.deletePet(id) }) { dismiss() }
          }
        }
    }
  }
}
struct CareRoutinesView: View {
  let pet: Pet
  @Environment(CareStore.self) private var store
  @Environment(Router.self) private var router

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        VStack(alignment: .leading, spacing: 15) {
          Text("最近记录与下次提醒").font(.headline).accessibilityAddTraits(.isHeader)
          ForEach(Kind.routines) { kind in
            let last = store.library.latestRoutine(for: pet.id, kind: kind)
            HStack(spacing: 12) {
              if store.library.activePets.contains(where: { $0.id == pet.id }) {
                Button {
                  router.editor = .entry(store.library.routineDraft(for: pet.id, kind: kind))
                } label: {
                  Label(kind.rawValue, systemImage: kind.icon).frame(minHeight: 44)
                }.buttonStyle(.plain).accessibilityLabel("记录" + kind.rawValue)
              } else {
                Label(kind.rawValue, systemImage: kind.icon)
              }
              Spacer(minLength: 4)
              if let last {
                NavigationLink {
                  EntryDetail(id: last.id)
                } label: {
                  VStack(alignment: .trailing, spacing: 4) {
                    Text(Dates.format(last.date, "M月d日") + "完成")
                    Text(last.due.map { Dates.format($0, "M月d日") + "到期" } ?? "下次日期未设置")
                  }.font(.caption).multilineTextAlignment(.trailing).frame(minHeight: 44)
                }.buttonStyle(.plain)
              } else {
                Text("暂无记录").font(.caption)
              }
            }
          }
        }.slab(Ink.yellow)
        Text("档案与成长").font(.title2.bold()).accessibilityAddTraits(.isHeader)
        NavigationLink("体重与趋势") { HealthView(pet: pet.id, initial: .weight) }
        NavigationLink("成长日记") { DiaryView(pet: pet.id) }
        NavigationLink("完整照护历史") { PetProfile(id: pet.id) }
      }.padding(20)
    }.background(Ink.page).navigationTitle(pet.name + "的护理")
  }
}

struct DiaryView: View {
  var pet: UUID
  @Environment(CareStore.self) var store
  @Environment(Router.self) var router
  var body: some View {
    let entries = store.library.entries.filter { $0.kind == .diary && $0.pet == pet }.sorted {
      $0.date > $1.date
    }
    let months = Dictionary(grouping: entries) { Dates.format($0.date, "yyyy年MM月") }
    List {
      if entries.isEmpty {
        ContentUnavailableView {
          Label("第一篇成长日记", systemImage: "book.closed")
        } description: {
          Text("写一句话，或选一张照片留下今天的样子。")
        } actions: {
          if store.library.activePets.contains(where: { $0.id == pet }) {
            Button("写第一篇日记") { router.editor = .entry(Entry(pet: pet, kind: .diary)) }
              .buttonStyle(.bordered)
          }
        }
      }
      ForEach(months.keys.sorted(by: >), id: \.self) { month in
        Section(month) {
          ForEach(months[month] ?? []) { e in
            NavigationLink {
              EntryDetail(id: e.id)
            } label: {
              VStack(alignment: .leading) {
                if let cover = e.assets.first {
                  AssetImage(asset: cover, pixels: 720).frame(maxHeight: 240)
                }
                EntryRow(e: e)
                Text(e.note).lineLimit(2)
              }
            }
          }
        }
      }
    }.pageList().navigationTitle("成长日记").toolbar {
      if !entries.isEmpty && store.library.activePets.contains(where: { $0.id == pet }) {
        Button("写日记") { router.editor = .entry(Entry(pet: pet, kind: .diary)) }
      }
    }
  }
}
struct HealthView: View {
  let pet: UUID?
  @Environment(CareStore.self) var store
  @Environment(Router.self) var router
  @State var selected: UUID?
  @State var kind: Kind?
  @State var dateFilter = false
  @State var from = Dates.day(.now, plus: -30)
  @State var to = Date()
  init(pet: UUID? = nil, initial: Kind? = nil) {
    self.pet = pet
    _selected = State(initialValue: pet)
    _kind = State(initialValue: initial)
  }
  var body: some View {
    let rows = store.library.entries.filter { e in
      Kind.health.contains(e.kind) && (kind == nil || e.kind == kind)
        && (selected == nil || e.pet == selected)
        && (!dateFilter || (e.date >= Dates.day(from, plus: 0) && e.date < Dates.day(to, plus: 1)))
    }.sorted { $0.date > $1.date }
    List {
      Section {
        if pet == nil { PetFilter(pets: store.library.pets, selection: $selected) }
        Picker("类别", selection: $kind) {
          Text("全部类别").tag(nil as Kind?)
          ForEach(Kind.health) { Text($0.rawValue).tag(Optional($0)) }
        }
        Toggle("筛选日期", isOn: $dateFilter)
        if dateFilter {
          DatePicker("从", selection: $from, in: ...to, displayedComponents: .date)
          DatePicker("至", selection: $to, in: from..., displayedComponents: .date)
        }
      }
      Section {
        NavigationLink("用药计划与库存") { PlansView(pet: selected, medicinesOnly: true) }
        NavigationLink("疫苗接种教程") { CareGuideArticle(id: "vaccine") }
        NavigationLink("用药打卡教程") { CareGuideArticle(id: "meds") }
      }
      if kind == .weight {
        let weights = rows.filter { $0.grams != nil }.sorted { $0.date < $1.date }
        if !weights.isEmpty {
          Section("体重趋势（公斤）") {
            Chart(weights) { e in
              LineMark(
                x: .value("时间", e.date), y: .value("公斤", e.grams! / 1000),
                series: .value("宠物", e.pet.uuidString)
              ).foregroundStyle(by: .value("宠物", store.library.name(e.pet)))
              PointMark(x: .value("时间", e.date), y: .value("公斤", e.grams! / 1000)).foregroundStyle(
                by: .value("宠物", store.library.name(e.pet)))
            }.frame(height: 180)
          }
        }
      }
      Section("健康记录") {
        if rows.isEmpty { Text("尚无符合条件的记录").foregroundStyle(.secondary) }
        ForEach(rows) { e in
          NavigationLink {
            EntryDetail(id: e.id)
          } label: {
            EntryRow(e: e)
          }
        }
      }
    }.pageList().navigationTitle("健康簿").toolbar {
      if let id = selected ?? store.library.activePets.first?.id {
        Menu {
          ForEach(Kind.health) { k in
            Button(k.rawValue) {
              router.editor = .entry(
                Entry(pet: id, kind: k),
                choosePet: selected == nil && store.library.activePets.count > 1)
            }
          }
        } label: {
          Label("添加健康记录", systemImage: "plus")
        }
      }
    }
  }
}
struct ExpensesView: View {
  var pet: UUID?
  @Environment(CareStore.self) var store
  @Environment(Router.self) var router
  var body: some View {
    let records = store.library.entries.filter {
      $0.kind == .expense && (pet == nil || $0.pet == pet)
    }.sorted { $0.date > $1.date }
    let months = Dictionary(grouping: records) { Dates.format($0.date, "yyyy年MM月") }
    List {
      if months.isEmpty { Text("还没有花费记录") }
      ForEach(months.keys.sorted(by: >), id: \.self) { m in
        let list = months[m] ?? []
        Section(m + " · ¥" + Dates.number(Double(list.reduce(0) { $0 + ($1.cents ?? 0) }) / 100)) {
          ForEach(list) { e in
            NavigationLink {
              EntryDetail(id: e.id)
            } label: {
              EntryRow(e: e)
            }
          }
        }
      }
    }.pageList().navigationTitle("花费明细").toolbar {
      if let id = pet ?? store.library.activePets.first?.id {
        Button("记花费") { router.editor = .entry(Entry(pet: id, kind: .expense)) }
      }
    }
  }
}
