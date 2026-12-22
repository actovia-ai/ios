import MarkdownKit
import Models
import NetworkingKit
import OdyKit
import SwiftUI
import UniformTypeIdentifiers

/// What a new chat opens on when a widget's round button started it: the camera, or recording (`ChatDetailView`'s
/// `initialOpening`). The widget's own link type lives in WidgetKitShared, which this module does not see.
public enum ComposerOpening: Sendable {
    case camera, voice
}

public struct ChatDetailView: View, Equatable {
    private let chatId: String

    public nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.chatId == rhs.chatId && lhs.title == rhs.title && lhs.isNew == rhs.isNew
            && lhs.initialMessage == rhs.initialMessage && lhs.initialDraft == rhs.initialDraft
            && lhs.initialOpening == rhs.initialOpening && lhs.searchTarget == rhs.searchTarget
    }
    /// This screen's view model, stores and loaders, built on first use and kept for the view's lifetime.
    /// `State(initialValue:)` is not lazy: building them in `init` built (and threw away) a full set on every re-render
    /// of the parent. Only the empty box is made per `init`.
    @State private var objectsBox = LazyBox<ChatScreenObjects>()
    private let makeObjects: @MainActor () -> ChatScreenObjects
    private var objects: ChatScreenObjects { objectsBox.value(makeObjects) }
    private var viewModel: ChatDetailViewModel { objects.viewModel }
    /// One line of the composer's text at the reader's size: past one and a half of it the field has wrapped and
    /// takes the row's top (`ComposerRowLayout`).
    @ScaledMetric(relativeTo: .body) private var composerLineHeight: CGFloat = 22
    /// Return inserts a newline in the multi-line composer, so the keyboard needs somewhere else to
    /// go: the composer's hide-keyboard button and a tap on the transcript both clear this.
    /// The composer's field is a `UITextView` (`ComposerTextView`), which reports focus through this.
    @State private var isComposerFocused = false
    /// The Sources sheet, from an answer's Sources button or a tapped citation chip.
    @State private var sourcesSheet: SourcesSheetModel?
    /// The entity link tapped in an answer, whose Wikipedia summary a sheet shows.
    @State private var entity: EntityRequest?
    /// A folded answer opened from its "other version" link.
    @State private var otherVersion: OtherVersion?
    /// When a long press threw a recording away: the tap its release ends in must not start another.
    @State private var recordingDiscardedAt: Date?
    @State private var transcriptPosition = ScrollPosition(idType: String.self)
    @State private var transcriptFollow = TranscriptFollow()
    @State private var transcriptScrollActivity = TranscriptScrollActivity()
    @State private var olderHistoryIsVisible = false
    @State private var handledSearchID: UUID?
    @State private var searchMatchID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accentGlyph) private var accentGlyph
    @Environment(\.colorTone) private var colorTone
    @Environment(\.toneInk) private var toneInk
    @Environment(\.toneAccent) private var toneFillColor
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    /// The app session's `+` choices, from the app shell; nil (a preview) leaves the menu with pictures only.
    @Environment(ComposerTools.self) private var composerTools: ComposerTools?
    /// Kept alongside the view model, not just handed to its `init`: a rename from the sidebar
    /// while this chat is the one on screen changes this on a re-render, which `.onChange` below
    /// turns into a push into the already-running view model (its own `@State` only reads `init`'s
    /// value once, so a new `title:` argument alone would otherwise be silently ignored).
    private let title: String?
    /// A question handed over from Health, sent once the (new) chat's history is known.
    private let isNew: Bool
    private let initialMessage: String?
    private let onInitialMessageSent: (() -> Void)?
    /// A prompt handed over from a widget: put in the composer, never sent by itself.
    private let initialDraft: String?
    private let onInitialDraftUsed: (() -> Void)?
    /// What a widget's round button opens this new chat on: the camera, or recording.
    private let initialOpening: ComposerOpening?
    private let onInitialOpeningUsed: (() -> Void)?
    private let searchTarget: ChatSearchTarget?

    public init(
        chatId: String, title: String? = nil, isNew: Bool = false, apiClient: APIClient,
        streamManager: ChatStreamManager, serverConfig: ServerConfigStore,
        initialMessage: String? = nil,
        onInitialMessageSent: (() -> Void)? = nil,
        initialDraft: String? = nil, onInitialDraftUsed: (() -> Void)? = nil,
        initialOpening: ComposerOpening? = nil, onInitialOpeningUsed: (() -> Void)? = nil,
        searchTarget: ChatSearchTarget? = nil,
        offlineStore: OfflineChatStore? = nil
    ) {
        self.chatId = chatId
        self.title = title
        self.isNew = isNew
        self.initialDraft = initialDraft
        self.initialOpening = initialOpening
        self.onInitialOpeningUsed = onInitialOpeningUsed
        self.searchTarget = searchTarget
        self.onInitialDraftUsed = onInitialDraftUsed
        self.initialMessage = initialMessage
        self.onInitialMessageSent = onInitialMessageSent
        makeObjects = {
            ChatScreenObjects(
                chatId: chatId, title: title, isNew: isNew, apiClient: apiClient, streamManager: streamManager,
                serverConfig: serverConfig,
                offlineStore: offlineStore)
        }
    }

    private var transcript: some View {
        let rowSpacing: CGFloat = 24
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: rowSpacing) {
                if viewModel.hasOlder {
                    OlderHistoryRow(isLoading: viewModel.isLoadingOlder)
                        .onScrollVisibilityChange(threshold: 0.01) { visible in
                            olderHistoryIsVisible = visible
                            requestOlderHistory()
                        }
                        .onDisappear { olderHistoryIsVisible = false }
                }
                TranscriptRows(
                    segments: viewModel.segments, streamingTurnId: viewModel.streamingTurnId,
                    showsTypingIndicator: viewModel.showsPendingRow, liveError: viewModel.liveRunError,
                    actions: transcriptActions, interactiveAnswers: viewModel.interactiveAnswers,
                    searchMatchID: searchMatchID)
                // Give the lazy layout a real last row so bottom positioning includes the room under the reply.
                Color.clear
                    .frame(height: TranscriptRows.endRoom - rowSpacing)
                    .accessibilityHidden(true)
                    .id(TranscriptRows.endID)
            }
            .scrollTargetLayout()
            .padding(.horizontal)
            .readingColumn()
            .padding(.top, 8)
            .environment(\.generatedImageLoader, objects.imageLoader)
            .environment(\.computerUseFrames, viewModel.computerUseFrames)
            .environment(\.computerUseRemote, objects.computerUseRemote)
            .environment(\.deepResearchJobs, objects.researchJobs)
            .environment(\.runApprovals, viewModel.approvals)
            .environment(\.memoryFoot, viewModel.memoryFoot)
            .environment(\.placePhotoLoader, objects.placePhotos)
            .environment(\.workspaceFileLoader, objects.workspaceFiles)
            .environment(\.artifactSandbox, objects.artifactSandbox)
            .environment(\.artifactPreviewCache, objects.artifactPreviews)
            .environment(\.transcriptScrollActivity, transcriptScrollActivity)
            .environment(\.readAloud, viewModel.readAloud)
            .environment(
                \.markdownAskAbout, MarkdownAskAction { [viewModel] text in viewModel.askAbout(text) }
            )
            .environment(
                \.markdownEntityTap,
                MarkdownEntityAction { title in entity = EntityRequest(title: title) })
        }
        // Pull down to retry a history load that failed (the composer stays disabled until it succeeds).
        .scrollBounceBehavior(.always)
        .scrollDismissesKeyboard(.interactively)
        .scrollPosition($transcriptPosition)
        .defaultScrollAnchor(searchTarget == nil ? .bottom : .top, for: .initialOffset)
        .defaultScrollAnchor(.top, for: .alignment)
        .defaultScrollAnchor(
            transcriptFollow.anchorsToEnd && (searchTarget == nil || handledSearchID == searchTarget?.id)
                ? .bottom : nil,
            for: .sizeChanges)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            TranscriptEnd.isPastEnd(geometry)
        } action: { _, pastEnd in
            if pastEnd && transcriptFollow.anchorsToEnd {
                transcriptPosition.scrollTo(id: TranscriptRows.endID, anchor: .bottom)
            }
        }
        .onScrollGeometryChange(for: CGFloat.self, of: TranscriptEnd.followCorrectionHeight) { _, height in
            guard height > 0, viewModel.isTurnInFlight, transcriptFollow.anchorsToEnd,
                searchTarget == nil || handledSearchID == searchTarget?.id
            else { return }
            // Scroll to the actual edge rather than the estimated position of
            // the lazy last row. No animation is queued for streaming updates.
            transcriptPosition.scrollTo(edge: .bottom)
        }
        .onScrollPhaseChange { _, phase, context in
            transcriptScrollActivity.update(phase)
            guard viewModel.hasLoadedHistory || !viewModel.segments.isEmpty else { return }
            let distance = TranscriptEnd.distance(context.geometry)
            // During a gesture, the bottom anchor must yield before any rich row can change size.
            if transcriptFollow.update(phase: phase, distance: distance)
                || (phase == .idle && transcriptFollow.anchorsToEnd
                    && (TranscriptEnd.isPastEnd(context.geometry)
                        || (viewModel.isTurnInFlight && distance > TranscriptEnd.followTolerance))) {
                transcriptPosition.scrollTo(edge: .bottom)
            }
            requestOlderHistory()
        }
        // What scrolls under the composer fades out, as under the title bar. Set, not left to the default: the
        // default left the bottom edge bare, and a reply showed sharp below the bar and doubled in its glass.
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        // Tapping the transcript puts the keyboard away. Rows are not inert — an answer's
        // Markdown holds tappable links, a timeline expands, a card opens — so this is
        // attached *simultaneously*: it recognises alongside whatever the content does instead
        // of competing with it, and a link inside a bubble still opens (measured with the
        // keyboard both up and down). A tap gesture also does not consume the drag that
        // scrolling, the interactive keyboard dismissal above and pull-to-refresh all need.
        .simultaneousGesture(TapGesture().onEnded { isComposerFocused = false })
        .refreshable {
            await viewModel.loadHistory()
            await viewModel.loadMemoryUsage()
        }
        .transcriptEnd { scrollToBottom(animated: true) }
        .onChange(of: viewModel.hasLoadedHistory, initial: true) { _, loaded in
            if loaded && searchTarget == nil && transcriptFollow.followsEnd { scrollToBottom(animated: false) }
        }
        .task(id: viewModel.hasLoadedHistory ? searchTarget : nil) {
            guard viewModel.hasLoadedHistory, let searchTarget, handledSearchID != searchTarget.id else { return }
            await revealSearchResult(searchTarget)
        }
        .onChange(of: searchTarget) {
            if searchTarget == nil { searchMatchID = nil }
        }
        // An explicit send or retry brings its pending reply into view. Finishing or attaching to a
        // turn must respect a reader who has scrolled up.
        .onChange(of: viewModel.sendCount) { scrollToBottom(animated: false) }
        .overlay(alignment: .top) {
            if !viewModel.hasLoadedHistory && viewModel.errorMessage == nil {
                TranscriptSkeleton().allowsHitTesting(false)
            }
        }
        .overlay {
            if viewModel.showsEmptyState {
                // The literal first and last thing every new chat shows, so it earns a beat rather
                // than a hard cut (apple-design: preventing a jarring change). Pure opacity is
                // already Reduce-Motion-safe as written.
                emptyState.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: viewModel.showsEmptyState)
    }

    public var body: some View {
        transcript
            .safeAreaInset(edge: .top, spacing: 0) {
                if viewModel.isReadOnly {
                    OfflineBanner(lastSyncedAt: viewModel.lastSyncedAt) {
                        Task { await viewModel.refreshAfterReconnect() }
                    }
                        .padding(.top, 4)
                }
            }
            // The computer answers again: read what the chat missed, keeping the runs scrolled back to.
            .onChange(of: viewModel.isReadOnly) { _, readOnly in
                if !readOnly { Task { await viewModel.refreshAfterReconnect() } }
            }
            .safeAreaBar(edge: .bottom) {
                NoticeStack(notice: viewModel.notice, onDismiss: viewModel.dismissNotice) { composer }
            }
            .sheet(item: $sourcesSheet) { SourcesSheet(model: $0) }
            .sheet(item: $entity) { EntitySheet(title: $0.title, loader: objects.entities) }
            .sheet(item: $otherVersion) { version in
                OtherVersionSheet(version: version) { [viewModel] in
                    Task { await viewModel.choose(runId: version.id) }
                }
                .environment(\.generatedImageLoader, objects.imageLoader)
                .environment(\.computerUseFrames, viewModel.computerUseFrames)
                .environment(\.computerUseRemote, objects.computerUseRemote)
                .environment(\.deepResearchJobs, objects.researchJobs)
                .environment(\.runApprovals, viewModel.approvals)
                .environment(\.memoryFoot, viewModel.memoryFoot)
                .environment(\.placePhotoLoader, objects.placePhotos)
                .environment(\.workspaceFileLoader, objects.workspaceFiles)
                .environment(\.artifactSandbox, objects.artifactSandbox)
            }
            .onChange(of: viewModel.choiceCount) {
                AccessibilityNotification.Announcement(CompareText.chosen).post()
            }
            // The banner goes after a few seconds; VoiceOver would never reach it, so it is spoken when it arrives.
            .onChange(of: viewModel.notice) { _, notice in
                if let notice {
                    AccessibilityNotification.Announcement(NoticeBanner.announcement(for: notice)).post()
                }
            }
            .navigationTitle(viewModel.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            // Kept as the screen's name (VoiceOver, the app switcher) but not drawn: the transcript runs up under the
            // bar's buttons, as in Claude's app (owner, 2026-10-23). The chat's name is in the sidebar.
            .toolbar(removing: .title)
            .task {
                // First: a turn reads the session's choices when it starts, and one may start right below.
                viewModel.composerTools = composerTools
                await viewModel.onAppear(isNew: isNew)
                if let initialMessage {
                    // Handed over now, not when the reply ends: the question is this chat's from here on.
                    onInitialMessageSent?()
                    await viewModel.sendInitial(initialMessage)
                }
                if let initialDraft {
                    // Handed over now: the chat screen is made again on a later visit, and must not fill it again.
                    viewModel.applyDraft(initialDraft)
                    onInitialDraftUsed?()
                }
                if let initialOpening {
                    onInitialOpeningUsed?()
                    switch initialOpening {
                    case .camera: viewModel.requestCamera()
                    case .voice: await viewModel.startRecording()
                    }
                }
            }
            // Apart from `onAppear`, which waits out a turn it re-attaches to.
            .task(id: viewModel.hasLoadedHistory) { await viewModel.loadMemoryUsage() }
            .onChange(of: viewModel.composerFocusRequest) { isComposerFocused = true }
            // The computer's memory may have changed meanwhile; only a list already read is read again.
            .onChange(of: scenePhase) {
                if scenePhase == .active, viewModel.memoryFoot.entries != nil {
                    Task { await viewModel.memoryFoot.refreshEntries() }
                }
                // Nothing is read aloud from behind another app.
                if scenePhase == .background {
                    viewModel.readAloud.stop()
                    // The microphone stops in the background: what was recorded so far is thrown away, unsent.
                    viewModel.cancelRecording()
                }
            }
            // Nor from a chat that was left.
            .onDisappear {
                viewModel.readAloud.stop()
                viewModel.cancelRecording()
            }
            // A rename from the sidebar while this chat is the one open: `title` changing is that
            // signal, since renaming never changes `chatId` and so never recreates this view.
            .onChange(of: title) { _, newTitle in
                viewModel.applyExternalRename(newTitle)
            }
            .alert(
                "ios:chat.alert.errorTitle",
                isPresented: Binding(
                    get: { viewModel.showsErrorAlert },
                    set: { if !$0 { viewModel.errorMessage = nil } }
                )
            ) {
                Button("ios:app.alert.ok") {}
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
            // Haptics: one per user action, firing on the causal event, never on a re-render or a
            // streamed token (apple-design §13 — causality, harmony, utility). Each trigger below is a
            // plain value the view model changes exactly once per real occurrence.
            .actoviaFeedback(.impact(weight: .light), trigger: viewModel.sendCount)
            .actoviaFeedback(.success, trigger: viewModel.completedTurnCount)
            .actoviaFeedback(.impact(weight: .light), trigger: viewModel.stopCount)
            .actoviaFeedback(.selection, trigger: viewModel.choiceCount)
            // Once per failure, even when a second failure has the same text.
            .actoviaFeedback(.error, trigger: viewModel.failureCount)
            .actoviaFeedback(.start, trigger: viewModel.recordingStartCount)
            .actoviaFeedback(.success, trigger: viewModel.transcriptionCount)
            .alert(
                "ios:chat.composer.micDeniedMessage",
                isPresented: Binding(
                    get: { viewModel.explainsMicrophone },
                    set: { viewModel.explainsMicrophone = $0 }
                )
            ) {
                Button("ios:settings.pairing.openSystemSettings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                Button("common:action.cancel", role: .cancel) {}
            }
            // The colour tone is the chat's own: the transcript, the composer and the sheets opened from them.
            // What tints is the tone's ink, since a tint colours text; a surface in the tone asks for its fill
            // (`toneFill`). Neutral is black and white, as the desktop's default: nothing here is system blue, and
            // a link, which the tint alone would no longer set apart from the text around it, is underlined.
            .tint(toneInk)
            .environment(\.markdownUnderlinesLinks, colorTone == .neutral)
            // While recording the voice rises from the bottom of the screen, as voice-glow's phone demo, over the composer.
            .screenVoiceGlow(
                active: ComposerVoiceGlow.isShown(viewModel.recording), level: viewModel.voiceRecorder.level)
    }

    /// A new chat: Ody, still but for a blink (nothing at all under Reduce Motion), over the hour's greeting —
    /// the widgets' words — and the question. Ody keeps its own colours in every tone; it is not a button here.
    private var emptyState: some View {
        VStack(spacing: 14) {
            OdyView(expression: .happy, pokable: false)
                .frame(width: 67, height: 72)
                .padding(.bottom, 4)
            VStack(spacing: 6) {
                EmptyChatGreeting.title(at: .now)
                    .font(.title2.weight(.semibold))
                Text("ios:chat.detail.greeting")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    private var composer: some View {
        @Bindable var viewModel = viewModel
        return VStack(alignment: .leading, spacing: 8) {
            if let quote = viewModel.quote {
                ComposerQuote(text: quote, onRemove: viewModel.removeQuote)
                    .transition(.opacity)
            }
            if !viewModel.attachments.isEmpty || viewModel.isPreparingPictures {
                ComposerPictureStrip(
                    pictures: viewModel.attachments.pictures, preparing: viewModel.preparingPictures,
                    onRemove: viewModel.removePicture
                )
                    .transition(.opacity)
            }
            if let composerTools, composerTools.isActive {
                ComposerToolPills(tools: composerTools)
                    .transition(.opacity)
            }
            composerRow
        }
        .padding(.leading, 16)
        .padding(.trailing, ComposerRowLayout.inset)
        .padding(.vertical, ComposerRowLayout.inset)
        .composerSurface()
        .padding(.horizontal, 12)
        .readingColumn()
        .padding(.bottom, 4)
        .onDrop(of: [UTType.image], isTargeted: nil) { providers in
            guard !viewModel.isReadOnly else { return false }
            Task {
                var pictures: [Data?] = []
                for provider in providers.prefix(8) {
                    let data: Data? = await withCheckedContinuation { continuation in
                        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                            continuation.resume(returning: data)
                        }
                    }
                    pictures.append(data)
                }
                await viewModel.addPictures(pictures)
            }
            return true
        }
        .background {
            if turnState == .stop {
                Button("chat:composer.stop") { Task { await viewModel.stop() } }
                    .keyboardShortcut(.escape, modifiers: [])
                    .hidden().accessibilityHidden(true)
            }
        }
        // Extends `.snappy`, the curve this app already uses for every other toggle (search mode,
        // the drawer), rather than inventing a new one.
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: isComposerFocused)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: viewModel.quote)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: viewModel.attachments)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: viewModel.preparingPictures)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: composerTools?.turnOptions)
        // The field growing a line, and the row's change of shape when it wraps (`ComposerRowLayout`).
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: viewModel.composerText)
    }

    /// As ChatGPT's: one line and the field sits between `+` and the round button, a pill; more and the field takes
    /// the top on its own with the buttons in a row under it. One layout with the same children either way, so the
    /// field keeps the keyboard across the change.
    private var composerRow: some View {
        @Bindable var viewModel = viewModel
        return ComposerRowLayout(oneLineHeight: composerLineHeight) {
            ComposerToolsButton(
                tools: composerTools, attachments: viewModel.attachments,
                cameraRequest: viewModel.cameraRequest
            ) { items in
                Task { await viewModel.addPictures(items) }
            }
            .disabled(viewModel.isReadOnly)
            // Reaches into the composer's padding, so its circle sits as far from the edge as Send's on the other side.
            .padding(.leading, ComposerRowLayout.inset - 16)
            .composerRole(.leading)
            ComposerTextView(
                text: $viewModel.composerText, isFocused: $isComposerFocused,
                placeholder: composerPlaceholder,
                tint: toneInk, accessibilityIdentifier: "composerField", onReturnKey: sendFromKeyboard
            ) { pictures in
                Task { await viewModel.addPictures(pictures.map(Optional.some)) }
            }
                // While recording, and until its text is in, nothing is typed; the meter takes the field's place.
                .disabled(viewModel.recording != .idle)
                .opacity(isRecording ? 0 : 1)
                .accessibilityHidden(isRecording)
                .overlay(alignment: .leading) {
                    if case .recording(let since) = viewModel.recording {
                        RecordingMeter(since: since)
                            .transition(.opacity)
                    }
                }
                .composerRole(.field)
            if isComposerFocused {
                // Return inserts a newline in this multi-line field, so without a button the only
                // ways out of the keyboard are gestures, which is what the owner could not find.
                // It lives here rather than in a `.keyboard` toolbar placement: measured on iOS 27,
                // such an item is drawn as a floating circle in the same band as this bar and lands
                // on top of the send button.
                Button {
                    isComposerFocused = false
                } label: {
                    Label("ios:chat.composer.hideKeyboard", systemImage: "keyboard.chevron.compact.down")
                        .labelStyle(.iconOnly)
                        // The keyboard symbol is wider and taller than the send arrow, and a circle
                        // sized to fit it would be the bigger of the two buttons.
                        .imageScale(.small)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                // Appearing next to Send would otherwise shove it sideways in one frame; entering
                // and leaving the way it would if it grew from nothing turns that into a slide
                // (apple-design: preventing a jarring change, not a showy one).
                .transition(.scale(scale: 0.8).combined(with: .opacity))
                .composerRole(.trailing)
            }
            turnButton
                .composerRole(.trailing)
        }
    }

    /// One button whose icon and action both switch on the same state, not two buttons swapped by
    /// an `if`: only a stable identity lets the icon morph (`.contentTransition`) instead of being
    /// destroyed and recreated with a hard cut. Stop is the way out of a turn that will not finish
    /// (a half-open connection can otherwise keep the composer locked for up to an hour).
    /// With nothing typed and nothing picked it records (`TurnButtonState`): tapped, a red stop while recording, then
    /// a spinner while the computer transcribes, and send once the text is in. A long press on the red stop throws
    /// the recording away.
    private var turnButton: some View {
        let state = turnState
        return Button {
            // Read at the tap, not when the button was drawn: the long press that discarded a recording ends in a tap.
            switch turnState {
            case .stop:
                Task { await viewModel.stop() }
            case .send:
                // The question is on its way: the keyboard goes, so the reply has the screen.
                isComposerFocused = false
                Task { await viewModel.sendMessage() }
            case .mic:
                if let discarded = recordingDiscardedAt, Date.now.timeIntervalSince(discarded) < 5 {
                    recordingDiscardedAt = nil
                    return
                }
                isComposerFocused = false
                Task { await viewModel.startRecording() }
            case .recording:
                Task { await viewModel.stopRecordingAndTranscribe() }
            case .transcribing:
                break
            }
        } label: {
            // Stop is neutral whatever the tone, as ChatGPT's: a dark square on a soft tone fill read as a stray
            // blot, and a stop that differs from send says a reply is running. A recording's stop is red.
            TurnButtonLabel(
                state: state,
                glyph: TurnButtonLabel.glyph(state, accentGlyph: accentGlyph))
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.circle)
        // Set on the button itself (an outer `.tint` loses to an inner one): in light the tone's ink with a white
        // arrow (a white arrow on the soft fill is 1.6:1 in yellow, and a dark one read as a blot), in dark the fill
        // and its glyph.
        .tint(
            TurnButtonLabel.fill(state, scheme: colorScheme, toneFill: toneFillColor, toneInk: toneInk)
        )
        .disabled(
            state == .transcribing || (state == .send && !viewModel.canSend)
                // Offline there is nothing to send to and nothing to transcribe with; Stop and a running recording stay.
                || (viewModel.isReadOnly && (state == .send || state == .mic))
        )
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.6).onEnded { _ in
                guard case .recording = viewModel.recording else { return }
                recordingDiscardedAt = .now
                viewModel.cancelRecording()
            }
        )
        .accessibilityActions {
            if state == .recording {
                Button("common:action.cancel") { viewModel.cancelRecording() }
            }
        }
        .accessibilityIdentifier(state.identifier)
    }

    /// A hardware keyboard's Return: sends what the send button would, and keeps the field focused for the next
    /// question (the keyboard is not on screen to give the reply room back from). Anything else — a reply running,
    /// nothing typed, offline — does nothing, as the disabled button does.
    private func sendFromKeyboard() {
        guard turnState == .send, viewModel.canSend, !viewModel.isReadOnly else { return }
        Task { await viewModel.sendMessage() }
    }

    /// The offline hint takes the placeholder's place: typing still works, sending waits for the computer.
    private var composerPlaceholder: String {
        if viewModel.isReadOnly {
            return String(
                localized: "ios:offline.composerHint",
                defaultValue: "Offline — you can send once you're connected",
                comment: "The composer's placeholder while the computer is away.")
        }
        return String(
            localized: "ios:chat.composer.placeholder", defaultValue: "Ask Actovia",
            comment: "The composer's placeholder.")
    }

    private var turnState: TurnButtonState {
        TurnButtonState.for(
            text: viewModel.composerText,
            hasPictures: !viewModel.attachments.isEmpty || viewModel.isPreparingPictures,
            inFlight: viewModel.isTurnInFlight, recording: viewModel.recording)
    }

    private var isRecording: Bool {
        if case .recording = viewModel.recording { return true }
        return false
    }

    private var transcriptActions: TranscriptActions {
        TranscriptActions(
            regenerableTurnId: viewModel.isReadOnly ? nil : viewModel.regenerableTurnId,
            canRetryOrphan: !viewModel.isReadOnly && viewModel.canRetryOrphanError,
            regenerate: { [viewModel] in Task { await viewModel.regenerate() } },
            showSources: { [viewModel] turnId, marker in
                sourcesSheet = viewModel.sourcesSheet(forTurn: turnId, marker: marker)
            },
            canChoose: viewModel.canChoose,
            choose: { [viewModel] runId in Task { await viewModel.choose(runId: runId) } },
            showOtherVersion: { [viewModel] runId in otherVersion = viewModel.otherVersion(runId: runId)
            },
            canAnswer: viewModel.canAnswer,
            sendAnswer: { [viewModel] text in
                // Whether it is sent is known now (`canAnswer`); the turn it starts runs on.
                guard viewModel.canAnswer else { return false }
                Task { await viewModel.sendText(text) }
                return true
            })
    }

    private func requestOlderHistory() {
        guard olderHistoryIsVisible, transcriptFollow.isUserScrolling, viewModel.hasOlder,
            searchTarget == nil || searchTarget?.id == handledSearchID,
            !viewModel.isLoadingOlder
        else { return }
        // The scroll position tracks the visible row IDs as older rows are inserted above them.
        Task { await viewModel.loadOlder() }
    }

    private func revealSearchResult(_ target: ChatSearchTarget) async {
        searchMatchID = nil
        transcriptFollow.stopFollowing()
        let scrollCount = transcriptFollow.userScrollCount
        let match = await viewModel.loadSearchTarget(target)
        guard !Task.isCancelled, handledSearchID != target.id else { return }
        handledSearchID = target.id
        guard transcriptFollow.userScrollCount == scrollCount, !transcriptFollow.isUserScrolling else { return }
        if let match {
            searchMatchID = match
            transcriptPosition.scrollTo(id: match, anchor: .top)
        } else {
            scrollToBottom(animated: false)
        }
    }

    private func scrollToBottom(animated: Bool) {
        handledSearchID = searchTarget?.id
        searchMatchID = nil
        transcriptFollow.resumeFollowing()
        withAnimation(animated && !reduceMotion ? .default : nil) {
            if animated {
                transcriptPosition.scrollTo(edge: .bottom)
            } else {
                transcriptPosition.scrollTo(id: TranscriptRows.endID, anchor: .bottom)
            }
        }
    }
}

