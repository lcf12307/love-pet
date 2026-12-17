import ImageIO
import SwiftUI

private struct Guide: Decodable, Identifiable {
    let id: String
    let title: String
    let audience: String
    let summary: String
    let asOf: String
    let steps: [String]
    let sourceTitle: String
    let sourceURL: URL

    static func load() throws -> [Guide] {
        guard let url = Bundle.module.url(forResource: "guides", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode([Guide].self, from: Data(contentsOf: url))
    }
}

private enum Paper {
    static let page = Color(red: 0.97, green: 0.96, blue: 0.91)
    static let card = Color(red: 1, green: 0.994, blue: 0.96)
    static let ink = Color(red: 0.14, green: 0.15, blue: 0.13)
    static let secondary = Color(red: 0.31, green: 0.33, blue: 0.28)
    static let mint = Color(red: 0.73, green: 0.90, blue: 0.83)
}

private struct Poster: View {
    let id: String
    let width: CGFloat
    @State private var picture: CGImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            Paper.card
            if let picture {
                Image(decorative: picture, scale: 1)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(Paper.secondary)
            }
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .accessibilityHidden(true)
        .task(id: id) {
            guard let url = Bundle.module.url(forResource: id, withExtension: "jpg", subdirectory: "Posters") else { return }
            let longestEdge = min(1440, Int(width * scale * 4 / 3))
            let result = await Task.detached(priority: .userInitiated) {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil as CGImage? }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: longestEdge
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
            if !Task.isCancelled { picture = result }
        }
    }
}

/// Embed in the app's current NavigationStack to open an offline guide.
public struct CareGuidesView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    private let guides: Result<[Guide], Error>

    public init() {
        guides = Result { try Guide.load() }
    }

    public var body: some View {
        ScrollView {
            switch guides {
            case .success(let items):
                let column = GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 320 : 150), spacing: 12, alignment: .top)
                LazyVGrid(columns: [column], alignment: .leading, spacing: 20) {
                    ForEach(items) { guide in
                        NavigationLink {
                            GuideDetail(guide: guide)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Poster(id: guide.id, width: 280)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                Text(guide.title).font(.headline)
                                Text(guide.audience).font(.subheadline).foregroundStyle(Paper.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(guide.title)，\(guide.audience)")
                        .accessibilityIdentifier("guide-" + guide.id)
                    }
                }
                .padding()
            case .failure:
                ContentUnavailableView("教程暂时无法读取", systemImage: "book.closed", description: Text("请检查是否已安装完整版本。"))
            }
        }
        .foregroundStyle(Paper.ink)
        .background(Paper.page)
        .navigationTitle("养宠课堂")
        .toolbarBackground(Paper.page, for: .navigationBar)
        .toolbarColorScheme(.light, for: .navigationBar)
    }
}

private struct GuideDetail: View {
    let guide: Guide

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Poster(id: guide.id, width: 620)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                Text(guide.audience)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Paper.mint, in: Capsule())
                Text(guide.title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text(guide.summary).font(.title3.weight(.medium))
                ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(String(index + 1)).font(.headline.monospacedDigit())
                        Text(step).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                }
                Divider()
                Text("资料来源").font(.headline).accessibilityAddTraits(.isHeader)
                Link(guide.sourceTitle, destination: guide.sourceURL)
                    .underline()
                    .foregroundStyle(Paper.ink)
                Text("资料核对日 " + guide.asOf).font(.footnote).foregroundStyle(Paper.secondary)
            }
            .lineSpacing(3)
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Paper.ink)
        .background(Paper.page)
        .navigationTitle(guide.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Paper.page, for: .navigationBar)
        .toolbarColorScheme(.light, for: .navigationBar)
    }
}

public struct CareGuideArticle: View {
    private let id: String
    public init(id: String) { self.id = id }
    public var body: some View {
        if let guide = try? Guide.load().first(where: { $0.id == id }) {
            GuideDetail(guide: guide)
        } else {
            ContentUnavailableView("教程暂时无法读取", systemImage: "book.closed")
        }
    }
}
