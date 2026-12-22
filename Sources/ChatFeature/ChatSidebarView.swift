import OdyKit
import Combine
import Models
import NetworkingKit
import SwiftUI

/// Room for body-sized titles without the system's full 16 pt vertical padding. With separators hidden,
/// conversations read as one column, aligned with the sidebar's navigation and section headings.
private let sidebarRowInsets = EdgeInsets(top: 12, leading: 24, bottom: 12, trailing: 16)

/// The width of the icon column every icon row shares, so the titles line up whatever the glyph (ISSUE-297).
private let sidebarIconColumn: CGFloat = 26

/// A sidebar row's icon and title: the glyph at the text's size and one weight, centred in a fixed column, the
/// title beside it. Workspaces and Philharmonic's pages share it, so no row sets its own glyph size.
public struct SidebarLabel: View {
    let title: LocalizedStringResource
    let systemImage: String
    @ScaledMetric(relativeTo: .body) private var column = sidebarIconColumn

    public init(_ title: LocalizedStringResource, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    public var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.body)
                .imageScale(.large)
                .symbolRenderingMode(.monochrome)
                .frame(width: column)
                .accessibilityHidden(true)
            Text(title)
                .lineLimit(1)
        }
    }
}

/// Section titles carry the navigation hierarchy; all align with the conversation rows.
public struct SidebarSectionHeader: View {
    let title: LocalizedStringResource

    public init(_ title: LocalizedStringResource) { self.title = title }

    public var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(Color(uiColor: .label))
            .textCase(nil)
            .padding(.leading, 8)
            .padding(.top, 20)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A hairline between the workspace switch and the workspace's own pages, so a page never reads as a workspace.
/// A section's header, not a row: a row is never shorter than the list's 44 pt.
public struct SidebarDivider: View {
    @Environment(\.displayScale) private var displayScale

    public init() {}

    public var body: some View {
        // A drawn hairline: `Divider` takes the axis of the stack it lands in, and a list row's is horizontal, which
        // stood it on end.
        Rectangle()
            .fill(Color(uiColor: .separator))
            .frame(maxWidth: .infinity)
            .frame(height: 1 / displayScale)
            .padding(.vertical, 8)
            .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// The sidebar stands docked beside the content (a wide screen) rather than sliding over it: it then takes a
    /// surface a step off the page's, as Claude's does on the Duo (owner, 2026-10-23), so the two read as two panes.
    @Entry public var sidebarIsDocked = false
}

/// Takes the sidebar page away again, back to the content. Set only where the sidebar is a page of its own (a
/// narrow screen); docked beside the content it has nothing to close.
public struct CloseSidebarAction {
    let action: () -> Void
    public init(_ action: @escaping () -> Void) { self.action = action }
    public func callAsFunction() { action() }
}

extension EnvironmentValues {
    @Entry public var closeSidebar: CloseSidebarAction? = nil
}

/// The docked sidebar's surface: a little darker than the page in light, a little lighter in dark.
private let dockedSidebarSurface = Color(
    uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.085, alpha: 1) : UIColor(white: 0.955, alpha: 1)
})

/// One selectable sidebar row — a Recents chat or a search result.
///
/// The padding is part of the row's own hit area and the list row itself gets no insets, so the
/// whole cell selects the chat; `listRowInsets` would pad *around* the content shape and leave the
/// edges of the row to the list. `minHeight` keeps the shape at the 44 pt touch target even at a
/// small text size, where the content alone would be shorter than the list's minimum row height.
///
/// Not a `Button`: one inside a `List` fires on touch-up wherever the finger ended up, so a left
/// swipe over a row closed the drawer and opened that chat at the same time. The touches are read by
/// `SidebarRowTouchSurface`, whose tap fails as soon as the finger moves, which leaves the swipe to the
/// drawer and the scroll to the list — and what the `Button` gave VoiceOver is spelled out instead,
/// the trait plus an activation action.
/// The selected row's fill: a quiet tint that says "here", not a slab (ISSUE-297; it was 8 %).
public let sidebarSelectedFill = 0.055
/// A finger down on a row: a touch darker than the selection, so pressing the selected row still shows.
public let sidebarPressedFill = 0.08

