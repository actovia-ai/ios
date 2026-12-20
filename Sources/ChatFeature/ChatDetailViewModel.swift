import Foundation
import Models
import NetworkingKit
import Observation
import os

@MainActor
@Observable
public final class ChatDetailViewModel {
    public let chatId: String
    public private(set) var messages: [ChatMessage] = [] {
        didSet {
            transcriptRevision &+= 1
            if !isApplyingPreparedTranscript { regroup() }
        }
    }
    /// The sources of the runs not loaded yet (the chat opens on its newest page): citations in loaded runs resolve.
    private var olderSources: [CitationSource] = [] {
        didSet { if olderSources != oldValue && !isApplyingPreparedTranscript { regroup() } }
    }
    /// Whether runs older than the first one shown exist, and where the next older page starts.
    public private(set) var hasOlder = false
    private(set) var olderCursor: String?
    public private(set) var isLoadingOlder = false
    /// Bumped when a page of older runs went in above the transcript: the view keeps the reader's place.
    public private(set) var olderPageCount = 0
    public private(set) var segments: [Segment] = []
    private(set) var interactiveAnswers: [String: InteractiveAnswered] = [:]
    @ObservationIgnored private var segmentCache = RunGrouper.Cache()
    @ObservationIgnored private var isApplyingPreparedTranscript = false
    @ObservationIgnored private var transcriptRevision = 0
    private static let historySignposter = OSSignposter(
        subsystem: "app.yancey.actovia.ios", category: "Chat History")

    private struct PreparedTranscript: Sendable {
        let cache: RunGrouper.Cache
        let segments: [Segment]
        let answers: [String: InteractiveAnswered]
    }
    @ObservationIgnored private var submitInterval: OSSignpostIntervalState?
    private static let submitSignposter = OSSignposter(subsystem: "app.yancey.actovia.ios", category: "Chat Submit")

    private func regroup() {
        guard submitInterval != nil else {
            updateTranscript()
            return
        }
        let grouping = Self.submitSignposter.beginInterval("Transcript regroup")
        updateTranscript()
        Self.submitSignposter.endInterval("Transcript regroup", grouping)
        Self.submitSignposter.emitEvent("Local transcript updated")
    }

    private func updateTranscript() {
        let next = RunGrouper.group(messages, base: olderSources, cache: &segmentCache)
        segments = next
        interactiveAnswers = InteractiveRendering.answers(in: next)
    }

    private nonisolated static func groupTranscript(
        messages: [ChatMessage], base: [CitationSource], previousCache: RunGrouper.Cache
    ) -> PreparedTranscript {
        var cache = previousCache
        let segments = RunGrouper.group(messages, base: base, cache: &cache)
        return PreparedTranscript(
            cache: cache, segments: segments, answers: InteractiveRendering.answers(in: segments))
    }

    /// Groups a history snapshot away from the main actor. Cache hits avoid rebuilding turns, but grouping still walks
    /// every loaded message; doing that during a sidebar transition or a top-page load can block scrolling.
    private func prepareTranscript(messages: [ChatMessage], base: [CitationSource]) async -> PreparedTranscript {
        let previousCache = segmentCache
        let interval = Self.historySignposter.beginInterval("Group history transcript")
        let prepared = await Task.detached(priority: .userInitiated) {
            Self.groupTranscript(messages: messages, base: base, previousCache: previousCache)
        }.value
        Self.historySignposter.endInterval("Group history transcript", interval)
        return prepared
    }

    /// Installs a fully prepared page without triggering a second synchronous regroup from the property observers.
    private func installTranscript(
        messages: [ChatMessage], base: [CitationSource], prepared: PreparedTranscript
    ) {
        isApplyingPreparedTranscript = true
        olderSources = base
        self.messages = messages
        segmentCache = prepared.cache
        segments = prepared.segments
        interactiveAnswers = prepared.answers
        isApplyingPreparedTranscript = false
    }
    public private(set) var status: ChatStatus = .idle
    public var composerText: String = ""
    /// The pictures the next message carries, in pick order: sent with the text, and cleared with it.
    public var attachments = ComposerAttachments()
    /// Picked pictures still being loaded or prepared: shown as placeholders, and Send waits for them.
    public private(set) var preparingPictures = 0
    public var isPreparingPictures: Bool { preparingPictures > 0 }
    /// The app session's reasoning effort and Deep Research (`ComposerTools`), read when a turn starts — a Regenerate
    /// too, with the choices as they are then, as on the desktop. Handed over by the chat screen; nil asks for neither.
    @ObservationIgnored public var composerTools: ComposerTools?
    /// "Ask about this": text the user selected in a message of this chat, shown over the composer and sent with the
    /// next message as a quote (`QuotedText`). One at a time; it belongs to this chat and goes with it.
    public private(set) var quote: String?
    /// Bumped to ask the composer to take focus ("This is wrong" under a used memory).
    public private(set) var composerFocusRequest = 0
    /// Bumped to open the camera from outside the `+` menu (a widget's round button); the menu's button answers it.
    public private(set) var cameraRequest = 0
    public private(set) var chatTitle: String?
    public var errorMessage: String?
    /// The stream failure of the run this client watched fail; a reload hands the error back to the rows.
    public private(set) var liveRunError: LiveRunError?
    /// Bumped on every failure, so a second failure with the same text still triggers the error haptic.
    public private(set) var failureCount = 0
    /// The heads-up a tool asked the server to relay, shown over the composer for a few seconds. The text is the
    /// server's own: shown as it is, never translated.
    public private(set) var notice: StreamNotice?
    /// True once the transcript is known: a new empty chat, loaded history or an attached in-flight turn.
    /// Nothing is sent before that: a finished run is merged into the transcript the phone
    /// holds (protocol 2), so the transcript has to be there first — as the desktop does not
    /// render a chat before its history.
    public private(set) var hasLoadedHistory = false
    /// Whether this chat already had messages when it was first opened. A chat that was empty then
    /// is a new chat and keeps "New chat" in the title bar until the server sends a generated
    /// title; without this the title changed twice in one turn — to "Chat" the instant the first
    /// message was sent, and to the generated title a few seconds later.
    ///
    /// Only the first `loadHistory` sets this. A view model that re-attached to a turn already in
    /// flight never loaded a history, so it leaves this `false` and would call an old chat new —
    /// which only shows when that chat has no title at all, and a chat opened from the sidebar
    /// carries its title into `init`, so the re-attach path does not normally reach this fallback.
    private var openedWithMessages = false

