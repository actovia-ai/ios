import Models
import SwiftUI

/// `create_artifact`: the artifact itself, in the chat, the way the desktop shows it — the computer's own sandbox page,
/// live, as tall as it draws up to a limit, and a button that opens it full screen. When the phone cannot show it, a
/// line says to view it on the computer.
public struct ArtifactCard: View {
    let artifact: ArtifactResult
    @State private var showsFullScreen = false
    @Environment(\.artifactPreviewCache) private var sharedCache
    @State private var localCache = LazyBox<ArtifactPreviewCache>()

    public init(artifact: ArtifactResult) {
        self.artifact = artifact
    }

    public var body: some View {
        let cache = sharedCache ?? localCache.value { ArtifactPreviewCache() }
        let preview = cache.preview(for: artifact)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "chart.bar.doc.horizontal")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.tint)
                        .frame(width: 36, height: 36)
                        .background(.tint.opacity(0.12), in: CardStyle.innerShape)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: ArtifactCardRules.title(artifact))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                        Text("ios:chat.artifact.card.kind")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                if preview.state.offersFullScreen {
                    Button {
                        if preview.state.isFallback { preview.retry() }
                        preview.isPresentedFullScreen = true
                        cache.update(preview, isVisible: true, canStart: true)
                        showsFullScreen = true
                    } label: {
                        Label("ios:chat.artifact.card.fullScreen", systemImage: "arrow.up.left.and.arrow.down.right")
                            .labelStyle(.iconOnly)
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .background(.fill.tertiary, in: .circle)
                    .transition(.opacity)
                }
            }
            .cardHeader()
            ArtifactInlineView(
                artifact: artifact, preview: preview, cache: cache, isFullscreen: showsFullScreen)
                .padding(.horizontal, CardStyle.inset)
                .padding(.bottom, CardStyle.inset)
        }
        .modifier(CardSurface())
        .fullScreenCover(isPresented: $showsFullScreen) {
            ArtifactPreviewScreen(artifact: artifact, preview: preview)
        }
    }
}

enum ArtifactCardRules {
    static func title(_ artifact: ArtifactResult) -> String {
        let title = artifact.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty
            ? String(localized: "ios:chat.artifact.card.kind", defaultValue: "Artifact", comment: "An artifact card's kind, under its title; also its title when it has none.")
            : title
    }

    /// The artifact's code: its row's, or the computer's when the row came without it (empty when neither has it).
    static func code(of artifact: ArtifactResult, from source: ArtifactSandboxSource?) async -> String {
        guard artifact.code.isEmpty, let source, let chatId = artifact.chatId else { return artifact.code }
        return (try? await source.code(chatId, artifact.artifactId)) ?? ""
    }
}

/// What the card has heard from its web view, apart from it so it can be tested: how the render went, and how tall
/// the artifact is. The height outlives the web view, so a card scrolled far away and back keeps its place.
struct ArtifactInlineState: Equatable {
    /// Before the artifact has said how tall it is: about a chart's height, so the list moves little when it does.
    static let placeholderHeight: CGFloat = 220
    /// The tallest the card shows; the rest fades out, and full screen has it all.
    static let maxHeight: CGFloat = 420
    static let minHeight: CGFloat = 44
    /// The fade at the bottom of an artifact taller than the card.
    static let fadeHeight: CGFloat = 56

    private(set) var phase: ArtifactPreviewPhase = .loading
    private(set) var reportedHeight: CGFloat?
    private(set) var hasRendered = false
    private var pendingHeight: CGFloat?
    private var pendingFailure: ArtifactFallbackReason?

    /// The card's height for the artifact: as reported once it has rendered, within the limits; the placeholder before.
    var height: CGFloat {
        guard let reportedHeight else { return Self.placeholderHeight }
        return min(max(reportedHeight.rounded(.up), Self.minHeight), Self.maxHeight)
    }

    /// Taller than the card: the bottom fades out.
    var overflows: Bool { (reportedHeight ?? 0) > Self.maxHeight }

    var hasPendingLayout: Bool { pendingHeight != nil || pendingFailure != nil }

    var isFallback: Bool {
        if case .fallback = phase { return true }
        return false
    }

    /// Full screen reuses the live artifact document; after a fallback it remains available only if it rendered here.
    var offersFullScreen: Bool { !isFallback || hasRendered }

    mutating func apply(_ event: ArtifactPreviewEvent, deferLayout: Bool = false) {
        guard pendingFailure == nil else { return }
        switch event {
        case .resized(let height):
            // The sandbox measures its "waiting" line too; only the artifact's own height sizes the card.
            guard phase == .rendered else { return }
            if deferLayout {
                pendingHeight = height
            } else {
                pendingHeight = nil
                reportedHeight = height
            }
        default:
            let next = ArtifactPreviewRules.next(phase, on: event)
            if deferLayout, case .fallback(let reason) = next {
                pendingFailure = reason
            } else {
                phase = next
                if phase == .rendered { hasRendered = true }
            }
        }
    }