private struct SidebarRow: ViewModifier {
    let isSelected: Bool
    var menu: (() -> UIMenu)? = nil
    let select: () -> Void
    /// A finger down on the row, for the background tint below; `SidebarRowTouchSurface` reports it.
    @State private var isPressed = false
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(sidebarRowInsets)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .overlay {
                SidebarRowTouchSurface(select: select, pressChanged: { isPressed = $0 }, menu: menu)
                    .accessibilityHidden(true)
            }
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
            // A shape, not a plain colour: `listRowBackground` otherwise fills the row's full,
            // square-cornered bounds edge to edge. Padding the shape itself insets it into a pill
            // within that space instead.
            .listRowBackground(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        isPressed
                            ? Color.primary.opacity(sidebarPressedFill)
                            : isSelected
                                ? Color(uiColor: .tertiarySystemFill)
                                : isHovered ? Color.primary.opacity(0.04) : Color.clear
                    )
                    .padding(.horizontal, 8)
                    .padding(.vertical, 1)
            )
            .onHover { isHovered = $0 }
            .hoverEffect(.highlight)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: isPressed)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select() }
    }
}

extension View {
    /// A sidebar row: full width, the press and selected tints, and a tap that leaves a swipe to the drawer.
    public func sidebarRow(
        isSelected: Bool, menu: (() -> UIMenu)? = nil, select: @escaping () -> Void
    ) -> some View {
        modifier(SidebarRow(isSelected: isSelected, menu: menu, select: select))
    }
}