    /// Bumped exactly once each time the user's own tap starts a turn — a plain counter so a
    /// `sensoryFeedback` trigger changes on every send, including a second send in the same chat.
    /// Never bumped by `loadHistory` or by `onAppear`'s re-attach to a turn already running (that
    /// sets `status` directly, not through here), and never by a tap `canSend` rejects.
    public private(set) var sendCount = 0
    /// Bumped exactly once when `stop()` actually cancelled a live turn — that is, when
    /// `ChatStreamManager.cancel(_:)` itself reports it found and stopped something. Not bumped
    /// merely because this view model *thought* a turn was in flight: `isTurnInFlight` mirrors the
    /// manager's state only up to the last update this view model has drained, and a turn can
    /// finish or fail on the manager side (removing its entry) before that drain catches up, since
    /// the manager's own update is only buffered until the `for await` loop in `consume` gets to
    /// it. Trusting the local flag alone here would occasionally mislabel a turn that had already
    /// finished normally as "stopped" — see `ChatStreamManagerTests` for `cancel`'s own coverage of
    /// this. Waiting for the manager's answer, rather than deciding synchronously on the tap, is
    /// the price of that correctness.
    public private(set) var stopCount = 0
    /// Bumped exactly once when a turn's stream ends with the server's own `.finished` and the user
    /// did not press Stop for it — a normal completion. Not bumped for a stopped turn, a failed
    /// turn, or a re-attach whose `consume` never receives a `.finished` at all.
    public private(set) var completedTurnCount = 0
    /// True while the turn in flight was ended by `stop()`, so `consume`'s `.finished` (the manager
    /// sends one for a stop too, see `ChatStreamManager.cancel`) is not counted as a normal
    /// completion. Reset at the start of every new send.
    private var turnWasStopped = false
    /// True once the history came from a desktop with regenerate groups (its rows carry the attempt columns): only then
    /// does the phone apply the group's transitions itself instead of waiting for them.
    public private(set) var supportsAttempts = false
    /// Bumped each time an answer of a comparison is kept, for the haptic and the VoiceOver announcement.
    public private(set) var choiceCount = 0
    /// Voice input (`VoiceInput.swift`): recording, then the computer's transcription, then back to idle.
    public private(set) var recording: VoiceRecordingState = .idle
    /// The microphone is off for this app: the screen explains, and offers Settings.
    public var explainsMicrophone = false
    /// Bumped once per recording started and per transcription that added text, for the haptics.
    public private(set) var recordingStartCount = 0
    public private(set) var transcriptionCount = 0
    @ObservationIgnored let voiceRecorder = VoiceRecorder()
    /// Stops a recording that reached `VoiceRecorder.maximumDuration`, and has it transcribed.
    @ObservationIgnored private var recordingCapTask: Task<Void, Never>?

    private let apiClient: APIClient
    /// The frames of computer_use sessions streamed here, kept for the finished card's filmstrip.
    @ObservationIgnored var computerUseFrames: ComputerUseFrameStore = .shared
    /// The tool calls paused for an answer on this chat's stream; the run's foot reads its own run from it.
    @ObservationIgnored let approvals: RunApprovalStore
    /// Which memories each run read, the memory list the strips compare with, and Undo; the run's foot reads its own run.
    @ObservationIgnored let memoryFoot: MemoryFootStore
    /// Read aloud for this chat's answers.
    @ObservationIgnored let readAloud: ReadAloudModel
    private let streamManager: ChatStreamManager
    private let serverConfig: ServerConfigStore
    private let offlineStore: OfflineChatStore?
    /// Whether the computer answers (named so it does not read as the turn's `status`).
    private let connection: ConnectionStatus
    private let noticeLifetime: Duration
    private let noticeSleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var noticeClearTask: Task<Void, Never>?
    @ObservationIgnored private var sentInitial = false
    @ObservationIgnored private var offlineWrites: Task<Void, Never>?
    @ObservationIgnored private var cacheRefresh: Task<Void, Never>?

