import Foundation

/// One day of the last seven local calendar days. Counts are records, never food totals.
struct RecentCare {
  enum Source: String, CaseIterable {
    case all = "全部"
    case manual = "手记"
    case device = "设备"
  }

  enum Item: Identifiable {
    case manual(Entry)
    case device(Dispense, linked: Bool)

    var id: String {
      switch self {
      case .manual(let entry): "entry/" + entry.id.uuidString
      case .device(let event, _): "device/" + event.id
      }
    }

    var date: Date {
      switch self {
      case .manual(let entry): entry.date
      case .device(let event, _): event.date
      }
    }

    var source: Source {
      switch self {
      case .manual: .manual
      case .device: .device
      }
    }
  }

  let days: [Date]
  let day: Date
  private let items: [Item]
  private let manualCount: Int

  init(_ library: Library, selected: UUID?, day requested: Date?, now: Date) {
    let today = Dates.calendar.startOfDay(for: now)
    let days = (-6...0).map { Dates.day(today, plus: $0) }
    self.days = days
    let requestedDay = requested.map { Dates.calendar.startOfDay(for: $0) } ?? today
    let day = days.contains(requestedDay) ? requestedDay : today
    self.day = day
    let interval = day..<Dates.day(day, plus: 1)
    let active = Set(library.activePets.map(\.id))
    func visible(_ pet: UUID?) -> Bool {
      guard let pet else { return selected == nil }
      return active.contains(pet) && (selected == nil || selected == pet)
    }

    let events = library.events.filter {
      $0.date <= now && interval.contains($0.date) && visible($0.pet)
    }
    // A linked meal may be on the other side of midnight. Ignore stale or cross-pet links.
    let linkedIDs = Set(events.compactMap(\.meal))
    var meals: [UUID: UUID] = [:]
    var rows: [Item] = []
    for entry in library.entries where entry.date <= now && visible(entry.pet) {
      if entry.kind == .meal && linkedIDs.contains(entry.id) { meals[entry.id] = entry.pet }
      if interval.contains(entry.date) { rows.append(.manual(entry)) }
    }
    manualCount = rows.count
    for event in events {
      let linked = event.pet != nil && event.meal.flatMap { meals[$0] } == event.pet
      rows.append(.device(event, linked: linked))
    }
    items = rows.sorted {
      $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date
    }
  }

  func count(_ source: Source) -> Int {
    switch source {
    case .all: items.count
    case .manual: manualCount
    case .device: items.count - manualCount
    }
  }

  func records(_ source: Source) -> [Item] {
    source == .all ? items : items.filter { $0.source == source }
  }
}

import SwiftUI

struct RecentCareView: View {
  @Environment(CareStore.self) private var store
  @State private var selected: UUID?
  @State private var day: Date?
  @State private var source = RecentCare.Source.all

