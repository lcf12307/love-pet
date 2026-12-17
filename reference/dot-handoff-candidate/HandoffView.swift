import SwiftUI
import UIKit

@MainActor
struct HandoffView: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var presenter = HandoffSharePresenter()
  @State private var refused = false
  @Environment(CareStore.self) private var store
  let initialPet: UUID?
  // A reappearing view must not silently replace an invalidated selection.
  @State private var didInitializeSelection = false
  @State private var selected: UUID?
  @State private var card: CareHandoff?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text("给接手的人").font(.title2.bold())
        Text("先看这一只宠物的今日摘要，再决定是否分享。不会发送照片、备注、药名剂量或联系方式。")
          .font(.subheadline).foregroundStyle(.secondary)
        if store.library.activePets.count > 1 {
          Picker("交接哪只宠物", selection: $selected) {
            Text("请选择").tag(nil as UUID?)
            ForEach(store.library.activePets) { pet in Text(pet.name).tag(Optional(pet.id)) }
          }.accessibilityIdentifier("handoff.pet")
        }
        if let card, store.library.activePets.contains(where: { $0.id == card.petID }), card.petID == selected {
          TimelineView(.periodic(from: card.created, by: 1)) { _ in
            let fresh = store.handoffLedger.isCurrent(card, at: Date(), revision: store.revision)
            VStack(alignment: .leading, spacing: 12) {
              HStack {
                Label(fresh ? "分享预览" : "摘要已过期", systemImage: fresh ? "doc.text" : "clock.arrow.circlepath")
                  .font(.headline)
                Spacer()
                Button("生成新版") { refresh() }.accessibilityIdentifier("handoff.refresh")
                Button {
                  shareTapped(card)
                } label: {
                  Label("分享", systemImage: "square.and.arrow.up").fixedSize()
                }
                .background(HandoffShareAnchor(presenter: presenter).allowsHitTesting(false))
                .disabled(!fresh || scenePhase != .active)
                .buttonStyle(.bordered).accessibilityIdentifier("handoff.share")
              }
              if !fresh {
                Text("已有新版、记录变化或已到期。请生成新版后重新核对。").font(.subheadline)
              } else if refused {
                Text("未打开分享面板。请确认选择和当前版本，再在前台重试。")
                  .font(.subheadline).accessibilityIdentifier("handoff.blocked")
              }
              Text("生成新版后，旧版不会自动撤回。请另行告知对方只按新版核对。")
                .font(.footnote).foregroundStyle(.secondary)
              Text("请和对方核对本版及接手意愿。此处不会自动收到回执。")
                .font(.subheadline).foregroundStyle(.secondary)
                .accessibilityIdentifier("handoff.manualCheck")
              Text(verbatim: card.text).font(.body)
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("handoff.preview")
            }.slab(Ink.page)
          }
        } else if let selected, store.library.activePets.contains(where: { $0.id == selected }) {
          VStack(alignment: .leading, spacing: 12) {
            Text("记录即将变化，暂不能生成有效摘要。请稍后重试。")
              .accessibilityIdentifier("handoff.shortWindow")
            Button("重新生成") { refresh() }.accessibilityIdentifier("handoff.retry")
          }.slab(Ink.mint)
        } else if selected == nil, store.library.activePets.count == 1,
                  let pet = store.library.activePets.first {
          let offeredRevision = store.revision
          VStack(alignment: .leading, spacing: 12) {
            Text("请先核对要交接的宠物。选择后只显示摘要，不会自动分享。")
              .font(.subheadline)
            Button {
              // An old control must not select a different pet, even with the same name.
              let pets = store.library.activePets
              guard scenePhase == .active, selected == nil,
                    store.revision == offeredRevision,
                    pets.count == 1, let current = pets.first,
                    current.id == pet.id, current.name == pet.name else { return }
              selected = current.id
            } label: {
              Text("选择 \(pet.name) 并核对")
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(scenePhase != .active)
            .accessibilityIdentifier("handoff.chooseRemaining")
          }.slab(Ink.mint)
        } else {
          Text("先选择一只宠物；不会混入其他宠物的记录。").slab(Ink.mint)
        }
      }.padding(20)
    }.background(Ink.page).navigationTitle("照护交接").navigationBarTitleDisplayMode(.inline)
      .onAppear {
        if !didInitializeSelection {
          didInitializeSelection = true
          let pets = store.library.activePets
          if selected == nil {
            if let initialPet {
              // A route for a pet that is no longer active is not consent to select another.
              selected = pets.first(where: { $0.id == initialPet })?.id
            } else if pets.count == 1 {
              selected = pets[0].id
            }
          }
        }
        refreshIfNeeded()
      }
      .onChange(of: selected) { refreshIfNeeded() }
      .onChange(of: store.library.activePets.map(\.id)) {
        if !store.library.activePets.contains(where: { $0.id == selected }) { selected = nil; card = nil }
      }
  }

  private func refreshIfNeeded() {
    guard selected != card?.petID else { return }
    refused = false
    let library = store.library, revision = store.revision
    card = selected.flatMap {
      store.handoffLedger.preview(from: library, for: $0, now: Date(), revision: revision)
    }
  }

  private func refresh() {
    refused = false
    let library = store.library, revision = store.revision
    card = selected.flatMap {
      store.handoffLedger.issue(from: library, for: $0, now: Date(), revision: revision)
    }
  }

  private func shareTapped(_ tapped: CareHandoff) {
    // The rendered disabled state is not an authorization check.
    let opened = presenter.open {
      store.handoffLedger.payloadForTap(tapped, displayed: card, selected: selected,
        library: store.library, revision: store.revision,
        foreground: scenePhase == .active, now: Date(), tick: ContinuousClock().now)
    }
    refused = !opened
  }
}

/// Anchor to this button's own scene: never search for a different app window.
/// The payload closure is synchronous, evaluated immediately before the system sheet.
@MainActor
private final class HandoffSharePresenter {
  weak var anchor: UIViewController?

  func open(_ checkedPayload: () -> String?) -> Bool {
    guard let host = anchor, let source = host.viewIfLoaded,
          source.window?.windowScene?.activationState == .foregroundActive,
          host.presentedViewController == nil, !host.isBeingDismissed,
          let text = checkedPayload() else { return false }
    let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
    sheet.popoverPresentationController?.sourceView = source
    sheet.popoverPresentationController?.sourceRect = source.bounds
    host.present(sheet, animated: true)
    // This indicates only an attempted presentation. It never mutates care/receipt data.
    return true
  }
}

@MainActor
private struct HandoffShareAnchor: UIViewControllerRepresentable {
  let presenter: HandoffSharePresenter
  func makeUIViewController(context: Context) -> UIViewController {
    let controller = UIViewController()
    controller.view.backgroundColor = .clear
    presenter.anchor = controller
    return controller
  }
  func updateUIViewController(_ controller: UIViewController, context: Context) {
    presenter.anchor = controller
  }
}