    /// `noticeLifetime` is how long a notice stays up; `noticeSleep` waits it out — a test hands in one it controls.
    public convenience init(
        chatId: String, title: String? = nil, isNew: Bool = false, apiClient: APIClient, streamManager: ChatStreamManager,
        serverConfig: ServerConfigStore, noticeLifetime: Duration = .seconds(6),
        noticeSleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        offlineStore: OfflineChatStore? = nil, status: ConnectionStatus = .shared
    ) {
        self.init(
            chatId: chatId, title: title, isNew: isNew, apiClient: apiClient, streamManager: streamManager,
            serverConfig: serverConfig, noticeLifetime: noticeLifetime, noticeSleep: noticeSleep, readAloud: nil,
            offlineStore: offlineStore, status: status)
    }

    /// `readAloud`: a test's stand-in for the computer's speech and the phone's audio.
    init(
        chatId: String, title: String?, isNew: Bool = false, apiClient: APIClient, streamManager: ChatStreamManager,
        serverConfig: ServerConfigStore, noticeLifetime: Duration,
        noticeSleep: @escaping @Sendable (Duration) async throws -> Void, readAloud: ReadAloudModel?,
        offlineStore: OfflineChatStore? = nil, status: ConnectionStatus = .shared
    ) {
        self.offlineStore = offlineStore
        self.connection = status
        self.chatId = chatId
        self.chatTitle = Self.oneLine(title)
        self.hasLoadedHistory = isNew
        self.apiClient = apiClient
        self.streamManager = streamManager
        self.serverConfig = serverConfig
        self.noticeLifetime = noticeLifetime
        self.noticeSleep = noticeSleep
        self.approvals = RunApprovalStore(apiClient: apiClient)
        self.memoryFoot = MemoryFootStore(apiClient: apiClient)
        self.readAloud = readAloud ?? ReadAloudModel(apiClient: apiClient)
        memoryFoot.onWrong = { [weak self] text in self?.prefillComposer(text) }
        // Shown as every other action's failure is: the alert, with the computer's own words.
        self.readAloud.onFailure = { [weak self] message in
            self?.errorMessage = message
            self?.failureCount += 1
        }
    }

    /// Sets the text the next message is about, replacing any before it, and asks for the composer's focus.
    public func askAbout(_ selection: String) {
        let text = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        quote = text
        composerFocusRequest += 1
    }

    public func removeQuote() { quote = nil }

    /// Opens the camera as the `+` menu's entry would, with its permission flow.
    public func requestCamera() { cameraRequest += 1 }

    /// Puts `text` in the composer, replacing what was there (as the desktop does), and asks for focus.
    func prefillComposer(_ text: String) {
        composerText = text
        composerFocusRequest += 1
    }

    /// Which memories each run of this chat read, for the runs loaded from history (a live run's arrive on its stream).
    public func loadMemoryUsage() async {
        guard hasLoadedHistory, !messages.isEmpty else { return }
        await memoryFoot.loadUsage(chatId: chatId)
    }

    public var isTurnInFlight: Bool { status == .submitted || status == .streaming }

    /// The three dots: nothing of the reply is on screen yet, or its answer has started and it waits on a tool.
    public var showsPendingRow: Bool {
        TranscriptRules.showsTypingIndicator(
            segments: segments, lastMessage: messages.last, isTurnInFlight: isTurnInFlight)
    }

    /// The turn whose markdown and timeline are live: the last one, while a turn is in flight.
    public var streamingTurnId: String? {
        TranscriptRules.streamingTurnId(segments: segments, isTurnInFlight: isTurnInFlight)
    }

    /// A stream failure is shown at the foot of its run, so the alert is kept for everything else.
    public var showsErrorAlert: Bool { errorMessage != nil && liveRunError == nil }

    /// True while the stored copy of this chat is what is shown, because the computer did not answer.
    public private(set) var showsCached = false
    /// When the rows on screen were last read from the computer (or, with `showsCached`, when the stored copy was).
    public private(set) var lastSyncedAt: Date?
    /// Nothing is sent to a computer that does not answer.
    public var isReadOnly: Bool { connection.isOffline }

    public var canSend: Bool {
        // A message may be pictures alone, as on the desktop; one picked but not ready yet would be left out of it.
        hasLoadedHistory && !isReadOnly && !isTurnInFlight && !isPreparingPictures
            && (!composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty)
    }

    /// The answer that carries Regenerate: the last one, once nothing is in flight.
    public var regenerableTurnId: String? {
        TurnActions.regenerableTurnId(
            segments: segments, hasLoadedHistory: hasLoadedHistory, isTurnInFlight: isTurnInFlight)
    }

    /// A run that failed before any step has no turn to carry Regenerate; its error line offers it instead.
    public var canRetryOrphanError: Bool {
        TurnActions.canRetryOrphan(
            segments: segments, liveError: liveRunError, hasLoadedHistory: hasLoadedHistory,
            isTurnInFlight: isTurnInFlight)
    }

    public var canRegenerate: Bool { !isReadOnly && (regenerableTurnId != nil || canRetryOrphanError) }

    /// True for a loaded, empty chat with nothing in flight: the view shows its greeting. Never true
    /// before the history is known, so opening a chat does not flash the greeting.
    public var showsEmptyState: Bool { hasLoadedHistory && messages.isEmpty && !isTurnInFlight }