/// An entity link's article title, as the sheet that shows its summary is presented.
struct EntityRequest: Identifiable {
    let title: String
    var id: String { title }
}

/// What one chat screen owns: its view model, and the stores and loaders its cards read, all over the paired session.
@MainActor
final class ChatScreenObjects {
    let viewModel: ChatDetailViewModel
    /// Generated images come through this chat's paired session.
    let imageLoader: GeneratedImageLoader
    /// Answers and stops a computer_use session on the computer through the same paired session.
    let computerUseRemote: ComputerUseRemote
    /// Reads deep_research jobs through the same paired session, keeping what it has read.
    let researchJobs: DeepResearchStore
    /// Places photos through the computer's proxy, over the same paired session.
    let placePhotos: PlacePhotoLoader
    /// The computer's artifact sandbox page, through the same paired session.
    let artifactSandbox: ArtifactSandboxSource
    let artifactPreviews = ArtifactPreviewCache()
    /// This chat's workspace files (a file card's View), through the same paired session.
    let workspaceFiles: WorkspaceFileLoader
    /// Wikipedia's summaries for entity links, through the same paired session.
    let entities: EntityLoader

    init(
        chatId: String, title: String?, isNew: Bool, apiClient: APIClient, streamManager: ChatStreamManager,
        serverConfig: ServerConfigStore, offlineStore: OfflineChatStore?
    ) {
        viewModel = ChatDetailViewModel(
            chatId: chatId, title: title, isNew: isNew, apiClient: apiClient, streamManager: streamManager,
            serverConfig: serverConfig,
            offlineStore: offlineStore, status: apiClient.status ?? .shared)
        imageLoader = GeneratedImageLoader(apiClient: apiClient)
        computerUseRemote = ComputerUseRemote(apiClient: apiClient)
        researchJobs = DeepResearchStore(apiClient: apiClient)
        placePhotos = PlacePhotoLoader(apiClient: apiClient)
        artifactSandbox = ArtifactSandboxSource(apiClient: apiClient)
        workspaceFiles = WorkspaceFileLoader(apiClient: apiClient, chatId: chatId)
        entities = EntityLoader(apiClient: apiClient)
    }
}