    mutating func settleLayout() {
        if let pendingHeight {
            reportedHeight = pendingHeight
            self.pendingHeight = nil
        }
        if let pendingFailure {
            phase = .fallback(pendingFailure)
            self.pendingFailure = nil
        }
    }

    /// An evicted preview loads again at its last measured height.
    mutating func reload() {
        if phase == .rendered { retry() }
    }

    mutating func retry() {
        phase = .loading
        pendingFailure = nil
        pendingHeight = nil
    }
}

extension EnvironmentValues {
    @Entry var artifactPreviewCache: ArtifactPreviewCache?
}

@MainActor
@Observable
final class ArtifactCardPreview {
    var state = ArtifactInlineState()
    let webView = ArtifactWebViewSession()
    var code: String?
    fileprivate(set) var isResident = false
    var defersLayout = true
    var isPresentedFullScreen = false

    func apply(_ event: ArtifactPreviewEvent) {
        if isPresentedFullScreen, case .resized = event { return }
        state.apply(event, deferLayout: defersLayout && !isPresentedFullScreen)
    }

    func load(_ artifact: ArtifactResult, source: ArtifactSandboxSource?) async {
        guard isResident, state.phase == .loading else { return }
        if code == nil {
            let fetched = await ArtifactCardRules.code(of: artifact, from: source)
            guard !Task.isCancelled, isResident else { return }
            code = fetched
        }
        guard source != nil, let code, !code.isEmpty else {
            apply(.unavailable)
            return
        }
        try? await Task.sleep(for: ArtifactPreviewRules.timeout)
        if !Task.isCancelled, isResident { apply(.timedOut) }
    }

    func retry() {
        webView.release()
        state.retry()
    }

    fileprivate func evict() {
        webView.release()
        code = nil
        state.reload()
        isResident = false
    }
}

/// Keeps the most recently viewed WebKit documents for this chat, including their in-page state. Only
/// a visible card whose scroll has settled may request a new document. Offscreen documents are evicted
/// only when another visible artifact needs room. Lightweight height and failure state survives eviction.
@MainActor
final class ArtifactPreviewCache {
    private struct Key: Hashable {
        let chatId: String?
        let artifactId: String
        let code: String
    }

    private let limit: Int
    private var previews: [Key: ArtifactCardPreview] = [:]
    private var resident: [ArtifactCardPreview] = []
    private var visible: Set<ObjectIdentifier> = []
    private var waiting: [ArtifactCardPreview] = []

    init(limit: Int = 4) {
        precondition(limit > 0)
        self.limit = limit
    }

    func preview(for artifact: ArtifactResult) -> ArtifactCardPreview {
        let key = Key(chatId: artifact.chatId, artifactId: artifact.artifactId, code: artifact.code)
        if let preview = previews[key] { return preview }
        let preview = ArtifactCardPreview()
        previews[key] = preview
        return preview
    }

    func update(_ preview: ArtifactCardPreview, isVisible: Bool, canStart: Bool) {
        let id = ObjectIdentifier(preview)
        if isVisible {
            if visible.insert(id).inserted, let index = resident.firstIndex(where: { $0 === preview }) {
                resident.append(resident.remove(at: index))
            }
        } else {
            visible.remove(id)
        }

        if isVisible, canStart, !preview.isResident {
            if !waiting.contains(where: { $0 === preview }) { waiting.append(preview) }
        } else {
            waiting.removeAll { $0 === preview }
        }
        admitWaiting()
    }

    private func admitWaiting() {
        while let next = waiting.first {
            if resident.count == limit {
                guard let index = resident.firstIndex(where: { !visible.contains(ObjectIdentifier($0)) }) else { return }
                resident.remove(at: index).evict()
            }
            waiting.removeFirst()
            next.isResident = true
            resident.append(next)
        }
    }
}