    /// What the title bar shows: the chat's own title, cut to a length a title bar can carry, else
    /// "New chat" for a chat that was empty when it was opened and "Chat" for one that was opened
    /// with messages and has no title yet.
    public var displayTitle: String {
        guard let chatTitle else {
            return openedWithMessages
                ? String(
                    localized: "chat:toast.chatFallbackTitle", defaultValue: "Chat",
                    comment: "Title of an open conversation that has no name yet.")
                : String(
                    localized: "ios:chat.detail.newChatTitle", defaultValue: "New chat",
                    comment: "Title bar of a conversation that was empty when it was opened.")
        }
        return Self.shortened(chatTitle)
    }

    /// Applies a title set from outside this chat's own turn/streaming lifecycle — the sidebar's
    /// long-press rename, while this chat happens to be the one on screen. Same normalisation as a
    /// generated title (one line, never blank); a blank rename is rejected before it gets here, but
    /// `nil` (no rename in flight) does nothing rather than clearing a real title.
    public func applyExternalRename(_ title: String?) {
        guard let normalised = Self.oneLine(title) else { return }
        chatTitle = normalised
    }

    /// `isNew`: a chat made on the phone a moment ago, which has no history yet — the composer is ready at once
    /// instead of after a round trip to the computer (up to 15 s per address when it does not answer).
    public func onAppear(isNew: Bool = false) async {
        if await streamManager.isStreaming(chatId), let updates = await streamManager.attach(chatId) {
            hasLoadedHistory = true
            status = .streaming
            await consume(updates)
        } else if isNew, messages.isEmpty || isTurnInFlight {
            openedWithMessages = false
            hasLoadedHistory = true
        } else {
            await loadHistory()
        }
    }

    /// The newest page of the chat (desktop spec 2026-10-01 §C3): a long chat was megabytes in one read, seconds over
    /// a slow link. Older runs load as the reader scrolls up (`loadOlder`). A pull-to-refresh starts over from the
    /// newest page. The memory foot keeps every run's usage: it is read for the whole chat, loaded or not.
    public func loadHistory() async {
        guard !isTurnInFlight else { return }  // a reload would replace the reply that is being streamed
        // With nothing on screen the stored copy goes up at once; the fetch can take many seconds to fail when the
        // computer is away, and the fetched page replaces the copy when it arrives.
        let preloaded = await showStoredPageFirst()
        do {
            let page: ChatHistoryPage = try await apiClient.get("/api/v1/chat/\(chatId)/page")
            let rows = page.messages
            // The rows are made off the main thread; only putting them on screen happens on it.
            let built = await Task.detached(priority: .userInitiated) { ChatHistoryRows.uiMessages(from: rows) }.value
            guard !Task.isCancelled else { return }
            let savedAt = Date()
            cache(page, at: savedAt)
            lastSyncedAt = savedAt
            showsCached = false
            await show(page: page, built: built)
            clearRunError()
            // Only the first load says what this chat was; a later pull-to-refresh sees the turns
            // that have happened since and must not turn a new chat into an old one.
            if !hasLoadedHistory { openedWithMessages = !messages.isEmpty }
            hasLoadedHistory = true
        } catch {
            // SwiftUI cancels a view's `.task` when the view goes away; that is not a failure.
            guard !isCancellation(error) else { return }
            // The computer did not answer: the copy already on screen stays.
            if preloaded {
                if isUnreachable(error) { return }
                // The computer answered with an error: the stored copy is not its word, and the page is as if empty.
                messages = []
                olderSources = []
                hasOlder = false
                olderCursor = nil
                showsCached = false
                lastSyncedAt = nil
                hasLoadedHistory = false
            }
            // The computer did not answer: the stored copy of the newest page is shown, if there is one.
            if isUnreachable(error), !hasLoadedHistory, let cached = offlineStore?.loadPage(chatId: chatId) {
                let rows = cached.page.messages
                let built = await Task.detached(priority: .userInitiated) { ChatHistoryRows.uiMessages(from: rows) }.value
                guard !Task.isCancelled else { return }
                await show(page: cached.page, built: built)
                lastSyncedAt = cached.savedAt
                showsCached = true
                openedWithMessages = !messages.isEmpty
                hasLoadedHistory = true
                return
            }
            errorMessage = error.localizedDescription
            failureCount += 1
        }
    }

    /// Shows this computer's stored copy of the newest page, if the chat is still empty on screen. True when it did.
    private func showStoredPageFirst() async -> Bool {
        guard !hasLoadedHistory, messages.isEmpty, let store = offlineStore,
            apiClient.activeFingerprint == store.fingerprint
        else { return false }
        // Disk I/O and JSON decoding used to run synchronously on the main actor every time a cached chat opened.
        // Read and convert the page together off the main actor; the network page still wins if it arrived meanwhile.
        let chatId = chatId
        let cached: (CachedChatPage, [ChatMessage])? = await Task.detached(priority: .userInitiated) {
            guard let cached = store.loadPage(chatId: chatId) else { return nil }
            let built = ChatHistoryRows.uiMessages(from: cached.page.messages)
            return (cached, built)
        }.value
        guard let (cachedPage, built) = cached else { return false }
        guard !Task.isCancelled, !hasLoadedHistory, messages.isEmpty, !isTurnInFlight else { return false }
        await show(page: cachedPage.page, built: built)
        lastSyncedAt = cachedPage.savedAt
        showsCached = true
        openedWithMessages = !messages.isEmpty
        hasLoadedHistory = true
        return true
    }

