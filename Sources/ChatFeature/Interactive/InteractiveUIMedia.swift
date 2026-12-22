import Models
import SwiftUI

/// The model can name a media item only by its opaque reference from this reply's own searches.
struct InteractiveUIMediaIndex: Sendable {
    let byRef: [String: WebSearchMedia]
    let pictures: [SearchGallery.Picture]

    init(_ results: [WebSearchMedia]) {
        pictures = SearchGallery(media: results).images
        byRef = Dictionary(
            results.compactMap { item in item.mediaRef.map { ($0, item) } },
            uniquingKeysWith: { first, _ in first })
    }
}

/// Compact orientations mirror the desktop: similar visual area for
/// horizontal, square and vertical media, irrespective of image or video.
enum InteractiveMediaOrientation: String {
    case landscape, square, portrait

    init?(width: CGFloat, height: CGFloat) {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        let ratio = width / height
        if ratio >= 1.15 { self = .landscape }
        else if ratio <= 1 / 1.15 { self = .portrait }
        else { self = .square }
    }

    var ratio: CGFloat {
        switch self {
        case .landscape: 4.0 / 3
        case .portrait: 3.0 / 4
        case .square: 1
        }
    }

    var compactWidth: CGFloat {
        switch self {
        case .landscape: 112
        case .portrait: 84
        case .square: 98
        }
    }
}

struct InteractiveUIMedia: View {
    let item: WebSearchMedia
    let node: InteractiveUINode
    var thumbnailOnly = false
    var pictures: [SearchGallery.Picture] = []
    @Environment(\.openURL) private var openURL
    @State private var viewer = false
    @State private var measuredOrientation: InteractiveMediaOrientation?

    var body: some View {
        let gallery = SearchGallery(media: [item])
        Group {
            if let picture = gallery.images.first {
                SearchThumbnail(
                    url: picture.preview, trustedURLs: gallery.trustedURLs,
                    title: node.text("alt").isEmpty ? picture.title : node.text("alt"),
                    fit: .fill, onDimensions: onDimensions
                ) {
                    viewer = true
                }
                .aspectRatio(orientation.ratio, contentMode: .fit)
                .fullScreenCover(isPresented: $viewer) {
                    let all = pictures.isEmpty ? [picture] : pictures
                    let start = all.firstIndex { $0.preview == picture.preview } ?? 0
                    ImageViewer(pages: all.enumerated().map { index, image in
                        .init(id: index, source: .search(image), caption: image.title, link: image.sourceURL)
                    }, start: start)
                }
            } else if let video = gallery.videos.first {
                Button {
                    openURL(video.url)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Rectangle().fill(.fill.tertiary)
                            .aspectRatio(videoRatio, contentMode: .fit)
                            .overlay {
                                if let thumbnail = video.thumbnail {
                                    SearchThumbnail(
                                        url: thumbnail, trustedURLs: gallery.trustedURLs, title: video.title,
                                        cornerRadius: 0, offersTapToLoad: false,
                                        onDimensions: onDimensions, open: {}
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
        .frame(width: compact ? orientation.compactWidth : nil)
    }

    private var compact: Bool { node.text("size") == "compact" || thumbnailOnly }

    private var explicitOrientation: InteractiveMediaOrientation? {
        InteractiveMediaOrientation(rawValue: node.text("ratio"))
    }

    private var metadataOrientation: InteractiveMediaOrientation? {
        guard let width = item.width, let height = item.height else { return nil }
        return InteractiveMediaOrientation(width: CGFloat(width), height: CGFloat(height))
    }

    private var orientation: InteractiveMediaOrientation {
        explicitOrientation ?? metadataOrientation ?? measuredOrientation ?? .landscape
    }

    private var videoRatio: CGFloat {
        if compact || explicitOrientation != nil || orientation != .landscape { return orientation.ratio }
        return 16.0 / 9
    }

    private var onDimensions: ((CGSize) -> Void)? {
        guard explicitOrientation == nil, metadataOrientation == nil else { return nil }
        return { size in
            if let measured = InteractiveMediaOrientation(width: size.width, height: size.height) {
                measuredOrientation = measured
            }
        }
    }
}