/// The drawer's content: workspaces, Recents, and an inline search. It owns its `NavigationStack`, so
/// the title and the search button are native; the bottom bar is a `safeAreaBar` of its own, because a
/// bottom-bar toolbar item cannot show a labelled button. Rows have no swipe actions (a left swipe
/// closes the drawer); a chat is deleted from its long-press menu.
/// What "Copy Chat ID" puts on the pasteboard: the id the computer knows the conversation by, and nothing
/// else. It is pasted into another chat, for the model to look that conversation up.
enum ConversationID {
    static func copyText(for chat: ChatSummary) -> String {
        chat.id.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public struct ChatSidebarView<Workspaces: View, Lists: View>: View {
    @State private var list: ChatListViewModel
    @State private var search: ChatSearchViewModel
    @State private var isSearching = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    /// Bumped exactly once when a chat's delete succeeds and its row leaves the list — a plain
    /// counter so `sensoryFeedback` fires with the row's removal, not when the context menu opens
    /// and not for a failed delete (which raises `list.showsErrorAlert` instead).
    @State private var deletedTrigger = 0
    /// The chat a rename alert is open for, and the text it is editing. `nil` closes the alert; a
    /// non-nil `renamingChat` and the alert's own `isPresented` are two views of the same state, so
    /// they cannot disagree about whether it is on screen.
    @State private var renamingChat: ChatSummary?
    @State private var renameText = ""
    /// The chat a delete is waiting on the person to confirm (ISSUE-112): a menu released on Delete by a dragging
    /// finger used to delete at once.
    @State private var deletingChat: ChatSummary?
    @State private var pendingDeleteID: String?
    @State private var linkedMemories: [LinkedMemory]?
    /// Bumped when a conversation's id has been put on the pasteboard: the only sign that it was.
    @State private var copiedTrigger = 0
    /// Raised by a tap on a chat that was never stored on this iPhone while the computer is away.
    @State private var showsUnavailable = false

    private let activeChatId: String
    private let isOpen: Bool
    private let reloadToken: Int
    private let searchRequest: Int
    private let onNewWindow: (() -> Void)?
    private let onSelectChat: (String, String?) -> Void
    private let onSelectSearchResult: ((String, String?, ChatSearchTarget) -> Void)?
    private let onNewChat: () -> Void
    private let onOpenSettings: () -> Void
    private let onDeleteChat: (String) -> Void
    private let onRenameChat: (String, String) -> Void
    private let onRecentsChange: ([ChatSummary]) -> Void
    private let workspaces: Workspaces
    /// Drawn where Recents is when `showsRecents` is false (another workspace's own list).
    private let lists: Lists
    /// False in a workspace other than Chat: no favourites, Recents, chat search or New Chat.
    private let showsRecents: Bool

    /// A brand name: a plain `String`, shown as is and never looked up in the catalog.
    private static var appName: String { "Actovia" }

    public init(
        apiClient: APIClient,
        activeChatId: String,
        isOpen: Bool,
        reloadToken: Int,
        onSelectChat: @escaping (String, String?) -> Void,
        onSelectSearchResult: ((String, String?, ChatSearchTarget) -> Void)? = nil,
        onNewChat: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onDeleteChat: @escaping (String) -> Void,
        onRenameChat: @escaping (String, String) -> Void,
        onRecentsChange: @escaping ([ChatSummary]) -> Void = { _ in },
        showsRecents: Bool = true,
        offlineStore: OfflineChatStore? = nil,
        searchRequest: Int = 0,
        onNewWindow: (() -> Void)? = nil,
        @ViewBuilder workspaces: () -> Workspaces,
        @ViewBuilder lists: () -> Lists
    ) {
        _list = State(
            initialValue: ChatListViewModel(
                apiClient: apiClient, offlineStore: offlineStore, status: apiClient.status ?? .shared))
        _search = State(initialValue: ChatSearchViewModel(apiClient: apiClient))
        self.activeChatId = activeChatId
        self.isOpen = isOpen
        self.reloadToken = reloadToken
        self.searchRequest = searchRequest
        self.onNewWindow = onNewWindow
        self.onSelectChat = onSelectChat
        self.onSelectSearchResult = onSelectSearchResult
        self.onNewChat = onNewChat
        self.onOpenSettings = onOpenSettings
        self.onDeleteChat = onDeleteChat
        self.onRenameChat = onRenameChat
        self.onRecentsChange = onRecentsChange
        self.workspaces = workspaces()
        self.lists = lists()
        self.showsRecents = showsRecents
    }

    @Environment(\.sidebarIsDocked) private var isDocked
    @Environment(\.closeSidebar) private var closeSidebar
    private var dockedSurface: Color { dockedSidebarSurface }

    public var body: some View {
        NavigationStack {
            List {
                if !list.canEdit {
                    OfflineBanner(lastSyncedAt: list.lastSyncedAt) { Task { await list.refresh() } }
                        .padding(.horizontal, -12)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                }
                // On the rows, not on the `Section`: a section passes the hidden separator down
                // but keeps the insets to itself.
                Section {
                    // Each row is a `sidebarRow`, which brings its own insets and fill.
                    workspaces
                        .listRowSeparator(.hidden)
                }
                .listSectionSeparator(.hidden)
                if showsRecents {
                    if !list.favorites.isEmpty {
                        Section {
                            ForEach(list.favorites) { chat in
                                row(for: chat)
                            }
                        } header: {
                            SidebarSectionHeader("ios:chat.sidebar.favorites")
                        }
                        .listSectionSeparator(.hidden)
                    }
                    recentsSection
                } else {
                    lists
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background {
                (isDocked ? dockedSurface : Color(.systemBackground)).ignoresSafeArea()
            }
            // The insets alone do not shrink a row below the list's own minimum, which is what held
            // the rows at 52 pt. 44 pt is the touch-target floor, never less.
            .environment(\.defaultMinListRowHeight, 44)
            // A section header is as tall as its own padding says, not the plain list's roomy default, which left a
            // gap above Recents and Groups the size of a row.
            .environment(\.defaultMinListHeaderHeight, 0)
            // Sections follow each other at their header's own spacing; the plain list's default put a row's height
            // of air between Favorites and Recents (ISSUE-297).
            .listSectionSpacing(0)
            // The bottom bar is not a system `.bottomBar`, so it does not get the scroll edge
            // effect for free: without it the rows print through the pill and the gear, and at
            // an accessibility text size a title is chopped mid-word by them.
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            // Spinner, empty state, failure and results all cross-fade instead of cutting — the
            // Recents block only when a load finishes, search on every phase it can be in while a
            // query is live (apple-design: preventing a jarring change).
            .animation(.easeOut(duration: 0.15), value: list.chats.isEmpty)
            .animation(.easeOut(duration: 0.15), value: list.canEdit)
            .animation(.easeOut(duration: 0.15), value: search.phase)
            .animation(.easeOut(duration: 0.15), value: search.isSearching)
            // Blank always: the system's own inline title centres itself and stays small, neither
            // of which is what "Actovia" should do here. `sidebarToolbar`'s leading item draws it
            // instead, left-aligned and a size up from that.
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(isDocked ? dockedSurface : Color(.systemBackground), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .toolbar { sidebarToolbar }
            // Hidden while searching so it cannot ghost through the keyboard.
            .safeAreaBar(edge: .bottom) {
                if !isSearching {
                    bottomBar
                }
            }
            // A full `load()`, not `refresh()`: this runs at launch and again after Settings closes, and
            // Settings can change the server address, so a silent refresh could leave the old server's
            // chats on screen.
            .task(id: reloadToken) { await list.load() }
            .onChange(of: loadedChats, initial: true) { _, chats in
                if let chats { onRecentsChange(chats) }
            }
            .refreshable { await list.load() }
            .task(id: isOpen && showsRecents && scenePhase == .active) {
                guard isOpen, showsRecents, scenePhase == .active else { return }
                while !Task.isCancelled {
                    await list.refresh()
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: ChatHistoryChanges.notification).receive(
                    on: RunLoop.main)
            ) { _ in
                guard isOpen, showsRecents else { return }
                Task { await list.refresh() }
            }
            // The computer is back: read the list again, so the greyed rows and the banner clear.
            .onChange(of: list.canEdit) { _, canEdit in
                if canEdit { Task { await list.refresh() } }
            }
            .onChange(of: isOpen) { _, nowOpen in
                if nowOpen {
                    Task { await list.refresh() }
                } else {
                    leaveSearch()
                }
            }
            .alert("ios:offline.unavailableTitle", isPresented: $showsUnavailable) {
                Button("ios:app.alert.ok") {}
            } message: {
                Text("ios:offline.unavailableMessage")
            }
            .alert(
                "ios:chat.alert.errorTitle",
                isPresented: Binding(
                    get: { list.showsErrorAlert },
                    set: { if !$0 { list.errorMessage = nil } }
                )
            ) {
                Button("ios:app.alert.ok") {}
            } message: {
                Text(list.errorMessage ?? "")
            }
            .alert(
                "ios:chat.sidebar.renameTitle",
                isPresented: Binding(
                    get: { renamingChat != nil },
                    set: { if !$0 { renamingChat = nil } }
                ),
                presenting: renamingChat
            ) { chat in
                TextField("ios:chat.sidebar.renameTitle", text: $renameText)
                // Never a blank title: the row would have nothing left to show, and
                // `list.rename` would reject it anyway. Disabling here keeps the person in the
                // dialog to fix it instead of a tap that silently does nothing.
                Button("common:action.save") {
                    let title = renameText
                    Task {
                        if await list.rename(chat, to: title) {
                            onRenameChat(chat.id, title.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                    }
                }
                .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("common:action.cancel", role: .cancel) {}
            }
            .confirmationDialog(
                "chat:sidebar.deleteDialog.title",
                isPresented: Binding(get: { deletingChat != nil }, set: { if !$0 { deletingChat = nil } }),
                titleVisibility: .visible,
                presenting: deletingChat
            ) { chat in
                if let linkedMemories, !linkedMemories.isEmpty {
                    Button("chat:sidebar.deleteDialog.keepMemories", role: .destructive) { delete(chat) }
                    Button("chat:sidebar.deleteDialog.deleteMemories", role: .destructive) { delete(chat, deleteMemories: true) }
                } else {
                    Button("common:action.delete", role: .destructive) { delete(chat) }
                }
                Button("common:action.cancel", role: .cancel) {}
            } message: { chat in
                Text(ChatDeleteConfirmation.message(for: chat, linkedMemories: linkedMemories))
            }
            // Haptics: the causal event only — the alert's own appearance, and a delete once the
            // row is actually gone (apple-design §13). Neither fires for the tap that opens the
            // context menu, and a failed delete gets only the error haptic above.
            .actoviaFeedback(trigger: list.showsErrorAlert) { old, new in
                !old && new ? .error : nil
            }
            .actoviaFeedback(.impact(weight: .medium), trigger: deletedTrigger)
            .actoviaFeedback(.success, trigger: copiedTrigger)
        }
        // Search takes the screen, Hikki's way (owner, 2026-10-23): the field and Cancel on top, Recents under
        // it until something is typed, then the matches. On a narrow screen it covers everything; on a wide one
        // (the unfolded Duo) it is a card over the dimmed app.
        .fullScreenCover(isPresented: searchPresented(compact: true)) {
            searchSheet
        }
        .onChange(of: searchRequest) { isSearching = true }
        .sheet(isPresented: searchPresented(compact: false)) {
            searchSheet
                .presentationSizing(.page)
        }
    }

    // MARK: - Rows

    private func row(for chat: ChatSummary) -> some View {
        let available = list.isAvailableOffline(chat.id)
        return HStack(spacing: 8) {
            Text(chat.title.collapsedWhitespace)
                .font(.body.weight(chat.id == activeChatId ? .medium : .regular))
                .lineLimit(1)
            Spacer(minLength: 8)
            if let timestamp = RecentTimestamp.format(chat.createdAt) {
                Text(timestamp)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    // Keeps its own width; the title above truncates first.
                    .layoutPriority(1)
            }
        }
        // The selected tint lives inside `SidebarRow` now, alongside the press tint: applying
        // `.listRowBackground` again out here would simply replace whichever one it set.
        // The long-press menu is the row's own, shown without lifting anything (see `SidebarRowTouchSurface`);
        // VoiceOver gets the same four as named actions. Both close over this row's chat, so nothing indexes
        // `list.chats` after a concurrent load.
        // Greyed while the computer is away and this chat was never stored here.
        .foregroundStyle(available ? .primary : .secondary)
        .modifier(
            SidebarRow(isSelected: chat.id == activeChatId, menu: { menu(for: chat) }) {
                if available { select(chat.id, chat.title) } else { showsUnavailable = true }
            }
        )
        .accessibilityActions {
            // Offline only Copy Chat ID is left: the others would change something on the computer.
            if list.canEdit {
                Button {
                    Task { await list.toggleFavorite(chat) }
                } label: {
                    favoriteActionName(for: chat)
            }
                Button {
                    beginRename(chat)
                } label: {
                    Text("chat:sidebar.history.rename")
                }
            }
            Button {
                copyID(of: chat)
            } label: {
                Text("ios:chat.sidebar.copyConversationId")
            }
            if list.canEdit {
                Button {
                    beginDelete(chat)
                } label: {
                    Text("common:action.delete")
                }
            }
        }
        // A leading swipe stars the chat (the desktop's star on hover); the row moves to Favorites at once.
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if list.canEdit {
                favoriteButton(for: chat)
                    .tint(.yellow)
            }
        }
    }

    /// Greyed out while the computer is away: what the entry changes lives there.
    private var editAttributes: UIMenuElement.Attributes { list.canEdit ? [] : .disabled }

    /// Favorite (or Unfavorite), Rename, Copy Chat ID, Delete.
    private func menu(for chat: ChatSummary) -> UIMenu {
        let favorite =
            chat.favorite == true
            ? UIAction(
                title: String(localized: "ios:chat.sidebar.unfavorite", defaultValue: "Unfavorite"),
                image: UIImage(systemName: "star.slash"), attributes: editAttributes
            ) { _ in Task { await list.toggleFavorite(chat) } }
            : UIAction(
                title: String(localized: "ios:chat.sidebar.favorite", defaultValue: "Favorite"),
                image: UIImage(systemName: "star"), attributes: editAttributes
            ) { _ in Task { await list.toggleFavorite(chat) } }
        return UIMenu(children: [
            favorite,
            UIAction(
                title: String(localized: "chat:sidebar.history.rename", defaultValue: "Rename"),
                image: UIImage(systemName: "pencil"), attributes: editAttributes
            ) { _ in beginRename(chat) },
            UIAction(
                title: String(
                    localized: "ios:chat.sidebar.copyConversationId", defaultValue: "Copy Chat ID"),
                image: UIImage(systemName: "doc.on.doc")
            ) { _ in copyID(of: chat) },
            UIAction(
                title: String(localized: "common:action.delete", defaultValue: "Delete"),
                image: UIImage(systemName: "trash"),
                attributes: list.canEdit ? .destructive : [.destructive, .disabled]
            ) { _ in beginDelete(chat) },
        ])
    }

    private func favoriteActionName(for chat: ChatSummary) -> Text {
        chat.favorite == true ? Text("ios:chat.sidebar.unfavorite") : Text("ios:chat.sidebar.favorite")
    }

    private func beginRename(_ chat: ChatSummary) {
        renameText = chat.title.collapsedWhitespace
        renamingChat = chat
    }

    private func copyID(of chat: ChatSummary) {
        UIPasteboard.general.string = ConversationID.copyText(for: chat)
        copiedTrigger += 1
    }

    private func beginDelete(_ chat: ChatSummary) {
        pendingDeleteID = chat.id
        Task {
            let references = await list.linkedMemories(for: chat)
            guard pendingDeleteID == chat.id else { return }
            pendingDeleteID = nil
            linkedMemories = references
            deletingChat = chat
        }
    }

    private func delete(_ chat: ChatSummary, deleteMemories: Bool = false) {
        Task {
            if await list.delete(chat, deleteMemories: deleteMemories) {
                deletedTrigger += 1
                onDeleteChat(chat.id)
            }
        }
    }

    /// The chat list once a load has answered: before it the empty list means "not known yet", and passing that on
    /// would blank the widgets' recents at every launch; a failed load leaves what they last showed.
    /// Star or unstar — two buttons, not one with a ternary label: each state has its own words.
    @ViewBuilder
    private func favoriteButton(for chat: ChatSummary) -> some View {
        if chat.favorite == true {
            Button {
                Task { await list.toggleFavorite(chat) }
            } label: {
                Label("ios:chat.sidebar.unfavorite", systemImage: "star.slash")
            }
        } else {
            Button {
                Task { await list.toggleFavorite(chat) }
            } label: {
                Label("ios:chat.sidebar.favorite", systemImage: "star")
            }
        }
    }

    /// The list's end while older pages remain: a spinner that asks for the next page as it scrolls into view.
    private var loadMoreRow: some View {
        HStack {
            Spacer()
            ProgressView()
            Spacer()
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .task { await list.loadMore() }
    }

    private var loadedChats: [ChatSummary]? {
        list.hasLoaded && !list.loadFailed ? list.chats : nil
    }

    @ViewBuilder
    private var searchResultRows: some View {
        if case .results(let results) = search.phase {
            ForEach(results) { result in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(SearchHighlight.attributed(result.title.collapsedWhitespace, query: search.query))
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if let timestamp = RecentTimestamp.format(result.matchedAt) {
                            Text(timestamp)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                    }
                    if let snippet = result.snippets.first {
                        Text(SearchHighlight.attributed(snippet.text, query: search.query))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                // Title and snippet are one element to VoiceOver, as the button's label used to be.
                .accessibilityElement(children: .combine)
                .modifier(
                    SidebarRow(isSelected: false) {
                        select(result.id, result.title.collapsedWhitespace, target: result.snippets.first.map(ChatSearchTarget.init))
                    })
            }
        }
    }

    // MARK: - States

    /// A row of the Recents section, not an overlay of the whole list: the list carries the workspace
    /// rows now, and a centred overlay covered them — at an accessibility text size it printed "Can't
    /// load chats" straight across Chat and Philharmonic.
    @ViewBuilder
    private var recentsStateRow: some View {
        if list.chats.isEmpty {
            Group {
                // Not loaded yet reads as "loading", never as "No chats yet".
                if list.isLoading || !list.hasLoaded {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else if list.loadFailed {
                    ContentUnavailableView {
                        Label("ios:chat.sidebar.loadFailedTitle", systemImage: "wifi.exclamationmark")
                    } description: {
                        // The error text lives here, not in an alert (see `showsErrorAlert`).
                        VStack(spacing: 4) {
                            if let message = list.errorMessage {
                                Text(message)
                            }
                            Text("ios:chat.sidebar.loadFailedHint")
                        }
                    } actions: {
                        // A list row makes its buttons plain, which would leave Retry looking like
                        // static text; `.borderless` gives it the tint back.
                        Button("common:action.retry") { Task { await list.load() } }
                            .buttonStyle(.borderless)
                    }
                } else {
                    ContentUnavailableView("ios:chat.sidebar.empty", systemImage: "message")
                }
            }
            .transition(.opacity)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
    }

    /// Search mode keeps its overlay: the results it would cover are the ones it replaces, and the
    /// spinner over stale results while a new query runs is the point.
    @ViewBuilder
    private var searchStateOverlay: some View {
        if isSearching && search.hasQuery {
            switch search.phase {
            // A retry shows the spinner too, so Retry gives feedback and the failure view is not
            // on screen while it runs. Earlier results stay visible while a new query is in flight.
            case .idle where search.isSearching, .failed where search.isSearching:
                ProgressView()
                    .accessibilityLabel("ios:chat.search.progressLabel")
                    .transition(.opacity)
            case .failed(let message):
                ContentUnavailableView {
                    Label("ios:chat.search.failedTitle", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("common:action.retry") { search.retry() }
                }
                .transition(.opacity)
            case .empty:
                ContentUnavailableView("ios:chat.search.noResults", systemImage: "magnifyingglass")
                    .transition(.opacity)
            case .idle, .results:
                EmptyView()
            }
        }
    }

    // MARK: - Toolbar and search mode

    @ToolbarContentBuilder
    private var sidebarToolbar: some ToolbarContent {
            ToolbarItem(placement: .topBarLeading) {
                // A brand name: shown as is, never looked up in the catalog (see `appName` above).
                // One size up from the system's own inline title (`.headline`), left-aligned
                // instead of centred, on the same line as Search either way.
                Text(Self.appName)
                    .font(.title2.weight(.semibold))
                    .padding(.leading, 8)
                    // The toolbar proposes this item a width tighter than "Actovia" needs (it
                    // truncated to "Ex…" with room to spare) — this is six fixed characters,
                    // never user content, so laying out at its own ideal size is safe.
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
            }
            // Without this, Liquid Glass gives a plain `Text` toolbar item the same circular
            // glass background a button gets — it read as a tappable "E…" bubble, not a title.
            .sharedBackgroundVisibility(.hidden)
            if let closeSidebar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        closeSidebar()
                    } label: {
                        Label("ios:app.sidebar.close", systemImage: "sidebar.leading")
                    }
                    .accessibilityIdentifier("sidebarClose")
                }
            }
            if showsRecents {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.snappy) { isSearching = true }
                    } label: {
                        Label("ios:chat.search.label", systemImage: "magnifyingglass")
                    }
                    .accessibilityIdentifier("sidebarSearch")
                }
            }
    }

    /// A primary compose action on the left and compact Settings on the right, like the drawer's search control.
    /// Both stay native buttons; their accessibility names and identifiers are independent of the visual labels.
    private var bottomBar: some View {
        HStack(spacing: 12) {
            if showsRecents {
                Button(action: onNewChat) {
                    Label("chat:sidebar.newChat", systemImage: "square.and.pencil")
                        .labelStyle(.titleAndIcon)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .font(.body.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("sidebarNewChat")
                .contextMenu {
                    if let onNewWindow {
                        Button("ios:app.newWindow", systemImage: "rectangle.badge.plus", action: onNewWindow)
                    }
                }
            }
            Spacer(minLength: 0)
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.body)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("common:nav.settings")
            .accessibilityIdentifier("sidebarSettings")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(isDocked ? dockedSurface : Color(.systemBackground))
        // The footer stays toolbar-sized; navigation and conversation text in the list keep their full scaling.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Opens a chat; picked from the search sheet, the sheet goes too.
    private func select(_ id: String, _ title: String?, target: ChatSearchTarget? = nil) {
        if isSearching { leaveSearch() }
        if let target, let onSelectSearchResult {
            onSelectSearchResult(id, title, target)
        } else {
            onSelectChat(id, title)
        }
    }

    /// Recents, in the sidebar and in the search sheet before anything is typed.
    private var recentsSection: some View {
        Section {
            ForEach(list.recents) { chat in
                row(for: chat)
            }
            if list.hasMore, !list.chats.isEmpty {
                loadMoreRow
            }
            recentsStateRow
        } header: {
            SidebarSectionHeader("ios:chat.sidebar.recents")
        }
        .listSectionSeparator(.hidden)
    }

    /// Whether search is open in the presentation for this width: one of the two, never both.
    private func searchPresented(compact: Bool) -> Binding<Bool> {
        Binding(
            get: { isSearching && (horizontalSizeClass != .regular) == compact },
            set: { if !$0 { leaveSearch() } })
    }

    private var searchSheet: some View {
        VStack(spacing: 0) {
            SidebarSearchBar(
                text: Binding(get: { search.query }, set: { search.updateQuery($0) }),
                onCancel: leaveSearch
            )
                .padding(.top, 8)
            List {
                if search.hasQuery {
                    searchResultRows
                } else {
                    recentsSection
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 44)
            .scrollDismissesKeyboard(.interactively)
            .overlay { searchStateOverlay }
            .animation(.easeOut(duration: 0.15), value: search.phase)
            .animation(.easeOut(duration: 0.15), value: search.hasQuery)
        }
        .presentationDragIndicator(.hidden)
    }

    private func leaveSearch() {
        withAnimation(.snappy) { isSearching = false }
        search.reset()
    }
}

extension ChatSidebarView where Lists == EmptyView {
    public init(
        apiClient: APIClient,
        activeChatId: String,
        isOpen: Bool,
        reloadToken: Int,
        onSelectChat: @escaping (String, String?) -> Void,
        onSelectSearchResult: ((String, String?, ChatSearchTarget) -> Void)? = nil,
        onNewChat: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onDeleteChat: @escaping (String) -> Void,
        onRenameChat: @escaping (String, String) -> Void,
        onRecentsChange: @escaping ([ChatSummary]) -> Void = { _ in },
        @ViewBuilder workspaces: () -> Workspaces
    ) {
        self.init(
            apiClient: apiClient, activeChatId: activeChatId, isOpen: isOpen, reloadToken: reloadToken,
            onSelectChat: onSelectChat, onSelectSearchResult: onSelectSearchResult,
            onNewChat: onNewChat, onOpenSettings: onOpenSettings,
            onDeleteChat: onDeleteChat, onRenameChat: onRenameChat, onRecentsChange: onRecentsChange,
            workspaces: workspaces, lists: { EmptyView() })
    }
}

/// The words of the confirmation before a chat is deleted (ISSUE-112).
enum ChatDeleteConfirmation {
    static func message(for chat: ChatSummary) -> String {
        let title = chat.title.collapsedWhitespace
        return String(
            localized: "ios:chat.sidebar.deleteMessage",
            defaultValue: "“\(title)” and its messages will be deleted. This can’t be undone.",
            comment:
                "Message of the confirmation before deleting a chat from the sidebar's long-press menu. %@ is the chat's title."
        )
    }

    static func message(for chat: ChatSummary, linkedMemories: [LinkedMemory]?) -> String {
        var result = message(for: chat)
        guard let linkedMemories else {
            return result + "\n\n" + String(localized: "chat:sidebar.deleteDialog.linkedMemoryLoadFailed", defaultValue: "Could not check linked memories. Deleting this chat will keep its memories.")
        }
        guard !linkedMemories.isEmpty else { return result }
        let count = String(linkedMemories.count)
        result += "\n\n" + String(localized: "chat:sidebar.deleteDialog.linkedMemories", defaultValue: "Linked memories (\(count))")
        let shared = String(linkedMemories.filter(\.shared).count)
        if linkedMemories.contains(where: \.shared) {
            result += "\n" + String(localized: "chat:sidebar.deleteDialog.sharedMemories", defaultValue: "\(shared) of these memories are also linked to other chats. They will be deleted too.")
        }
        return result
    }
}