    /// Stores a page for offline reading, off the main actor and in order. Dropped when the active computer is no
    /// longer the one this view's store belongs to: a cache write never lands in another computer's folder.
    private func cache(_ page: ChatHistoryPage, at date: Date) {
        guard let store = offlineStore, apiClient.activeFingerprint == store.fingerprint else { return }
        let chatId = chatId
        let previous = offlineWrites
        offlineWrites = Task.detached(priority: .utility) {
            await previous?.value
            store.savePage(page, chatId: chatId, at: date)
        }
    }

    /// After a turn: the stored page learns the exchange just had, so it reads the same offline later. The screen
    /// is left alone.
    private func refreshCachedPage() {
        guard offlineStore != nil else { return }
        let previous = cacheRefresh
        cacheRefresh = Task { [weak self] in
            await previous?.value
            guard let self,
                let page: ChatHistoryPage = try? await apiClient.get("/api/v1/chat/\(chatId)/page")
            else { return }
            cache(page, at: Date())
        }
    }

    /// Waits for the pending cache writes (tests).
    func flushOfflineWrites() async {
        await cacheRefresh?.value
        await offlineWrites?.value
    }

    private func show(page: ChatHistoryPage, built: [ChatMessage]) async {
        let rows = page.messages
        let base = page.olderSources(loadedRuns: Set(rows.map { $0.runId ?? $0.id }))
        let prepared = await prepareTranscript(messages: built, base: base)
        guard !Task.isCancelled else { return }
        hasOlder = page.hasOlder
        olderCursor = page.olderCursor
        installTranscript(messages: built, base: base, prepared: prepared)
        if rows.contains(where: \.carriesAttemptColumns) { supportsAttempts = true }
        fillTruncated(rows)
    }

    /// The same classification `APIClient` uses to mark the computer offline: no response at all.
    private func isUnreachable(_ error: Error) -> Bool {
        if let url = error as? URLError { return url.code != .cancelled }
        if let http = error as? HTTPError { return http.statusCode == 0 }
        return false
    }

    /// The computer answers again: reads the newest page once more and stores it, without emptying the screen. A turn
    /// in flight is left alone. When the reader has scrolled back, the older runs they loaded stay and only the newest
    /// page's span is replaced.
    public func refreshAfterReconnect() async {
        guard !isTurnInFlight, !(await streamManager.isStreaming(chatId)) else { return }
        guard let page: ChatHistoryPage = try? await apiClient.get("/api/v1/chat/\(chatId)/page") else { return }
        guard !isTurnInFlight else { return }
        let rows = page.messages
        let built = await Task.detached(priority: .userInitiated) { ChatHistoryRows.uiMessages(from: rows) }.value
        guard !Task.isCancelled, !isTurnInFlight else { return }
        let savedAt = Date()
        cache(page, at: savedAt)
        lastSyncedAt = savedAt
        showsCached = false
        if olderPageCount > 0 && hasLoadedHistory {
            // The reader has scrolled back: only the newest page's span is replaced. Loaded rows that are not in the
            // new page stay in front of it, and the older state (`hasOlder`, cursor, sources) is theirs, not the page's.
            let fresh = Set(built.map(\.id))
            let kept = messages.filter { !fresh.contains($0.id) }
            let combined = kept + built
            let prepared = await prepareTranscript(messages: combined, base: olderSources)
            guard !Task.isCancelled, !isTurnInFlight else { return }
            installTranscript(messages: combined, base: olderSources, prepared: prepared)
            if rows.contains(where: \.carriesAttemptColumns) { supportsAttempts = true }
            fillTruncated(rows)
        } else {
            await show(page: page, built: built)
        }
        clearRunError()
        if !hasLoadedHistory { openedWithMessages = !messages.isEmpty }
        hasLoadedHistory = true
    }

    /// A search result can lie behind the newest page. Ask for the whole range back through its run
    /// in one request and preserve the already loaded turns. Older servers or result shapes can page by cursor.
    func loadSearchTarget(_ target: ChatSearchTarget) async -> String? {
        if let match = target.segmentID(in: segments) { return match }
        if let runId = target.runId { await loadOlder(through: runId) }
        while !Task.isCancelled {
            if let match = target.segmentID(in: segments) { return match }
            guard let cursor = olderCursor, hasOlder, !isLoadingOlder else { break }
            await loadOlder(through: nil, reportsErrors: false)
            if olderCursor == cursor { break }
        }
        return nil
    }

    /// The page before the first run shown, put in above it. Does nothing while one loads or when there is none; a
    /// failure is shown like any other, and the next scroll to the top tries again.
    public func loadOlder() async {
        await loadOlder(through: nil)
    }