/// A value made on first use and then kept: held in `@State`, it is made once for the view's lifetime, not once per
/// `init`. Not observable; what it holds is.
@MainActor
final class LazyBox<Value> {
    private var stored: Value?

    var isEmpty: Bool { stored == nil }

    func value(_ make: () -> Value) -> Value {
        if let stored { return stored }
        let made = make()
        stored = made
        return made
    }
}

/// The text the next message is about, over the field: ↪, two lines of it, and ✕ to let it go.
struct ComposerQuote: View {
    let text: String
    let onRemove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "arrow.turn.down.right")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .lineLimit(2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // The target reaches into the row's padding: the ✕ lines up with the send button under it.
            .padding(.vertical, -12)
            .padding(.trailing, -4)
            .accessibilityLabel(Text("ios:chat.ask.remove"))
        }
        .font(.subheadline)
        .padding(.trailing, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("ios:chat.ask.quoted"))
        .accessibilityValue(Text(verbatim: text))
    }
}

/// The empty chat's greeting by the hour, in the widgets' periods and words (`WidgetPresentation.period`): morning
/// from 5, afternoon from 12, evening from 18.
enum EmptyChatGreeting {
    enum Period: Equatable { case morning, afternoon, evening }

    static func period(at date: Date, calendar: Calendar = .current) -> Period {
        switch calendar.component(.hour, from: date) {
        case 5..<12: .morning
        case 12..<18: .afternoon
        default: .evening
        }
    }

    static func title(at date: Date) -> Text {
        switch period(at: date) {
        case .morning: Text("ios:widget.greeting.morning")
        case .afternoon: Text("ios:widget.greeting.afternoon")
        case .evening: Text("ios:widget.greeting.evening")
        }
    }
}
