import SwiftUI

struct BafangStage: View {
  let firstVisit: Bool
  let selected: UUID?
  let activePets: [Pet]
  let saved: SavedRecord?
  let foreground: Bool

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var phase
  @Environment(\.dynamicTypeSize) private var typeSize
  @AppStorage("bafang.paused") private var paused = false
  @AppStorage("bafang.collapsed") private var collapsed = false
  @State private var response: Response?
  @State private var frame: CGImage?
  @State private var unavailable = false
  @State private var visible = true
  @State private var presented = false

  private struct Response: Equatable {
    let motion: BafangMotion
    let id = UUID()
  }

  private struct Playback: Equatable {
    let response: Response?
    let active: Bool
    let still: Bool
  }

  private var playback: Playback {
    Playback(response: response,
             active: presented && foreground && visible && phase == .active && !collapsed,
             still: paused || reduceMotion)
  }

  var body: some View {
    Group {
      if collapsed {
        Button {
          collapsed = false
        } label: {
          HStack {
            Label("展开八方", systemImage: "pawprint.fill").bold()
            Spacer()
            Image(systemName: "chevron.down")
          }.frame(minHeight: 44).padding(.horizontal, 14)
            .background(Ink.mint, in: RoundedRectangle(cornerRadius: 14))
        }.accessibilityIdentifier("bafang.expand")
      } else {
        VStack(spacing: 5) {
          if typeSize.isAccessibilitySize {
            portrait
            greeting
          } else {
            HStack(spacing: 5) {
              portrait
              greeting
            }
          }
          let count = typeSize.isAccessibilitySize ? 1 : (typeSize >= .xxLarge ? 2 : 4)
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: count)) {
            ForEach(BafangMotion.games, id: \.self) { action in
              Button { respond(action) } label: {
                Text(action.title).font(.subheadline.bold()).multilineTextAlignment(.center)
                  .frame(maxWidth: .infinity, minHeight: 44)
                  .background(Ink.page, in: RoundedRectangle(cornerRadius: 13))
                  .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Ink.text))
              }.accessibilityHint("仅与八方互动，不会新增照护记录")
                .accessibilityIdentifier("bafang." + action.rawValue)
            }
          }
        }.padding(10)
          .background(Ink.mint, in: RoundedRectangle(cornerRadius: 20))
          .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Ink.text, lineWidth: 1.5))
      }
    }
    .buttonStyle(.plain)
    .onGeometryChange(for: Bool.self) { proxy in
      guard let viewport = proxy.bounds(of: .scrollView) else { return true }
      return viewport.intersects(CGRect(origin: .zero, size: proxy.size))
    } action: { visible = $0 }
    .onAppear { presented = true }
    .onDisappear {
      presented = false
      response = nil
    }
    .task(id: playback) { await play(playback) }
    .onChange(of: selected) { response = nil }
    .onChange(of: playback.active) { if !playback.active { response = nil } }
    .onChange(of: saved) {
      guard let saved, playback.active,
        let action = BafangMotion.reaction(
          to: saved.entry, corrected: saved.corrected, selected: selected, activePets: activePets
        )
      else { return }
      respond(action)
    }
  }

  private var portrait: some View {
    Button { respond(.heart) } label: {
      Group {
        if let frame {
          Image(decorative: frame, scale: 1).resizable().scaledToFit()
        } else {
          Image(systemName: "pawprint.fill").font(.largeTitle)
        }
      }.frame(maxWidth: .infinity).frame(height: 160).contentShape(Rectangle())
    }
    .accessibilityLabel("和八方打招呼")
    .accessibilityValue(response?.motion.title ?? "坐姿")
    .accessibilityIdentifier("bafang.cat")
  }

  private var greeting: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 0) {
        Text("伙伴 · 八方").font(.subheadline.bold()).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        if !reduceMotion {
          Button {
            response = nil
            paused.toggle()
          } label: {
            Image(systemName: paused ? "play.fill" : "pause.fill")
              .font(.caption.bold()).frame(width: 30, height: 30)
              .background(Ink.page, in: Circle()).overlay(Circle().strokeBorder(Ink.text))
              .frame(width: 44, height: 44).contentShape(Rectangle())
          }.accessibilityLabel(paused ? "播放动画" : "暂停动画").accessibilityIdentifier("bafang.pause")
        }
        Button {
          collapsed = true
        } label: {
          Image(systemName: "chevron.up").font(.subheadline.bold())
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("收起八方").accessibilityIdentifier("bafang.collapse")
      }
      Text(response.map { $0.motion.title + "！" } ?? (firstVisit ? "初次见面！\n我是八方。" : "在这里，陪你\n一会儿。"))
        .font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("bafang.greeting")
      Text(unavailable ? "插画暂时无法显示" : (playback.still ? "已开启静态陪伴" : "点点我，打个招呼"))
        .font(.caption).foregroundStyle(Ink.text.opacity(0.78))
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func respond(_ motion: BafangMotion) {
    response = Response(motion: motion)
  }

  @MainActor private func play(_ request: Playback) async {
    guard request.active else { return }
    let action = request.response?.motion ?? .idle
    let images = await BafangArt.shared.frames(for: action)
    guard !Task.isCancelled else { return }
    unavailable = images.count != 6
    frame = images.first
    if unavailable || request.still {
      if !unavailable && action != .idle { frame = images[3] }
      if request.response != nil {
        try? await Task.sleep(for: .seconds(2))
        if !Task.isCancelled { response = nil }
      }
      return
    }
    var loops = 0
    repeat {
      for (index, image) in images.enumerated() {
        guard !Task.isCancelled else { return }
        frame = image
        do {
          try await Task.sleep(for: .milliseconds(action.milliseconds(for: index)))
        } catch { return }
      }
      loops += 1
    } while action == .idle || loops < action.repetitions
    if !Task.isCancelled { response = nil }
  }
}