    private func loadOlder(through runId: String?, reportsErrors: Bool = true) async {
        guard !Task.isCancelled, hasOlder, let cursor = olderCursor, !isLoadingOlder else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            var query = [URLQueryItem(name: "before", value: cursor)]
            if let runId { query.append(URLQueryItem(name: "through", value: runId)) }
            let page: ChatHistoryPage = try await apiClient.get("/api/v1/chat/\(chatId)/page", query: query)
            guard olderCursor == cursor else { return }  // a reload started over meanwhile
            let converted = await Task.detached(priority: .userInitiated) {
                ChatHistoryRows.uiMessages(from: page.messages)
            }.value
            guard !Task.isCancelled, olderCursor == cursor else { return }

            func mergePage() -> (messages: [ChatMessage], base: [CitationSource]) {
                let shown = Set(messages.map(\.id))
                let combined = converted.filter { !shown.contains($0.id) } + messages
                let base = page.olderSources(loadedRuns: Set(combined.map { $0.runId ?? $0.id }))
                return (combined, base)
            }
            let revision = transcriptRevision
            var merged = mergePage()
            var prepared = await prepareTranscript(messages: merged.messages, base: merged.base)
            guard !Task.isCancelled, olderCursor == cursor else { return }
            if transcriptRevision != revision {
                // A stream frame or an untruncated row arrived while the older page was grouped.
                // Reuse that work and merge the current rows before committing without another suspension.
                merged = mergePage()
                prepared = Self.groupTranscript(
                    messages: merged.messages, base: merged.base, previousCache: prepared.cache)
            }
            hasOlder = page.hasOlder
            olderCursor = page.olderCursor
            installTranscript(messages: merged.messages, base: merged.base, prepared: prepared)
            if page.messages.contains(where: \.carriesAttemptColumns) { supportsAttempts = true }
            olderPageCount += 1
            fillTruncated(page.messages)
        } catch {
            guard runId == nil, reportsErrors, !isCancellation(error) else { return }
            errorMessage = error.localizedDescription
            failureCount += 1
        }
    }

    /// A row too large for a page comes cut (`truncated`); the whole one, read on its own, replaces it.
    private func fillTruncated(_ rows: [ChatMessage]) {
        for row in rows where row.raw["truncated"] == .bool(true) {
            let id = row.id
            Task { [weak self, apiClient, chatId] in
                guard let whole: ChatMessage = try? await apiClient.get("/api/v1/chat/\(chatId)/messages/\(id)"),
                    let self
                else { return }
                let message = ChatHistoryRows.uiMessages(from: [whole])[0]
                if let index = self.messages.firstIndex(where: { $0.id == id }) { self.messages[index] = message }
            }
        }
    }

    public func sendMessage() async {
        guard canSend else { return }
        let interval = Self.submitSignposter.beginInterval("Submit to first server update")
        submitInterval = interval
        let typed = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = quote.map { QuotedText.compose(quote: $0, text: typed) } ?? typed
        let pictures = attachments.pictures
        composerText = ""
        quote = nil
        attachments.removeAll()

        if supportsAttempts { messages = RunAttempts.autoChoose(messages) }
        await startTurn(
            with: .userMessage(
                id: Self.newMessageId(), content: ComposerContent.content(text: text, pictures: pictures),
                timestampMs: Self.nowMs))
    }

    /// Pictures already loaded (nil: one that could not be).
    public func addPictures(_ items: [Data?]) async {
        await addPictures(items.map { item in { item } })
    }

    /// Pictures from Photos or the camera, loaded and prepared one at a time — ten ProRAW originals held at once
    /// would be hundreds of MB — and added in pick order as each is ready, as far as `ComposerAttachments.limit`
    /// allows (the rest are not even loaded). One that cannot be read is left out with a notice; the others stay.
    public func addPictures(_ loaders: [ComposerPicture.Loader]) async {
        preparingPictures += loaders.count
        var unreadable = 0
        for load in loaders {
            defer { preparingPictures -= 1 }
            guard !attachments.isFull else { continue }
            guard let data = await load(), let picture = try? await ComposerPicture.prepared(data) else {
                unreadable += 1
                continue
            }
            attachments.append([picture])
        }
        if unreadable > 0 { show(StreamNotice(level: .warning, message: ComposerText.unreadable(unreadable))) }
    }

    public func removePicture(_ id: ComposerPicture.ID) { attachments.remove(id) }

    /// Starts recording, asking for the microphone the first time; denied, the screen explains instead. Does nothing
    /// while a turn is in flight or a recording is already under way.
    public func startRecording() async {
        guard recording == .idle, !isTurnInFlight else { return }
        guard await VoiceRecorder.requestPermission() else {
            explainsMicrophone = true
            return
        }
        guard recording == .idle, !isTurnInFlight else { return }  // the permission prompt took a while
        do {
            try voiceRecorder.start()
        } catch {
            show(StreamNotice(level: .warning, message: error.localizedDescription))
            return
        }
        recording = .recording(since: .now)
        recordingStartCount += 1
        recordingCapTask = Task { [weak self] in
            try? await Task.sleep(for: VoiceRecorder.maximumDuration)
            guard !Task.isCancelled else { return }
            await self?.stopRecordingAndTranscribe()
        }
    }

    /// Ends the recording and has the computer transcribe it; the text is added to the composer's. A failure is a
    /// notice over the composer, in the computer's own words when it gave some.
    public func stopRecordingAndTranscribe() async {
        guard case .recording = recording else { return }
        recordingCapTask?.cancel()
        recordingCapTask = nil
        guard let audio = voiceRecorder.stop() else {
            recording = .idle
            return
        }
        recording = .transcribing
        defer { recording = .idle }
        do {
            appendTranscription(try await Transcriber.transcribe(audio: audio, serverConfig: serverConfig))
        } catch {
            show(StreamNotice(level: .warning, message: Transcriber.message(for: error)))
        }
    }

    /// Throws the recording away, unsent: a long press on its Stop, or leaving the chat.
    public func cancelRecording() {
        guard case .recording = recording else { return }
        recordingCapTask?.cancel()
        recordingCapTask = nil
        voiceRecorder.cancel()
        recording = .idle
    }

    /// Adds a transcription after what is typed, one space between; an empty one changes nothing. The keyboard is
    /// left as it was.
    func appendTranscription(_ text: String) {
        let addition = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !addition.isEmpty else { return }
        if composerText.isEmpty {
            composerText = addition
        } else if composerText.last?.isWhitespace == true {
            composerText += addition
        } else {
            composerText += " " + addition
        }
        transcriptionCount += 1
    }

    @ObservationIgnored private var appliedDraft = false

    /// Text handed over from a widget: put in the composer, once per chat screen, never sent by itself.
    public func applyDraft(_ text: String) {
        guard !appliedDraft else { return }
        appliedDraft = true
        prefillComposer(text)
    }

    /// A question handed over from another workspace (Health's ask box): sent as if typed, once per chat screen. When
    /// it cannot be sent yet (the history failed to load), it waits in the composer rather than being lost.
    public func sendInitial(_ text: String) async {
        guard !sentInitial else { return }
        sentInitial = true
        composerText = text
        await sendMessage()
    }

    /// Whether a block in the transcript may be answered now: as the composer, once the history is known and
    /// while nothing is in flight and the computer is reachable.
    public var canAnswer: Bool { hasLoadedHistory && !isReadOnly && !isTurnInFlight }

    /// A questionnaire's or a confirmation's answer (`InteractiveAnswer`), sent as a typed message is but past the
    /// composer: what is being typed there, its quote and its pictures stay for the next message. Returns whether it
    /// started the turn: false while one is in flight or before the history is known.
    @discardableResult
    public func sendText(_ text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canAnswer, !text.isEmpty else { return false }
        if supportsAttempts { messages = RunAttempts.autoChoose(messages) }
        await startTurn(with: .userMessage(id: Self.newMessageId(), text: text, timestampMs: Self.nowMs))
        return true
    }

    /// Asks the last question again, as the desktop's `regenerate` does: a new user message with a new id (and so a new
    /// run) carrying the same content is appended, and the transcript so far — the previous answer included — is what is
    /// sent. Nothing is removed: the previous answer stays on screen and in the database, and the new one follows it.
    /// Does nothing while a turn is in flight, before the history is known, or when there is no question to repeat.
    ///
    /// The new run names its group (`alternateOf`: the last run's own group, or that run), so the desktop shows the two
    /// answers side by side; the phone compares them too once it knows the desktop keeps groups.
    public func regenerate() async {
        guard canRegenerate, let question = TurnActions.resendableUserMessage(in: segments) else { return }
        var copy = ChatMessage.userMessage(id: Self.newMessageId(), content: question.content, timestampMs: Self.nowMs)
        let group = RunAttempts.regenerateGroup(in: messages)
        if let group { copy.raw["alternateOf"] = .string(group) }
        await startTurn(with: copy) { messages in
            guard self.supportsAttempts, let group else { return messages }
            return RunAttempts.regenerate(messages, newRunId: copy.id, group: group)
        }
    }

    /// Whether a compared answer may be kept now.
    public var canChoose: Bool { hasLoadedHistory && !isTurnInFlight && !isReadOnly }

    /// Keeps one answer of a comparison (or swaps in the folded one): shown at once, and put back as it was when the
    /// computer refuses. A 409 means a later message exists; a 404 that the run is gone. Either way the transcript is
    /// read again so it shows what the computer has.
    public func choose(runId: String) async {
        guard canChoose, let next = RunAttempts.choose(messages, runId: runId) else { return }
        guard next != messages else { return }
        let previous = messages
        messages = next
        do {
            try await apiClient.post("/api/v1/chat/\(chatId)/choose", body: ChooseBody(runId: runId))
            choiceCount += 1
        } catch {
            guard !isCancellation(error) else { return }
            if messages == next { messages = previous }
            let http = error as? HTTPError
            let message: String
            if http?.code == "ATTEMPT_LOCKED" {
                message = CompareText.locked
            } else if http?.code == "RUN_NOT_FOUND" {
                message = CompareText.missing
            } else {
                message = error.localizedDescription
            }
            if http?.statusCode == 409 || http?.statusCode == 404 { await loadHistory() }
            errorMessage = message
            failureCount += 1
        }
    }

    /// The answer a chosen one was compared with, read-only, and whether it may still be swapped in.
    func otherVersion(runId: String) -> OtherVersion? {
        let rows = messages.filter { $0.role != "user" && $0.runId == runId }
        guard !rows.isEmpty else { return nil }
        let turn = RunGrouper.buildTurn(runId: runId, messages: rows)
        let canSwap = segments.contains { segment in
            guard case .assistantTurn(let chosen) = segment, case .chosen(let others, let canSwap)? = chosen.attempt
            else { return false }
            return canSwap && others.contains(runId)
        }
        return OtherVersion(turn: turn, canSwap: canSwap && canChoose)
    }

    /// The Sources sheet's content for one of the transcript's turns, at a citation chip's source when it names one.
    func sourcesSheet(forTurn turnId: String, marker: Int? = nil) -> SourcesSheetModel? {
        for segment in segments {
            if case .assistantTurn(let turn) = segment, turn.id == turnId {
                return SourcesSheetModel(turn: turn, marker: marker)
            }
        }
        return nil
    }

    /// Takes the notice off the screen now, and stops the timer that would have.
    public func dismissNotice() {
        noticeClearTask?.cancel()
        noticeClearTask = nil
        notice = nil
    }

    private func startTurn(
        with userMessage: ChatMessage, arranging arrange: ([ChatMessage]) -> [ChatMessage] = { $0 }
    ) async {
        messages = arrange(messages + [userMessage])
        turnWasStopped = false
        clearRunError()
        dismissNotice()
        sendCount += 1
        status = .submitted  // disable the composer now, before the first stream update arrives

        let options = composerTools?.turnOptions ?? TurnOptions()
        if submitInterval != nil {
            Self.submitSignposter.emitEvent("Local preparation complete")
        }
        let updates = await streamManager.send(
            chatId: chatId, messages: messages, serverConfig: serverConfig, options: options)
        if submitInterval != nil {
            Self.submitSignposter.emitEvent("Request prepared")
        }
        await consume(updates)
    }

    /// The inline error and the alert text it stood in for go together, so neither outlives the other.
    private func clearRunError() {
        if liveRunError != nil { errorMessage = nil }
        liveRunError = nil
    }

    private func show(_ incoming: StreamNotice) {
        guard !incoming.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        noticeClearTask?.cancel()
        notice = incoming
        let (lifetime, sleep) = (noticeLifetime, noticeSleep)
        noticeClearTask = Task { [weak self] in
            try? await sleep(lifetime)
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    private static var nowMs: Double { Date().timeIntervalSince1970 * 1000 }
    private static func newMessageId() -> String { UUID().uuidString.lowercased() }

    /// Ends the turn in flight (the Stop button): the partial reply stays, and no error is shown.
    /// `consume` receives the manager's `.status(.idle)` and `.finished` and ends by itself.
    /// Does nothing when this view model has no turn in flight, so an idle view model can never
    /// cancel a turn that belongs to someone else.
    ///
    /// `isTurnInFlight` is only a locally cached mirror of the manager's state, so it can still
    /// read `true` for a moment after the turn has already finished or failed on the manager side
    /// (that update is sitting in the stream, not drained by `consume` yet). `cancel(_:)`'s own
    /// `Bool` is the one atomic answer for whether this call actually stopped anything; only then
    /// is this counted as a stop, so a turn that in truth already ended normally cannot be
    /// mislabeled here and have its real `.finished` wrongly excluded from `completedTurnCount`.
    public func stop() async {
        guard isTurnInFlight else { return }
        guard await streamManager.cancel(chatId) else { return }
        turnWasStopped = true
        stopCount += 1
    }

    private func finishSubmitMeasurement() {
        guard let interval = submitInterval else { return }
        Self.submitSignposter.endInterval("Submit ended", interval)
        submitInterval = nil
    }

    private func consume(_ updates: AsyncStream<ChatStreamUpdate>) async {
        for await update in updates {
            switch update {
            case .messages(let messages):
                self.messages = messages
                computerUseFrames.ingest(segments)
                if let interval = submitInterval {
                    Self.submitSignposter.endInterval("First server update", interval)
                    submitInterval = nil
                }
            case .status(let status):
                self.status = status
            case .title(let title):
                chatTitle = Self.oneLine(title) ?? chatTitle
            case .notice(let notice):
                show(notice)
            case .approval(let event):
                approvals.apply(event)
            case .memoriesUsed(let runId, let memories):
                memoryFoot.applyUsed(runId: runId, memories: memories)
            case .memoryChanged:
                let run = messages.last { $0.role == "user" }
                memoryFoot.memoryChanged(inRun: run.map { $0.runId ?? $0.id })
            case .finished(let messages):
                finishSubmitMeasurement()
                self.messages = messages
                status = .idle
                if !turnWasStopped {
                    completedTurnCount += 1
                    refreshCachedPage()
                }
            case .unreachable:
                connection.markOffline()
            case .failed(let message):
                finishSubmitMeasurement()
                if let run = messages.last(where: { $0.role == "user" }) {
                    liveRunError = LiveRunError(runId: run.runId ?? run.id, message: message)
                }
                errorMessage = message
                failureCount += 1
                status = .error
            }
        }
    }

    /// A chat title on one line; nil when there is nothing to show. Real titles can be long and multi-line.
    private static func oneLine(_ title: String?) -> String? {
        guard let collapsed = title?.collapsedWhitespace, !collapsed.isEmpty else { return nil }
        return collapsed
    }

    /// Generated titles are not bounded — the owner's history holds one of 1211 characters — while a
    /// title bar shows about thirty. Handed the whole string, the bar stops centring the title and
    /// stretches it across the toolbar buttons, so the displayed text is cut here. `chatTitle` keeps
    /// the server's text as it came.
    private static let displayTitleLimit = 80

    private static func shortened(_ title: String) -> String {
        guard title.count > displayTitleLimit else { return title }
        return title.prefix(displayTitleLimit).trimmingCharacters(in: .whitespaces) + "…"
    }
}

private struct ChooseBody: Encodable, Sendable {
    let runId: String
}