private struct ArtifactInlineView: View {
    let artifact: ArtifactResult
    let preview: ArtifactCardPreview
    let cache: ArtifactPreviewCache
    let isFullscreen: Bool
    @Environment(\.artifactSandbox) private var source
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.transcriptScrollActivity) private var scrollActivity
    @State private var isVisible = false

    private var state: ArtifactInlineState { preview.state }
    private var isScrolling: Bool { scrollActivity?.isScrolling == true }
    private var shouldLoad: Bool {
        preview.isResident && isVisible && !isFullscreen && !state.isFallback
    }

    var body: some View {
        Group {
            if state.isFallback {
                fallback
            } else if isFullscreen {
                Color.clear.frame(height: state.height)
            } else {
                artifactView
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            let card = proxy.frame(in: .local)
            return proxy.bounds(of: .scrollView).map { $0.intersects(card) } ?? true
        } action: { visible in
            isVisible = visible
            updateDemand()
        }
        .onAppear { updateDemand() }
        .onChange(of: isScrolling) { updateDemand() }
        .onChange(of: state.isFallback) { updateDemand() }
        .onChange(of: isFullscreen) { updateDemand() }
        .onDisappear {
            isVisible = false
            updateDemand()
        }
        .task(id: shouldLoad) {
            if shouldLoad { await preview.load(artifact, source: source) }
        }
    }

    private var artifactView: some View {
        ZStack {
            if preview.isResident, isVisible, let source, let code = preview.code, !code.isEmpty {
                ArtifactWebView(
                    session: preview.webView, source: source, code: code, artifactId: artifact.artifactId,
                    colorScheme: colorScheme, layout: .card
                ) { [weak preview] event in
                    preview?.apply(event)
                }
                .opacity(state.phase == .rendered ? 1 : 0)
            }
            if !preview.isResident || !isVisible || state.phase != .rendered {
                Rectangle().fill(.fill.quaternary)
            }
            if shouldLoad, state.phase != .rendered {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(Text("ios:chat.artifact.preview.loading"))
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: state.height)
        .mask {
            if state.overflows {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 1 - ArtifactInlineState.fadeHeight / state.height),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
            } else {
                Color.black
            }
        }
        .clipShape(CardStyle.innerShape)
        .animation(.easeOut(duration: 0.2), value: state.phase)
    }

    private var fallback: some View {
        Label {
            Text(fallbackLine)
        } icon: {
            Image(systemName: "desktopcomputer")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .transition(.opacity)
    }

    private var fallbackLine: String {
        if case .fallback(.outdatedComputer) = state.phase {
            return String(
                localized: "ios:chat.artifact.inline.outdated",
                defaultValue: "Update Actovia on your computer to see this here.",
                comment: "Shown in an artifact's card in the chat, instead of the artifact, when the computer's Actovia is too old to serve it to the phone.")
        }
        return String(
            localized: "ios:chat.artifact.fallback.title", defaultValue: "View it on your computer",
            comment: "Title shown instead of an artifact preview that cannot be shown on the phone.")
    }

    private func updateDemand() {
        preview.isPresentedFullScreen = isFullscreen
        preview.defersLayout = isScrolling || !isVisible
        if !preview.defersLayout, state.hasPendingLayout { preview.state.settleLayout() }
        let visible = isFullscreen || (isVisible && !state.isFallback)
        cache.update(preview, isVisible: visible, canStart: isFullscreen || !isScrolling)
    }
}

/// The artifact, full screen, rendered by the computer's sandbox page — or, when that cannot happen, the calm state
/// that sends the reader to the computer.
struct ArtifactPreviewScreen: View {
    let artifact: ArtifactResult
    let preview: ArtifactCardPreview
    @Environment(\.artifactSandbox) private var source
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    private var state: ArtifactInlineState { preview.state }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(.systemBackground).ignoresSafeArea()
                if preview.isResident, let source, let code = preview.code, !code.isEmpty {
                    ArtifactWebView(
                        session: preview.webView, source: source, code: code, artifactId: artifact.artifactId,
                        colorScheme: colorScheme
                    ) { [weak preview] event in
                        preview?.apply(event)
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .opacity(state.phase == .rendered ? 1 : 0)
                }
                switch state.phase {
                case .loading:
                    ProgressView {
                        Text("ios:chat.artifact.preview.loading")
                    }
                    .foregroundStyle(.secondary)
                case .rendered:
                    EmptyView()
                case .fallback(let reason):
                    ArtifactFallbackView(reason: reason)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: state.phase)
            .navigationTitle(Text(verbatim: ArtifactCardRules.title(artifact)))
            .navigationBarTitleDisplayMode(.inline)
            .screenTitle(ArtifactCardRules.title(artifact))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .task(id: preview.isResident) { await preview.load(artifact, source: source) }
    }
}

/// "See it on your computer": what the phone says, full screen, when it cannot render an artifact.
struct ArtifactFallbackView: View {
    let reason: ArtifactFallbackReason

    var body: some View {
        ContentUnavailableView {
            Label("ios:chat.artifact.fallback.title", systemImage: "desktopcomputer")
        } description: {
            VStack(spacing: 10) {
                Text(message)
                if case .renderFailed(let error) = reason, let line = ArtifactPreviewRules.displayMessage(error) {
                    Text(verbatim: line)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var message: String {
        switch reason {
        case .outdatedComputer:
            String(
                localized: "ios:chat.artifact.fallback.outdated",
                defaultValue: "Update Actovia on your computer to preview artifacts on iPhone. Until then, open this chat there to see it.",
                comment: "Shown instead of an artifact preview when the computer's Actovia is too old to serve it.")
        case .unreachable:
            String(
                localized: "ios:chat.artifact.fallback.unreachable",
                defaultValue: "The preview couldn't load. Open this chat in Actovia on your computer to see it.",
                comment: "Shown instead of an artifact preview when the computer did not answer in time.")
        case .renderFailed:
            String(
                localized: "ios:chat.artifact.fallback.failed",
                defaultValue: "This artifact can't be shown on iPhone. Open this chat in Actovia on your computer to see it.",
                comment: "Shown instead of an artifact preview when its code did not render on the phone.")
        }
    }
}
