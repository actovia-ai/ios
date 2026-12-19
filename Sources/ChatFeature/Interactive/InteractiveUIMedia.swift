import Models
import SwiftUI

/// The model can name a media item only by its opaque reference from this reply's own searches.
struct InteractiveUIMediaIndex: Sendable {
    let byRef: [String: WebSearchMedia]

    init(_ results: [WebSearchMedia]) {
        byRef = Dictionary(
            results.compactMap { item in item.mediaRef.map { ($0, item) } },
            uniquingKeysWith: { first, _ in first })
    }
}

struct InteractiveUIMedia: View {
    let item: WebSearchMedia
    let node: InteractiveUINode
    var thumbnailOnly = false
    @Environment(\.openURL) private var openURL
    @State private var viewer = false

    var body: some View {
        let gallery = SearchGallery(media: [item])
        Group {
            if let picture = gallery.images.first {
                SearchThumbnail(
                    url: picture.preview, trustedURLs: gallery.trustedURLs,
                    title: node.text("alt").isEmpty ? picture.title : node.text("alt"),
                    fit: node.text("fit") == "contain" ? .fit : .fill
                ) {
                    viewer = true
                }
                .aspectRatio(ratio, contentMode: .fit)
                .fullScreenCover(isPresented: $viewer) {
                    ImageViewer(pages: [
                        .init(id: 0, source: .search(picture), caption: picture.title, link: picture.sourceURL)
                    ], start: 0)
                }
            } else if let video = gallery.videos.first {
                Button {
                    openURL(video.url)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Rectangle().fill(.fill.tertiary)
                            .aspectRatio(16.0 / 9, contentMode: .fit)
                            .overlay {
                                if let thumbnail = video.thumbnail {
                                    SearchThumbnail(
                                        url: thumbnail, trustedURLs: gallery.trustedURLs, title: video.title,
                                        cornerRadius: 0, offersTapToLoad: false, open: {}
                                    )
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                                }
                            }
                            .overlay {
                                Image(systemName: "play.circle.fill").font(.largeTitle)
                                    .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.55))
                            }
                            .clipShape(CardStyle.innerShape)
                        if !thumbnailOnly {
                            Text(verbatim: video.title).font(.subheadline.weight(.medium)).lineLimit(3)
                            if let meta = SearchVideoCards.meta(video) {
                                Text(verbatim: meta).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: SearchMediaText.video(video.title)))
                .accessibilityAddTraits(.isLink)
            }
        }
        .frame(width: node.text("size") == "compact" ? 112 : nil)
    }

    private var ratio: CGFloat {
        switch node.text("ratio") {
        case "square": 1
        case "portrait": 3.0 / 4
        default: 4.0 / 3
        }
    }
}