  init(selected: UUID?) {
    _selected = State(initialValue: selected)
  }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 60)) { clock in
      let history = RecentCare(store.library, selected: selected, day: day, now: clock.date)
      let pets = store.library.activePets
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 16) {
          if let selected, !pets.contains(where: { $0.id == selected }) {
            Text("这只宠物已归档或移除")
            Button("查看全部宠物") { self.selected = nil }.buttonStyle(DarkButton())
          } else {
            PetFilter(pets: pets, selection: $selected).frame(minHeight: 44)
            dates(history)
            Text("\(Dates.format(history.day, "M月d日")) · \(history.count(source)) 条")
              .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
              HStack(spacing: 8) { filters(history) }
              VStack(spacing: 8) { filters(history) }
            }
            if history.count(source) == 0 {
              let message = source == .all ? "这天还没有记录" : "这天没有\(source.rawValue)记录"
              Label(message, systemImage: "calendar").font(.headline).slab()
            } else {
              if source != .manual && history.count(.device) > 0 {
                Text("设备上报单独展示，不计入人工实喂。").font(.footnote)
              }
              ForEach(history.records(source)) { item in
                switch item {
                case .manual(let entry):
                  NavigationLink { EntryDetail(id: entry.id) } label: { manualRow(entry) }
                    .buttonStyle(.plain)
                case .device(let event, let linked):
                  NavigationLink { FeedEventEditor(id: event.id) } label: {
                    deviceRow(event, linked: linked)
                  }.buttonStyle(.plain)
                }
              }
            }
          }
        }.padding(.horizontal, 16).padding(.bottom, 24)
      }.background(Ink.page)
    }
    .navigationTitle("近七天").navigationBarTitleDisplayMode(.inline)
  }

  private func dates(_ history: RecentCare) -> some View {
    ViewThatFits(in: .horizontal) {
      dayButtons(history)
      ScrollView(.horizontal) {
        dayButtons(history)
      }.defaultScrollAnchor(.trailing)
    }
  }

  private func dayButtons(_ history: RecentCare) -> some View {
    HStack(spacing: 4) {
      ForEach(history.days, id: \.self) { date in
        let today = date == history.days.last
        let current = date == history.day
        Button {
          day = today ? nil : date
        } label: {
          VStack(spacing: 5) {
            Text(today ? "今天" : Dates.format(date, "EE")).font(.caption)
            Text(Dates.format(date, "d")).font(.headline.monospacedDigit())
          }
          .fixedSize(horizontal: true, vertical: false)
          .frame(minWidth: 40, maxWidth: .infinity, minHeight: 60)
          .padding(.vertical, 4)
          .background(today ? Ink.yellow : Ink.wash, in: RoundedRectangle(cornerRadius: 12))
          .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(current ? Ink.text : .clear, lineWidth: 2))
          .contentShape(Rectangle())
        }.buttonStyle(.plain)
          .accessibilityLabel(Dates.format(date, "M月d日 EEEE") + (today ? "，今天" : ""))
          .accessibilityAddTraits(current ? .isSelected : [])
      }
    }
  }

  private func filters(_ history: RecentCare) -> some View {
    ForEach(RecentCare.Source.allCases, id: \.self) { option in
      let current = option == source
      Button {
        source = option
      } label: {
        Text("\(option.rawValue) \(history.count(option))")
          .font(.subheadline.bold()).monospacedDigit()
          .fixedSize(horizontal: true, vertical: false)
          .padding(.horizontal, 10)
          .frame(maxWidth: .infinity, minHeight: 44)
          .foregroundStyle(current ? Color.white : Ink.text)
          .background(current ? Ink.text : Ink.wash, in: Capsule())
          .contentShape(Rectangle())
      }.buttonStyle(.plain)
        .accessibilityLabel("\(option.rawValue)，\(history.count(option)) 条")
        .accessibilityAddTraits(current ? .isSelected : [])
    }
  }

  private func manualRow(_ entry: Entry) -> some View {
    let value = entry.displayQuantity(store.library.preferences.weightUnit)
    let title = [entry.heading, value].filter { !$0.isEmpty }.joined(separator: " · ")
    return record(
      source: "手记", date: entry.date, title: title, icon: entry.kind.icon,
      detail: [store.library.name(entry.pet), entry.title.isEmpty ? "" : entry.kind.rawValue],
      color: Ink.wash)
  }

  private func deviceRow(_ event: Dispense, linked: Bool) -> some View {
    let device = store.library.feeders.first {
      let key = $0.device.isEmpty ? $0.entity : $0.device
      return $0.server.absoluteString + "|" + key + "|" + $0.entity == event.feeder
    }
    let quantity = event.amount.map { Dates.number($0) + " " + event.unit } ?? "数量未上报"
    let owner = event.pet == nil ? "未分配" : store.library.name(event.pet)
    return record(
      source: "设备 · " + (device?.name ?? "Home Assistant"), date: event.date,
      title: event.mode.rawValue + " · " + quantity, icon: "dot.radiowaves.left.and.right",
      detail: [owner, linked ? "已关联餐次" : "", event.uncertain ? "来源不确定，请核对" : ""],
      color: Ink.mint)
  }

  private func record(
    source: String, date: Date, title: String, icon: String, detail: [String], color: Color
  ) -> some View {
    HStack {
      VStack(alignment: .leading, spacing: 6) {
        Text(Dates.format(date, "HH:mm") + " · " + source).font(.subheadline.monospacedDigit())
        Label(title, systemImage: icon).font(.headline)
        Text(detail.filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline)
      }.fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 4)
      Image(systemName: "chevron.right").accessibilityHidden(true)
    }
    .multilineTextAlignment(.leading).slab(color)
    .accessibilityElement(children: .combine)
  }
}
