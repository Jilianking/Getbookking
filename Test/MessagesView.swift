import SwiftUI

struct MessagesView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var sessionStore: TenantSessionStore
    @EnvironmentObject var appTour: AppTourCoordinator
    @StateObject private var viewModel = MessagesViewModel()
    @State private var selectedThreadId: String?
    /// Open conversation's Select mode and top-bar menu.
    @StateObject private var threadChrome = MessageThreadChrome()
    @State private var showingCompose = false
    @State private var composePrefillPhone = ""
    @State private var composePrefillName = ""
    @State private var composePrefillBookingRequestId: String?
    @State private var composePrefillMessage = ""
    @State private var pendingThreadComposerDraft = ""
    @State private var searchText = ""
    @State private var showErrorAlert = false
    /// Select mode for deleting several conversations at once.
    @State private var isSelecting = false
    @State private var selectedForDelete: Set<String> = []
    @State private var pendingDeleteIds: [String] = []
    @State private var showDeleteConfirm = false
    @State private var isDeleting = false
    /// Inbox channel chips. Resets when Messages is opened again.
    @State private var channelFilter: MessageInboxChannel = .all
    @State private var showMessagingSettings = false
    @StateObject private var messagingSettingsViewModel = ManagerSettingsViewModel()
    /// Unread dots, shared with the web app.
    @ObservedObject private var readState = MessageReadState.shared
    var drawerState: DrawerState
    let sectionTitle: String

    private var visibleSummaries: [SmsThreadSummary] {
        viewModel.threadSummaries.visibleInbox(
            access: authViewModel.teamAccess,
            currentUserUid: authViewModel.currentUserUid
        )
    }

    private var channelSummaries: [SmsThreadSummary] {
        switch channelFilter {
        case .all:
            return visibleSummaries
        case .texts:
            return visibleSummaries.filter { !$0.isInstagram }
        case .instagram:
            return visibleSummaries.filter(\.isInstagram)
        }
    }

    private var filteredSummaries: [SmsThreadSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = channelSummaries
        guard !q.isEmpty else { return base }
        let qDigits = PhoneFormatting.digits(from: searchText)
        return base.filter { summary in
            let displayName = viewModel.resolvedDisplayName(for: summary)
            let handle = (summary.igUsername ?? "").lowercased()
            return displayName.lowercased().contains(q)
                || summary.clientName.lowercased().contains(q)
                || handle.contains(q)
                || summary.lastMessageBody.lowercased().contains(q)
                || (!qDigits.isEmpty && !summary.isInstagram && PhoneFormatting.digits(from: summary.threadId).contains(qDigits))
        }
    }

    var body: some View {
        NavigationStack {
            // Wide screens (iPhone Duo unfolded): list on the left, open conversation on the right.
            GeometryReader { geo in
            let wide = geo.size.width >= 700
            let listWidth: CGFloat = 320
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    AppFilterChipBar(
                        filters: MessageInboxChannel.allCases.map { (filter: $0, title: $0.title) },
                        selection: $channelFilter
                    )
                    .padding(.top, 8)
                    .padding(.bottom, 8)

                    Group {
                        if filteredSummaries.isEmpty {
                            ContentUnavailableView {
                                Label(emptyInboxTitle, systemImage: "message")
                            } description: {
                                Text(emptyInboxMessage)
                            } actions: {
                                if emptyInboxOffersCompose {
                                    Button("New message", action: startNewMessage)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            List {
                                ForEach(Array(filteredSummaries.enumerated()), id: \.element.id) { index, summary in
                                    HStack(spacing: 0) {
                                        if isSelecting {
                                            Image(systemName: selectedForDelete.contains(summary.threadId)
                                                  ? "checkmark.circle.fill" : "circle")
                                                .font(.title3)
                                                .foregroundStyle(selectedForDelete.contains(summary.threadId)
                                                                 ? AppDesign.brandWarm : AppDesign.textSecondary)
                                                .padding(.leading, 16)
                                                .accessibilityHidden(true)
                                        }
                                        ThreadRow(
                                            summary: summary,
                                            viewModel: viewModel,
                                            showsDivider: index < filteredSummaries.count - 1,
                                            showsChannelLabel: channelFilter != .instagram,
                                            isUnread: !authViewModel.isDemoMode && readState.isUnread(summary)
                                        )
                                    }
                                    .appTourAnchor(
                                        .messagesReply,
                                        isActive: appTour.isStepActive(.messagesReply)
                                            && summary.threadId == filteredSummaries.first?.threadId
                                    )
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if isSelecting {
                                            toggleSelected(summary.threadId)
                                        } else {
                                            selectedThreadId = summary.threadId
                                        }
                                    }
                                    .accessibilityAddTraits(
                                        isSelecting && selectedForDelete.contains(summary.threadId) ? .isSelected : []
                                    )
                                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                        if canDeleteConversations && !isSelecting {
                                            Button(role: .destructive) {
                                                pendingDeleteIds = [summary.threadId]
                                                showDeleteConfirm = true
                                            } label: {
                                                Label("Delete", systemImage: "trash")
                                            }
                                        }
                                    }
                                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                        if !isSelecting && !authViewModel.isDemoMode {
                                            if readState.isUnread(summary) {
                                                Button {
                                                    readState.markRead(summary)
                                                } label: {
                                                    Label("Read", systemImage: "envelope.open")
                                                }
                                                .tint(AppDesign.textSecondary)
                                            } else {
                                                Button {
                                                    readState.markUnread(summary)
                                                } label: {
                                                    Label("Unread", systemImage: "envelope.badge")
                                                }
                                                .tint(AppDesign.brandWarm)
                                            }
                                        }
                                    }
                                    .listRowInsets(EdgeInsets())
                                    .listRowSeparator(.hidden)
                                    .listRowBackground(AppDesign.cardBackground)
                                }
                            }
                            .listStyle(.plain)
                            .scrollContentBackground(.hidden)
                            .background(AppDesign.cardBackground)
                            .environment(\.defaultMinListRowHeight, 1)
                            .scrollDismissesKeyboard(.interactively)
                        }
                    }
                    .refreshable {
                        await viewModel.loadThreads(
                            isDemoMode: authViewModel.isDemoMode,
                            sessionStore: sessionStore
                        )
                        await viewModel.loadComposeClients(
                            isDemoMode: authViewModel.isDemoMode,
                            sessionStore: sessionStore
                        )
                    }
                }
                .frame(width: wide ? listWidth : nil)
                .frame(maxWidth: wide ? listWidth : .infinity, alignment: .leading)
                .allowsHitTesting(wide || selectedThreadId == nil)
                .accessibilityHidden(!wide && selectedThreadId != nil)

                if let threadId = selectedThreadId {
                    MessageThreadView(
                        threadId: threadId,
                        viewModel: viewModel,
                        drawerState: drawerState,
                        initialComposerDraft: pendingThreadComposerDraft,
                        onConsumedComposerDraft: { pendingThreadComposerDraft = "" },
                        chrome: threadChrome,
                        onBack: {
                            selectedThreadId = nil
                            pendingThreadComposerDraft = ""
                        }
                    )
                    .padding(.leading, wide ? listWidth : 0)
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
                } else if wide {
                    Text("Select a conversation")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.leading, listWidth)
                }
            }
            }
            .appScreenBackground()
            .appNavigationChrome()
            .navigationTitle(navigationTitleText)
            .navigationBarTitleDisplayMode(selectedThreadId == nil ? .large : .inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if selectedThreadId != nil, threadChrome.isSelecting {
                        Button("Cancel") { threadChrome.reset() }
                    } else {
                        Button(action: { drawerState.isOpen = true }) {
                            Image(systemName: "line.3.horizontal")
                                .foregroundStyle(AppDesign.textPrimary)
                        }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let openId = selectedThreadId {
                        if !threadChrome.isSelecting, canDeleteConversations {
                            Menu {
                                Button {
                                    threadChrome.start()
                                } label: {
                                    Label("Select messages", systemImage: "checkmark.circle")
                                }
                                Button {
                                    deleteOpenConversation(openId)
                                } label: {
                                    Label("Delete conversation", systemImage: "trash")
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.body.weight(.semibold))
                                    .frame(width: 32, height: 32)
                            }
                            .accessibilityLabel("Conversation options")
                        }
                    } else if isSelecting {
                        Button("Done") {
                            isSelecting = false
                            selectedForDelete = []
                        }
                    } else if selectedThreadId == nil {
                        Menu {
                            if canDeleteConversations, !filteredSummaries.isEmpty {
                                Button("Select") {
                                    selectedForDelete = []
                                    isSelecting = true
                                }
                            }
                            Button("Settings") {
                                showMessagingSettings = true
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.body.weight(.semibold))
                                .frame(width: 32, height: 32)
                        }
                        .accessibilityLabel("More")
                    }
                }
            }
            .sheet(isPresented: $showingCompose) {
                ComposeMessageView(
                    viewModel: viewModel,
                    drawerState: drawerState,
                    prefillPhone: composePrefillPhone,
                    prefillClientName: composePrefillName,
                    prefillBookingRequestId: composePrefillBookingRequestId,
                    prefillMessage: composePrefillMessage,
                    onSent: { threadId in
                        selectedThreadId = threadId
                    }
                )
                .environmentObject(authViewModel)
                .environmentObject(sessionStore)
            }
            .onChange(of: viewModel.lastError) { _, err in
                showErrorAlert = err != nil
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selectedThreadId == nil {
                    inboxBottomBar
                }
            }
            .onChange(of: channelFilter) { _, _ in
                let visibleIds = Set(filteredSummaries.map(\.threadId))
                selectedForDelete.formIntersection(visibleIds)
            }
            .confirmationDialog(
                pendingDeleteIds.count == 1
                    ? "Delete this conversation?"
                    : "Delete \(pendingDeleteIds.count) conversations?",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    let ids = pendingDeleteIds
                    Task {
                        isDeleting = true
                        let ok = await viewModel.deleteThreads(ids)
                        isDeleting = false
                        if ok {
                            selectedForDelete.subtract(ids)
                            if selectedForDelete.isEmpty { isSelecting = false }
                            if let open = selectedThreadId, ids.contains(open) {
                                threadChrome.reset()
                                selectedThreadId = nil
                            }
                        }
                    }
                }
                Button("Cancel", role: .cancel) { pendingDeleteIds = [] }
            } message: {
                Text("This permanently deletes the messages and any photos in them. It can't be undone.")
            }
            .alert("Message", isPresented: $showErrorAlert) {
                Button("OK", role: .cancel) {
                    viewModel.lastError = nil
                }
            } message: {
                Text(viewModel.lastError ?? "")
            }
            .onChange(of: selectedThreadId) { _, threadId in
                threadChrome.reset()
                // Thread owns left-edge swipe for back; inbox allows root drawer edge-open.
                drawerState.suppressDrawerEdgeOpen = threadId != nil
                guard threadId == nil else { return }
                Task {
                    await viewModel.loadComposeClients(
                        isDemoMode: authViewModel.isDemoMode,
                        sessionStore: sessionStore
                    )
                }
            }
            .onChange(of: drawerState.selectedSection) { _, section in
                if section == .messages {
                    drawerState.suppressDrawerEdgeOpen = selectedThreadId != nil
                }
            }
            .onChange(of: drawerState.messagesOpenThreadId) { _, threadId in
                applyOpenThreadFromPush(threadId)
            }
            .onChange(of: drawerState.messagesShouldOpenCompose) { _, shouldOpen in
                guard shouldOpen else { return }
                applyMessagesComposePrefill(from: drawerState)
                selectedThreadId = nil
                showingCompose = true
            }
            .onChange(of: drawerState.appTourDismissModalsToken) { _, _ in
                selectedThreadId = nil
                showingCompose = false
            }
            .onChange(of: appTour.activeStep) { _, step in
                guard step == .messagesReply else { return }
                Task {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    if selectedThreadId == nil, let first = filteredSummaries.first {
                        selectedThreadId = first.threadId
                    }
                }
            }
            .task {
                if !authViewModel.isDemoMode { readState.start() }
                viewModel.startThreadsListening(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                await viewModel.loadThreads(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                await viewModel.loadComposeClients(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                await viewModel.loadSmsQuickPresets(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                applyOpenThreadFromPush(drawerState.messagesOpenThreadId)
                if drawerState.messagesShouldOpenCompose {
                    applyMessagesComposePrefill(from: drawerState)
                    showingCompose = true
                }
            }
            .onDisappear {
                viewModel.stopThreadsListening()
                drawerState.suppressDrawerEdgeOpen = false
            }
            .navigationDestination(isPresented: $showMessagingSettings) {
                MessagesSettingsView(viewModel: messagingSettingsViewModel)
                    .environmentObject(authViewModel)
            }
        }
    }

    private func applyOpenThreadFromPush(_ threadId: String?) {
        let trimmed = (threadId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        showingCompose = false
        let draft = (drawerState.messagesComposeBody ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        pendingThreadComposerDraft = draft
        drawerState.messagesComposeBody = nil
        selectedThreadId = PhoneFormatting.smsThreadId(trimmed)
        drawerState.messagesOpenThreadId = nil
    }

    private func applyMessagesComposePrefill(from drawerState: DrawerState) {
        composePrefillPhone = drawerState.messagesComposePhone ?? ""
        composePrefillName = drawerState.messagesComposeClientName ?? ""
        composePrefillBookingRequestId = drawerState.messagesComposeBookingRequestId
        composePrefillMessage = drawerState.messagesComposeBody ?? ""
        drawerState.messagesComposePhone = nil
        drawerState.messagesComposeClientName = nil
        drawerState.messagesComposeBookingRequestId = nil
        drawerState.messagesComposeBody = nil
        drawerState.messagesShouldOpenCompose = false
    }

    private func resetComposePrefill() {
        composePrefillPhone = ""
        composePrefillName = ""
        composePrefillBookingRequestId = nil
        composePrefillMessage = ""
    }

    private var inboxIsSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var emptyInboxTitle: String {
        if inboxIsSearching { return "No matches" }
        switch channelFilter {
        case .instagram:
            return "No Instagram messages"
        case .texts:
            return visibleSummaries.contains(where: \.isInstagram) ? "No texts yet" : "No messages yet"
        case .all:
            return "No messages yet"
        }
    }

    private var emptyInboxMessage: String {
        if inboxIsSearching { return "No conversations match your search." }
        switch channelFilter {
        case .instagram:
            return "Clients message you first."
        case .texts, .all:
            return "Tap the compose button to text a client."
        }
    }

    private var emptyInboxOffersCompose: Bool {
        !inboxIsSearching && channelFilter != .instagram
    }

    private func startNewMessage() {
        resetComposePrefill()
        showingCompose = true
    }

    private var inboxBottomBar: some View {
        Group {
            if isSelecting {
                Button(role: .destructive) {
                    pendingDeleteIds = Array(selectedForDelete)
                    showDeleteConfirm = true
                } label: {
                    HStack {
                        if isDeleting { ProgressView() }
                        Text(selectedForDelete.isEmpty ? "Delete" : "Delete (\(selectedForDelete.count))")
                            .font(.body.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .disabled(selectedForDelete.isEmpty || isDeleting)
            } else {
                HStack(spacing: 10) {
                    AppSearchField(placeholder: "Search conversations...", text: $searchText)
                    Button(action: startNewMessage) {
                        Image(systemName: "square.and.pencil")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(AppDesign.brandDark))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("New message")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(AppDesign.background)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(AppDesign.chipBorder.opacity(0.9))
                .frame(height: 0.5)
        }
    }
}

private enum MessageInboxChannel: String, CaseIterable, Hashable {
    case all
    case texts
    case instagram

    var title: String {
        switch self {
        case .all: return "All"
        case .texts: return "Texts"
        case .instagram: return "Instagram"
        }
    }
}

extension MessagesView {
    /// Deleting talks to the server, so it's off in demo mode.
    var canDeleteConversations: Bool { !authViewModel.isDemoMode }

    private var navigationTitleText: String {
        guard selectedThreadId != nil, threadChrome.isSelecting else { return sectionTitle }
        let count = threadChrome.selectedIds.count
        return count == 0 ? "Select messages" : "\(count) selected"
    }

    /// Top bar "Delete conversation": Instagram hides it in Get Bookking; texts are deleted for good (with the usual warning).
    private func deleteOpenConversation(_ threadId: String) {
        let isInstagram = viewModel.summary(for: threadId)?.isInstagram == true
            || PhoneFormatting.isInstagramThreadId(threadId)
        if isInstagram {
            threadChrome.hideInstagramThreadRequest += 1
        } else {
            pendingDeleteIds = [threadId]
            showDeleteConfirm = true
        }
    }

    func toggleSelected(_ threadId: String) {
        if selectedForDelete.contains(threadId) {
            selectedForDelete.remove(threadId)
        } else {
            selectedForDelete.insert(threadId)
        }
    }
}

struct ThreadRow: View {
    let summary: SmsThreadSummary
    @ObservedObject var viewModel: MessagesViewModel
    var showsDivider: Bool = true
    var showsChannelLabel: Bool = true
    var isUnread: Bool = false

    private var displayName: String {
        viewModel.resolvedDisplayName(for: summary)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                AppAvatarView(
                    accountPhotoURL: nil,
                    displayNameFallback: displayName.hasPrefix("@") ? String(displayName.dropFirst()) : displayName,
                    size: 44
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(displayName)
                        .font(.subheadline.weight(isUnread ? .bold : .semibold))
                        .foregroundStyle(AppDesign.textPrimary)
                        .accessibilityLabel(isUnread ? "\(displayName), unread" : displayName)
                    if summary.isInstagram, showsChannelLabel {
                        Text("Instagram")
                            .font(.caption2)
                            .foregroundStyle(AppDesign.textSecondary)
                    }
                    if !summary.lastMessageBody.isEmpty {
                        Text(summary.lastMessageBody)
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.textSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
                if let lastAt = summary.lastMessageAt {
                    Text(lastAt, style: .time)
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .overlay(alignment: .leading) {
                if isUnread {
                    Circle()
                        .fill(AppDesign.brandWarm)
                        .frame(width: 8, height: 8)
                        .padding(.leading, 4)
                        .accessibilityHidden(true)
                }
            }

            if showsDivider {
                Divider()
                    .overlay(AppDesign.chipBorder.opacity(0.5))
                    .padding(.leading, 72)
            }
        }
    }
}

struct MessageThreadView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var sessionStore: TenantSessionStore
    @EnvironmentObject var appTour: AppTourCoordinator
    let threadId: String
    @ObservedObject var viewModel: MessagesViewModel
    var drawerState: DrawerState
    var initialComposerDraft: String = ""
    var onConsumedComposerDraft: () -> Void = {}
    @ObservedObject var chrome: MessageThreadChrome
    let onBack: () -> Void
    @State private var messages: [Message] = []
    @State private var newMessage = ""
    @State private var isLoading = false
    @State private var clientName = ""
    @State private var clientPhone = ""
    @State private var linkedBookingRequestId: String?
    @State private var showThreadError = false
    @State private var showClientProfile = false
    @StateObject private var clientsViewModel = ClientsViewModel()
    @Environment(\.scenePhase) private var scenePhase
    /// Instagram: the client message "Seen" was last sent for.
    @State private var seenSentFor: Date?
    @FocusState private var isComposerFocused: Bool
    @State private var mediaPreviewSelection: MessageMediaPreviewSelection?
    @State private var interactiveBackOffset: CGFloat = 0
    /// Bumped when composer tray / draft chrome collapses so the thread re-pins to the latest bubble.
    @State private var scrollToLatestRequest = 0
    /// Texting consent for this client; nil until loaded (or if it couldn't be checked).
    @State private var consentStatus: SmsConsentStatus?
    @State private var showResendConfirm = false
    @State private var isResendingConsent = false
    /// Instagram: "Delete conversation" hides it in Get Bookking.
    @State private var confirmDeleteThread = false
    /// Select mode: trash, forward, share.
    @State private var confirmHideSelected = false
    @State private var showForwardSheet = false
    @State private var showShareSheet = false
    /// The calendar that drops down under the header.
    @State private var showCalendar = false
    @State private var chatDeposit: ChatDepositRequest?
    @State private var chatBooking: BookingRequest?
    @StateObject private var scheduleViewModel = RequestsViewModel()
    @StateObject private var blockedTime = ShopBlockedTimeStore()

    private let interactiveBackEdgeWidth: CGFloat = 28
    private let interactiveBackDismissThreshold: CGFloat = 110

    private var calendarPanel: some View {
        ChatCalendarPanel(
            requestsViewModel: scheduleViewModel,
            blockedTime: blockedTime,
            canSwitchMember: authViewModel.teamAccess.canViewAllBookings
                && authViewModel.teamAccess.showsStaffAssignmentUI(rosterCount: scheduleViewModel.teamFilterRoster.count),
            onSendDeposit: (isInstagramThread && !instagramReplyOpen) || authViewModel.isDemoMode || sessionStore.tenantId == nil ? nil : { pick, allDayMinutes in
                isComposerFocused = false
                chatDeposit = ChatDepositRequest(start: pick.time ?? openingTime(on: pick.day), allDayMinutes: allDayMinutes)
            },
            depositNote: isInstagramThread ? "Instagram's reply window is closed, so a link can't be sent here." : nil,
            onOpenBooking: openBooking,
            onAddToMessage: { text in
                let draft = newMessage.trimmingCharacters(in: .whitespacesAndNewlines)
                newMessage = draft.isEmpty ? text : draft + "\n\n" + text
                showCalendar = false
            },
            onPickDay: { isComposerFocused = false }
        )
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
            let move = value.translation
            guard move.height < -50, abs(move.height) > abs(move.width) * 1.5 else { return }
            withAnimation(.easeOut(duration: 0.22)) { showCalendar = false }
        })
        // One shadow for the whole panel, not one per number.
        .compositingGroup()
        .shadow(color: Color.black.opacity(0.14), radius: 10, y: 6)
    }

    private func toggleCalendar() {
        withAnimation(.easeOut(duration: 0.22)) { showCalendar.toggle() }
        guard showCalendar else { return }
        Task { await loadCalendarData() }
    }

    /// Also run when the chat opens, so booked days are already there when the calendar is tapped.
    private func loadCalendarData() async {
        blockedTime.start(tenantId: sessionStore.tenantId, ownerUid: sessionStore.ownerUid)
        scheduleViewModel.sessionStore = sessionStore
        // Prices first, so the "due" tags are right when the bookings appear.
        if let tenantId = sessionStore.tenantId { await BookingBalance.loadServicePrices(tenantId: tenantId) }
        await scheduleViewModel.loadRequests(isDemoMode: authViewModel.isDemoMode, sessionStore: sessionStore)
    }

    private func openBooking(_ booking: BookingRequest) {
        isComposerFocused = false
        Task {
            chatBooking = await scheduleViewModel.enrichedBookingRequestWithClientContact(booking)
        }
    }

    /// Start time for an all-day pick.
    private func openingTime(on day: Date) -> Date {
        let info = ChatCalendarSlots.day(
            day,
            weekly: blockedTime.weeklyHours ?? .defaultOfficeHours,
            exceptions: blockedTime.hourExceptions,
            closed: false,
            blocked: [],
            busy: []
        )
        let open = info.hours?.open ?? 9 * 60
        return Calendar.current.date(bySettingHour: open / 60, minute: open % 60, second: 0, of: day) ?? day
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header: back, name, phone, profile
            HStack(spacing: 16) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 32, height: 36)
                        .contentShape(Rectangle())
                }
                Button {
                    openClientProfile()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(clientName)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(AppDesign.textPrimary)
                        if isInstagramThread {
                            Text("Instagram")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else if !clientPhone.isEmpty, clientPhone != clientName {
                            Text(clientPhone)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    toggleCalendar()
                } label: {
                    Image(systemName: showCalendar ? "calendar.circle.fill" : "calendar")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(AppDesign.textPrimary)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel(showCalendar ? "Hide calendar" : "Show calendar")
                Button {
                    openClientProfile()
                } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(AppDesign.textPrimary)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("Customer profile")
            }
            .padding()
            .background(AppDesign.cardBackground)
            .contentShape(Rectangle())
            .onTapGesture { isComposerFocused = false }

            Divider()

            // Messages
            ScrollViewReader { proxy in
                GeometryReader { geo in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(displayMessages, id: \.stableId) { message in
                                HStack(spacing: 10) {
                                    if chrome.isSelecting {
                                        MessageSelectCircle(isOn: message.id.map { chrome.selectedIds.contains($0) } ?? false)
                                            .opacity(message.id == nil ? 0 : 1)
                                    }
                                    MessageBubble(
                                        message: message,
                                        onOpenMedia: { urls, index in
                                            isComposerFocused = false
                                            mediaPreviewSelection = MessageMediaPreviewSelection(
                                                urls: urls,
                                                initialIndex: index
                                            )
                                        },
                                        seenAt: message.stableId == seenMessageId ? instagramSeenAt : nil,
                                        onSelect: canSelectMessages && message.id != nil ? {
                                            isComposerFocused = false
                                            chrome.start(with: message.id)
                                        } : nil,
                                        isInstagram: isInstagramThread,
                                        instagramChatLink: instagramChatLink
                                    )
                                    .allowsHitTesting(!chrome.isSelecting)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    guard chrome.isSelecting, let id = message.id else { return }
                                    chrome.toggle(id)
                                }
                                .accessibilityAddTraits(chrome.isSelecting ? .isButton : [])
                                .id(message.stableId)
                            }
                        }
                        .padding()
                        .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: geo.size.height) { oldHeight, newHeight in
                        // Tray / keyboard changed available height — re-pin to latest once layout settles.
                        guard abs(newHeight - oldHeight) > 1 else { return }
                        scrollThreadToLatest(proxy: proxy, delayMilliseconds: 280)
                    }
                }
                .onChange(of: messages.count) { _, _ in
                    scrollThreadToLatest(proxy: proxy, animated: true)
                }
                .onChange(of: isComposerFocused) { _, focused in
                    guard focused else { return }
                    scrollThreadToLatest(proxy: proxy, delayMilliseconds: 280)
                }
                .onChange(of: scrollToLatestRequest) { _, _ in
                    scrollThreadToLatest(proxy: proxy, delayMilliseconds: 280)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Floats over the messages: resizing the list under it loops the layout.
            .overlay(alignment: .top) {
                if showCalendar {
                    ViewThatFits(in: .vertical) {
                        calendarPanel
                        ScrollView { calendarPanel }
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .clipped()

            if chrome.isSelecting {
                MessageSelectionBar(
                    count: chrome.selectedIds.count,
                    canDelete: canSelectMessages,
                    canForward: !authViewModel.isDemoMode,
                    onDelete: { confirmHideSelected = true },
                    onForward: { showForwardSheet = true },
                    onShare: { showShareSheet = true }
                )
            } else {
            if isInstagramThread, !instagramReplyOpen {
                Text("Instagram only allows a reply within 24 hours of their last message.")
                    .font(.caption)
                    .foregroundStyle(AppDesign.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            } else if let status = consentStatus, !status.allowsSending {
                consentStatusLine(status)
            }

            MessageComposerBar(
                message: $newMessage,
                darkStyle: false,
                placeholder: composerPlaceholder,
                quickPresets: viewModel.smsQuickPresets,
                isSending: isLoading,
                canSend: composerAllowsSending,
                onSend: sendMessage,
                onSendPaymentRequest: sendPaymentRequest,
                onSendPhoto: sendPhoto,
                clientName: clientName,
                clientPhone: clientPhone,
                bookingRequestId: linkedBookingRequestId,
                drawerState: drawerState,
                isDemoMode: authViewModel.isDemoMode,
                fieldFocused: $isComposerFocused,
                onComposerChromeChanged: {
                    scrollToLatestRequest += 1
                },
                instagramThread: isInstagramThread,
                instagramHandle: instagramProfileHandle
            )
            .appTourAnchor(.messagesReply, isActive: appTour.isStepActive(.messagesReply))
            .disabled(!composerAllowsSending)
            .opacity(composerAllowsSending ? 1 : 0.45)
            }
        }
        .background(AppDesign.cardBackground)
        .offset(x: max(0, interactiveBackOffset))
        .shadow(color: interactiveBackOffset > 0 ? Color.black.opacity(0.12) : .clear, radius: 8, x: -4, y: 0)
        .overlay(alignment: .leading) {
            Color.clear
                .frame(width: interactiveBackEdgeWidth)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(interactiveBackGesture)
                .accessibilityHidden(true)
        }
        .fullScreenCover(item: $mediaPreviewSelection) { selection in
            BookingRequestMediaFullScreenPreview(
                urls: selection.urls,
                initialIndex: selection.initialIndex
            )
        }
        .task {
            if let summary = viewModel.summary(for: threadId) {
                clientPhone = summary.isInstagram
                    ? ""
                    : PhoneFormatting.displayUS(summary.clientPhoneForSend)
                clientName = viewModel.resolvedDisplayName(for: summary)
            }
            await sessionStore.loadBookingsIfNeeded(isDemoMode: authViewModel.isDemoMode)
            if !isInstagramThread {
                let phoneForLookup = clientPhone.isEmpty ? threadId : clientPhone
                linkedBookingRequestId = BookingRequestPaymentLookup.bookingRequestId(
                    forClientPhone: phoneForLookup,
                    in: sessionStore.bookingRequests
                )
            }
            await clientsViewModel.loadClients(
                isDemoMode: authViewModel.isDemoMode,
                sessionStore: sessionStore
            )
            await viewModel.loadComposeClients(
                isDemoMode: authViewModel.isDemoMode,
                sessionStore: sessionStore
            )
            refreshClientDisplayName()
            await loadMessages()
            markThreadRead()
            if isInstagramThread, !authViewModel.isDemoMode {
                InstagramInboxAPI.repairMedia(threadId: threadId)
            }
            await refreshConsentStatus()
            await viewModel.loadSmsQuickPresets(isDemoMode: authViewModel.isDemoMode)
        }
        .onChange(of: messages.count) { _, _ in
            // A YES / STOP reply or a new opt-in text arrives as a message; re-check.
            Task { await refreshConsentStatus() }
        }
        .onChange(of: viewModel.threadSummaries) { _, _ in
            refreshClientDisplayName()
            // A new message while the conversation is open is read right away.
            markThreadRead()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { markThreadRead() }
        }
        .onChange(of: viewModel.lastError) { _, err in
            showThreadError = err != nil
        }
        .alert("Delete this conversation?", isPresented: $confirmDeleteThread) {
            Button("Cancel", role: .cancel) {}
            Button("Delete") { hideInstagramThread() }
        } message: {
            Text("Removed from Get Bookking. It stays in Instagram, and a new message from them brings it back.")
        }
        .alert(selectedVisibleMessages.count == 1 ? "Delete 1 message?" : "Delete \(selectedVisibleMessages.count) messages?", isPresented: $confirmHideSelected) {
            Button("Cancel", role: .cancel) {}
            Button("Delete") { hideSelectedMessages() }
        } message: {
            Text(isInstagramThread
                 ? "Removed from Get Bookking. Messages stay in Instagram."
                 : "Removed from Get Bookking. Your client still has them.")
        }
        .sheet(isPresented: $showForwardSheet) {
            ForwardMessagesSheet(
                messages: selectedVisibleMessages,
                sourceThreadId: threadId,
                threads: viewModel.threadSummaries,
                onSent: { chrome.reset() }
            )
        }
        .sheet(isPresented: $showShareSheet) {
            MessageShareLoader(messages: selectedVisibleMessages)
        }
        .onChange(of: chrome.hideInstagramThreadRequest) { _, _ in
            confirmDeleteThread = true
        }
        .alert("Resend opt-in text?", isPresented: $showResendConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Send") { resendConsentPrompt() }
        } message: {
            Text("This sends \"Reply YES to get appointment updates by text\" to \(clientPhone.isEmpty ? clientName : clientPhone) again. You can do this once every 24 hours.")
        }
        .alert("Could not send", isPresented: $showThreadError) {
            Button("OK", role: .cancel) { viewModel.lastError = nil }
        } message: {
            Text(viewModel.lastError ?? "")
        }
        .task(id: sessionStore.tenantId) { await loadCalendarData() }
        .onAppear {
            startListening()
            applyPendingComposerDraftIfNeeded()
        }
        .onChange(of: initialComposerDraft) { _, _ in
            applyPendingComposerDraftIfNeeded()
        }
        .onDisappear {
            viewModel.stopListeningToMessages(threadId: threadId)
        }
        .sheet(item: $chatBooking, onDismiss: {
            Task { await scheduleViewModel.refreshRequests(sessionStore: sessionStore) }
        }) { booking in
            BookingRequestDetailView(
                request: booking,
                viewModel: scheduleViewModel,
                drawerState: drawerState,
                teamAccess: authViewModel.teamAccess
            )
            .environmentObject(authViewModel)
            .environmentObject(sessionStore)
        }
        .sheet(item: $chatDeposit, onDismiss: {
            Task { await scheduleViewModel.refreshRequests(sessionStore: sessionStore) }
        }) { deposit in
            StaffScheduleClientAppointmentSheet(
                client: clientsViewModel.resolveClient(name: clientName, phone: isInstagramThread ? "" : (clientPhone.isEmpty ? threadId : clientPhone)),
                prefillInstagram: instagramProfileHandle,
                initialDate: deposit.start,
                initialTime: deposit.start,
                allDayMinutes: deposit.allDayMinutes,
                viewModel: scheduleViewModel,
                canPickArtist: authViewModel.teamAccess.canViewAllBookings
                    && authViewModel.teamAccess.showsStaffAssignmentUI(rosterCount: scheduleViewModel.teamFilterRoster.count),
                requiresDeposit: true,
                depositAmount: authViewModel.teamAccess.depositAmount ?? scheduleViewModel.workflowDepositAmount,
                studioCanSendSms: authViewModel.teamAccess.canSendClientSms,
                sendDepositInChat: isInstagramThread ? { cents, url in
                    sendPaymentRequest(kind: .deposit, amountCents: cents, url: url)
                } : nil,
                onConfirmed: {
                    showCalendar = false
                    sessionStore.invalidateBookings()
                }
            )
        }
        .sheet(isPresented: $showClientProfile, onDismiss: {
            Task {
                await clientsViewModel.refreshClients(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                await viewModel.loadComposeClients(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                refreshClientDisplayName()
            }
        }) {
            NavigationStack {
                ClientProfileView(
                    client: clientsViewModel.resolveClient(
                        name: clientName,
                        phone: isInstagramThread ? "" : (clientPhone.isEmpty ? threadId : clientPhone)
                    ),
                    clientsViewModel: clientsViewModel,
                    drawerState: drawerState,
                    instagramUsername: instagramProfileHandle,
                    instagramThreadId: isInstagramThread ? threadId : nil
                )
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { showClientProfile = false }
                    }
                }
            }
            .environmentObject(authViewModel)
            .environmentObject(sessionStore)
        }
    }

    private var isInstagramThread: Bool {
        viewModel.summary(for: threadId)?.isInstagram == true
            || PhoneFormatting.isInstagramThreadId(threadId)
    }

    /// Messages minus ones removed with "Delete from Get Bookking".
    private var visibleMessages: [Message] {
        messages.filter { !$0.hiddenFromInbox }
    }

    /// Photos the client sent back to back (Instagram sends each as its own message) show as one
    /// swipeable bubble. Not while selecting, so each message can still be picked on its own.
    private var displayMessages: [Message] {
        let list = visibleMessages
        guard isInstagramThread, !chrome.isSelecting else { return list }
        var out: [Message] = []
        for message in list {
            if let last = out.last, Self.photosJoin(last, message) {
                var joined = message
                joined.mediaUrls = last.mediaUrls + message.mediaUrls
                joined.mediaKinds = Self.kinds(of: last) + Self.kinds(of: message)
                out[out.count - 1] = joined
            } else {
                out.append(message)
            }
        }
        return out
    }

    private static func kinds(of message: Message) -> [String] {
        message.mediaUrls.enumerated().map { index, raw in
            index < message.mediaKinds.count ? message.mediaKinds[index] : InstagramMediaGroup.guessKind(raw)
        }
    }

    /// Only plain photos/videos (no words, no shared post, no voice message), same sender, within a minute.
    private static func photosJoin(_ a: Message, _ b: Message) -> Bool {
        func plainMedia(_ m: Message) -> Bool {
            !m.igUnsent && m.igShare == nil && m.paymentKind == nil && !m.mediaUrls.isEmpty
                && m.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !kinds(of: m).contains("audio")
        }
        return a.sender == b.sender && plainMedia(a) && plainMedia(b)
            && abs(b.createdAt.timeIntervalSince(a.createdAt)) <= 60
    }

    /// "Open in Instagram" for a photo that won't load: this client's chat in the Instagram app.
    private var instagramChatLink: URL? {
        guard isInstagramThread else { return nil }
        let handle = (viewModel.summary(for: threadId)?.igUsername ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "@ ").union(.whitespacesAndNewlines))
        if !handle.isEmpty, let url = URL(string: "https://ig.me/m/\(handle)") { return url }
        return URL(string: "https://www.instagram.com/direct/inbox/")
    }

    private var canSelectMessages: Bool {
        !authViewModel.isDemoMode
    }

    /// Selected messages, oldest first.
    private var selectedVisibleMessages: [Message] {
        visibleMessages.filter { message in message.id.map { chrome.selectedIds.contains($0) } ?? false }
    }

    private var instagramSeenAt: Date? {
        guard isInstagramThread else { return nil }
        return viewModel.summary(for: threadId)?.igClientSeenAt
    }

    /// "Seen" goes under the shop's latest message, once the client has read it.
    private var seenMessageId: String? {
        guard let seenAt = instagramSeenAt,
              let last = visibleMessages.last(where: { $0.sender == .admin && !$0.igUnsent }) else { return nil }
        return seenAt.addingTimeInterval(5) >= last.createdAt ? last.stableId : nil
    }

    private func hideInstagramThread() {
        Task {
            do {
                try await InstagramInboxAPI.hide(threadId: threadId)
                chrome.reset()
                onBack()
            } catch {
                viewModel.lastError = error.localizedDescription
            }
        }
    }

    private func hideSelectedMessages() {
        let ids = selectedVisibleMessages.compactMap(\.id)
        guard !ids.isEmpty else { return }
        Task {
            do {
                try await MessageSelectionAPI.hide(threadId: threadId, messageIds: ids)
                for id in ids {
                    if let index = messages.firstIndex(where: { $0.id == id }) {
                        messages[index].hiddenFromInbox = true
                    }
                }
                chrome.reset()
            } catch {
                viewModel.lastError = error.localizedDescription
            }
        }
    }

    /// Username without @, used to open the Instagram conversation.
    private var instagramProfileHandle: String? {
        guard isInstagramThread else { return nil }
        if let raw = viewModel.summary(for: threadId)?.igUsername {
            let handle = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
            if !handle.isEmpty { return handle }
        }
        let name = clientName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.hasPrefix("@") else { return nil }
        let handle = String(name.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        return handle.isEmpty ? nil : handle
    }

    /// Missing window still allows a try; the server rejects a late reply.
    private var instagramReplyOpen: Bool {
        guard isInstagramThread else { return true }
        guard let expires = viewModel.summary(for: threadId)?.igWindowExpiresAt else { return true }
        return expires > Date()
    }

    private var composerPlaceholder: String {
        if isInstagramThread, !instagramReplyOpen {
            return "Reply window closed"
        }
        return composerAllowsSending ? "Type a message..." : "Texting is off for this client"
    }

    /// Unknown status (still loading or couldn't check) never blocks; the server still enforces consent.
    private var composerAllowsSending: Bool {
        if isInstagramThread { return instagramReplyOpen }
        guard let status = consentStatus else { return true }
        return status.allowsSending
    }

    @ViewBuilder
    private func consentStatusLine(_ status: SmsConsentStatus) -> some View {
        HStack(spacing: 8) {
            Image(systemName: status.state == .optedOut ? "nosign" : "hourglass")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppDesign.textSecondary)
            Text(consentStatusText(status))
                .font(.caption)
                .foregroundStyle(AppDesign.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if status.state == .waiting {
                if status.canResendNow {
                    Button {
                        isComposerFocused = false
                        showResendConfirm = true
                    } label: {
                        if isResendingConsent {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Resend")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppDesign.brandWarm)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isResendingConsent)
                } else {
                    Text("Sent · try again tomorrow")
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary.opacity(0.7))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppDesign.searchBackground)
    }

    private func consentStatusText(_ status: SmsConsentStatus) -> String {
        switch status.state {
        case .optedIn:
            return ""
        case .waiting:
            return "Waiting for client to reply YES"
        case .optedOut:
            return "Client opted out (replied STOP). They can text YES or START to opt back in."
        case .needsOptIn:
            return "Client must text you first, or opt in when booking."
        }
    }

    private func refreshConsentStatus() async {
        if authViewModel.isDemoMode || isInstagramThread { return }
        guard let status = await viewModel.loadSmsConsentStatus(threadId: threadId) else { return }
        await MainActor.run { consentStatus = status }
    }

    private func resendConsentPrompt() {
        guard !isResendingConsent else { return }
        isResendingConsent = true
        Task {
            _ = await viewModel.resendSmsConsentPrompt(threadId: threadId)
            await refreshConsentStatus()
            await MainActor.run { isResendingConsent = false }
        }
    }

    private var interactiveBackGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                let dx = value.translation.width
                let dy = abs(value.translation.height)
                guard dx > 0, dx > dy * 0.6 else { return }
                if isComposerFocused {
                    isComposerFocused = false
                }
                interactiveBackOffset = dx
            }
            .onEnded { value in
                let shouldGoBack =
                    value.translation.width > interactiveBackDismissThreshold
                    || value.predictedEndTranslation.width > interactiveBackDismissThreshold * 1.6
                if shouldGoBack {
                    onBack()
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                        interactiveBackOffset = 0
                    }
                }
            }
    }

    private func applyPendingComposerDraftIfNeeded() {
        let draft = initialComposerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.isEmpty else { return }
        newMessage = draft
        isComposerFocused = true
        onConsumedComposerDraft()
    }

    private func scrollThreadToLatest(
        proxy: ScrollViewProxy,
        animated: Bool = true,
        delayMilliseconds: Int = 0
    ) {
        guard let lastId = messages.last?.stableId else { return }
        Task { @MainActor in
            if delayMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(delayMilliseconds))
            }
            if animated {
                withAnimation(.easeOut(duration: 0.22)) {
                    proxy.scrollTo(lastId, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(lastId, anchor: .bottom)
            }
        }
    }

    private func openClientProfile() {
        isComposerFocused = false
        showClientProfile = true
    }

    /// Clears the unread dot and, on Instagram, lets the client see "Seen". Only while the app is on screen.
    private func markThreadRead() {
        guard scenePhase == .active, !authViewModel.isDemoMode,
              let summary = viewModel.summary(for: threadId) else { return }
        MessageReadState.shared.markRead(summary)
        if isInstagramThread, let inbound = summary.lastInboundAt, seenSentFor.map({ inbound > $0 }) ?? true {
            seenSentFor = inbound
            InstagramInboxAPI.markSeen(threadId: threadId)
        }
    }

    private func refreshClientDisplayName() {
        if isInstagramThread {
            clientPhone = ""
            clientName = viewModel.summary(for: threadId)?.clientName
                ?? messages.first?.clientName
                ?? (clientName.isEmpty ? "Instagram" : clientName)
            return
        }
        let phone = clientPhone.isEmpty
            ? (viewModel.summary(for: threadId)?.clientPhoneForSend ?? threadId)
            : clientPhone
        if clientPhone.isEmpty {
            clientPhone = PhoneFormatting.displayUS(phone)
        }
        let stored = viewModel.summary(for: threadId)?.clientName
            ?? messages.first?.clientName
            ?? clientName
        clientName = ClientsViewModel.displayName(
            stored: stored,
            phone: phone,
            clients: clientsViewModel.clients.isEmpty
                ? viewModel.composeClients
                : clientsViewModel.clients
        )
    }

    private func loadMessages() async {
        messages = await viewModel.loadMessages(
            for: threadId,
            isDemoMode: authViewModel.isDemoMode,
            sessionStore: sessionStore
        )
        if clientPhone.isEmpty, let first = messages.first, !isInstagramThread {
            clientPhone = PhoneFormatting.displayUS(first.clientId)
        }
        refreshClientDisplayName()
    }

    private func startListening() {
        if authViewModel.isDemoMode, sessionStore.isDemoSession { return }
        viewModel.listenToMessages(threadId: threadId) { newMessages in
            messages = newMessages
        }
    }

    private func sendMessage() {
        let body = newMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        // Instagram replies appear right away as "Sending…" and the box clears, so there's no wait;
        // if it fails the words go back in the box with the error.
        let instant = isInstagramThread && !authViewModel.isDemoMode
        if instant {
            newMessage = ""
        } else {
            isLoading = true
        }
        Task {
            let summary = viewModel.summary(for: threadId)
            let ok = await viewModel.sendMessage(
                threadId: threadId,
                content: body,
                clientName: clientName,
                clientId: summary?.clientPhoneForSend,
                isDemoMode: authViewModel.isDemoMode,
                sessionStore: sessionStore
            )
            await MainActor.run {
                if ok {
                    newMessage = ""
                    isComposerFocused = false
                } else if instant, newMessage.isEmpty {
                    newMessage = body
                }
                if !instant { isLoading = false }
            }
        }
    }

    private func sendPaymentRequest(kind: MessagePaymentSheetKind, amountCents: Int, url: String) {
        isLoading = true
        Task {
            let summary = viewModel.summary(for: threadId)
            let ok = await viewModel.sendMessage(
                threadId: threadId,
                content: "",
                clientName: clientName,
                clientId: summary?.clientPhoneForSend,
                paymentKind: kind.paymentKind,
                amountCents: amountCents,
                paymentUrl: url,
                isDemoMode: authViewModel.isDemoMode,
                sessionStore: sessionStore
            )
            await MainActor.run {
                if ok {
                    isComposerFocused = false
                }
                isLoading = false
            }
        }
    }

    private func sendPhoto(_ imageDataList: [Data], caption: String) {
        isLoading = true
        Task {
            let summary = viewModel.summary(for: threadId)
            let ok = await viewModel.sendPhotoMessage(
                threadId: threadId,
                imageDataList: imageDataList,
                caption: caption,
                clientName: clientName,
                clientId: summary?.clientPhoneForSend,
                isDemoMode: authViewModel.isDemoMode,
                sessionStore: sessionStore
            )
            await MainActor.run {
                if ok {
                    isComposerFocused = false
                }
                isLoading = false
            }
        }
    }
}

struct MessageBubble: View {
    let message: Message
    var onOpenMedia: (([URL], Int) -> Void)? = nil
    /// Instagram: when set, this bubble shows "Seen 2:14 PM" instead of its time.
    var seenAt: Date? = nil
    /// Press-and-hold "Select" (starts Select mode with this message).
    var onSelect: (() -> Void)? = nil
    /// Instagram conversation: videos/reels play, stories get a label.
    var isInstagram: Bool = false
    /// Instagram: "Open in Instagram" when a photo won't load.
    var instagramChatLink: URL? = nil

    private var isAdmin: Bool { message.sender == .admin }

    var body: some View {
        HStack {
            if isAdmin {
                Spacer()
            }
            VStack(alignment: isAdmin ? .trailing : .leading, spacing: 4) {
                if message.igUnsent {
                    InstagramUnsentBubble()
                        .contextMenu { messageMenu }
                } else if message.isPaymentRequest {
                    MessagePaymentBubble(message: message, isAdmin: isAdmin)
                } else {
                    VStack(alignment: isAdmin ? .trailing : .leading, spacing: 8) {
                        // Instagram media, and texts with a video, use the player tiles.
                        if (isInstagram && (message.hasMedia || message.igShare != nil))
                            || (message.hasMedia && message.mediaKinds.contains("video")) {
                            InstagramMediaGroup(
                                message: message,
                                isAdmin: isAdmin,
                                onOpenPhotos: onOpenMedia,
                                chatLink: instagramChatLink
                            )
                        } else if message.hasMedia {
                            MessageMediaBubble(
                                urls: message.mediaUrls,
                                isAdmin: isAdmin,
                                onOpen: onOpenMedia
                            )
                        }
                        let text = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !message.content.isEmpty {
                            MessageBubbleText(
                                content: text.isEmpty ? " " : message.content,
                                isAdmin: isAdmin
                            )
                                .opacity(message.isPending ? 0.55 : 1)
                                .padding()
                                .background(isAdmin ? AppDesign.messageSentBackground : AppDesign.searchBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                    .contextMenu { messageMenu }
                }
                if let seenAt {
                    Text("Seen \(seenAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                } else if message.isPending {
                    Text("Sending…")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                } else {
                    Text(message.createdAt, style: .time)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                if message.deliveryFailed {
                    Label("Not delivered", systemImage: "exclamationmark.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.red)
                }
            }
            if message.sender == .client {
                Spacer()
            }
        }
    }

    @ViewBuilder
    private var messageMenu: some View {
        if let onSelect {
            if !message.content.isEmpty {
                Button {
                    UIPasteboard.general.string = message.content
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
            }
            Button(action: onSelect) {
                Label("Select", systemImage: "checkmark.circle")
            }
        }
    }
}

private struct MessageMediaBubble: View {
    let urls: [String]
    let isAdmin: Bool
    var onOpen: (([URL], Int) -> Void)? = nil

    private var resolvedURLs: [URL] {
        urls.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return URL(string: trimmed)
        }
    }

    var body: some View {
        VStack(alignment: isAdmin ? .trailing : .leading, spacing: 6) {
            ForEach(Array(resolvedURLs.enumerated()), id: \.offset) { index, url in
                Button {
                    onOpen?(resolvedURLs, index)
                } label: {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                                .frame(width: 220, height: 280)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        case .failure:
                            mediaPlaceholder(systemName: "photo")
                        case .empty:
                            ProgressView()
                                .frame(width: 220, height: 160)
                                .background(isAdmin ? AppDesign.messageSentBackground : AppDesign.searchBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        @unknown default:
                            mediaPlaceholder(systemName: "photo")
                        }
                    }
                    .frame(width: 220, height: 280)
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View photo")
            }
        }
    }

    private func mediaPlaceholder(systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.title2)
            .foregroundStyle(isAdmin ? Color.white.opacity(0.8) : AppDesign.textSecondary)
            .frame(width: 220, height: 160)
            .background(isAdmin ? AppDesign.messageSentBackground : AppDesign.searchBackground)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct MessageMediaPreviewSelection: Identifiable {
    let id: String
    let urls: [URL]
    let initialIndex: Int

    init(urls: [URL], initialIndex: Int) {
        self.urls = urls
        self.initialIndex = max(0, min(initialIndex, max(urls.count - 1, 0)))
        let joined = urls.map(\.absoluteString).joined(separator: "|")
        self.id = "\(joined)#\(self.initialIndex)"
    }
}

/// Apple Cash–style amount card for deposit / payment link messages.
private struct MessagePaymentBubble: View {
    let message: Message
    let isAdmin: Bool

    private var payURL: URL? {
        guard let raw = message.paymentUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "creditcard.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text(message.paymentKind?.title ?? "Payment")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(isAdmin ? Color.white.opacity(0.9) : AppDesign.textSecondary)

            Text(message.formattedPaymentAmount ?? "$0.00")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(isAdmin ? Color.white : AppDesign.textPrimary)
                .monospacedDigit()

            if let url = payURL {
                Link(destination: url) {
                    Text("Pay")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(isAdmin ? Color.white.opacity(0.22) : AppDesign.accentBlue)
                        .foregroundStyle(isAdmin ? Color.white : Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .padding(16)
        .frame(minWidth: 168, maxWidth: 260, alignment: .leading)
        .background(isAdmin ? AppDesign.messageSentBackground : AppDesign.searchBackground)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Plain text plus tappable, underlined URLs (payment links, booking links, etc.).
private struct MessageBubbleText: View {
    let content: String
    let isAdmin: Bool

    var body: some View {
        Text(attributedContent)
            .font(.body)
            .tint(isAdmin ? Color.white.opacity(0.95) : AppDesign.linkAccent)
    }

    private var attributedContent: AttributedString {
        var result = AttributedString(content)
        let textColor: Color = isAdmin ? .white : AppDesign.textPrimary
        let linkColor: Color = isAdmin ? Color.white.opacity(0.95) : AppDesign.linkAccent
        result.foregroundColor = textColor

        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return result
        }
        let fullRange = NSRange(content.startIndex..<content.endIndex, in: content)
        for match in detector.matches(in: content, options: [], range: fullRange) {
            guard let url = match.url,
                  let stringRange = Range(match.range, in: content),
                  let attrRange = Range(stringRange, in: result) else { continue }
            result[attrRange].link = url
            result[attrRange].underlineStyle = .single
            result[attrRange].foregroundColor = linkColor
        }
        return result
    }
}

struct ComposeMessageView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var sessionStore: TenantSessionStore
    @ObservedObject var viewModel: MessagesViewModel
    var drawerState: DrawerState
    var prefillPhone: String = ""
    var prefillClientName: String = ""
    var prefillBookingRequestId: String?
    var prefillMessage: String = ""
    var onSent: ((String) -> Void)?
    @Environment(\.dismiss) var dismiss
    @State private var showSendError = false
    @State private var clientPhone = ""
    @State private var linkedBookingRequestId: String?
    @State private var message = ""
    @State private var selectedClientName = ""
    @State private var showingClientPicker = false
    @State private var pickerSearchText = ""
    @FocusState private var toFieldFocused: Bool
    @FocusState private var messageFieldFocused: Bool

    var body: some View {
        ZStack {
            Color(red: 0.08, green: 0.09, blue: 0.12).ignoresSafeArea()
            VStack(spacing: 14) {
                ZStack {
                    Text("New Message")
                        .font(.system(size: 33, weight: .bold))
                        .foregroundColor(.white)
                    HStack {
                        Spacer()
                        Button(action: { dismiss() }) {
                            Image(systemName: "xmark")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundColor(.white.opacity(0.85))
                                .frame(width: 46, height: 46)
                                .background(Color.white.opacity(0.08))
                                .clipShape(Circle())
                        }
                    }
                }
                .padding(.top, 12)
                .padding(.horizontal, 18)

                HStack(spacing: 10) {
                    Text("To:")
                        .foregroundColor(.white.opacity(0.6))
                    TextField(
                        "",
                        text: Binding(
                            get: { clientPhone },
                            set: { newValue in
                                selectedClientName = ""
                                let hasLetters = newValue.rangeOfCharacter(from: .letters) != nil
                                if hasLetters {
                                    clientPhone = newValue
                                } else {
                                    clientPhone = PhoneFormatting.formatAsYouType(newValue)
                                }
                            }
                        )
                    )
                        .focused($toFieldFocused)
                        .keyboardType(.default)
                        .textInputAutocapitalization(.never)
                        .foregroundColor(.white)
                    Button(action: {
                        showingClientPicker = true
                    }) {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white.opacity(0.9))
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.1))
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.white.opacity(0.12), lineWidth: 1))
                .padding(.horizontal, 18)

                if !suggestionClients.isEmpty && toFieldFocused {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(suggestionClients.enumerated()), id: \.offset) { index, client in
                                Button(action: {
                                    clientPhone = PhoneFormatting.displayUS(client.phone ?? "")
                                    selectedClientName = client.name
                                    toFieldFocused = false
                                    messageFieldFocused = true
                                }) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(client.name)
                                                .foregroundColor(.white)
                                                .font(.system(size: 16, weight: .medium))
                                            Text(PhoneFormatting.displayUS(client.phone ?? ""))
                                                .foregroundColor(.white.opacity(0.65))
                                                .font(.system(size: 13))
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                }
                                .buttonStyle(.plain)
                                if index < suggestionClients.count - 1 {
                                    Divider().background(Color.white.opacity(0.08))
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 210)
                    .background(Color.white.opacity(0.03))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    )
                    .padding(.horizontal, 18)
                }

                Spacer()
                    .contentShape(Rectangle())
                    .onTapGesture { messageFieldFocused = false }

                MessageComposerBar(
                    message: $message,
                    darkStyle: true,
                    placeholder: "iMessage",
                    quickPresets: viewModel.smsQuickPresets,
                    isSending: viewModel.isSending,
                    canSend: recipientPhoneForSend != nil,
                    onSend: sendMessage,
                    onSendPaymentRequest: sendPaymentRequest,
                    onSendPhoto: sendPhoto,
                    clientName: selectedClientName,
                    clientPhone: clientPhone,
                    bookingRequestId: linkedBookingRequestId,
                    drawerState: drawerState,
                    isDemoMode: authViewModel.isDemoMode,
                    fieldFocused: $messageFieldFocused
                )
            }
        }.onAppear {
            if clientPhone.isEmpty, !prefillPhone.isEmpty {
                clientPhone = PhoneFormatting.displayUS(prefillPhone)
            }
            if selectedClientName.isEmpty, !prefillClientName.isEmpty {
                selectedClientName = prefillClientName
            }
            linkedBookingRequestId = prefillBookingRequestId
            if message.isEmpty, !prefillMessage.isEmpty {
                message = prefillMessage
            }
            Task {
                await sessionStore.loadBookingsIfNeeded(isDemoMode: authViewModel.isDemoMode)
                if linkedBookingRequestId == nil {
                    linkedBookingRequestId = BookingRequestPaymentLookup.bookingRequestId(
                        forClientPhone: clientPhone,
                        in: sessionStore.bookingRequests
                    )
                }
                await viewModel.loadComposeClients(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                await viewModel.loadSmsQuickPresets(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
            }
            if !prefillMessage.isEmpty {
                toFieldFocused = true
            } else if clientPhone.isEmpty {
                toFieldFocused = true
            } else {
                messageFieldFocused = true
            }
        }
        .onChange(of: clientPhone) { _, _ in
            guard prefillBookingRequestId == nil else { return }
            linkedBookingRequestId = BookingRequestPaymentLookup.bookingRequestId(
                forClientPhone: clientPhone,
                in: sessionStore.bookingRequests
            )
        }
        .onChange(of: viewModel.lastError) { _, err in
            showSendError = err != nil
        }
        .alert("Could not send", isPresented: $showSendError) {
            Button("OK", role: .cancel) { viewModel.lastError = nil }
        } message: {
            Text(viewModel.lastError ?? "")
        }
        .sheet(isPresented: $showingClientPicker) {
            ComposeClientPickerSheet(
                clients: viewModel.composeClients,
                searchText: $pickerSearchText,
                onPick: { client in
                    clientPhone = PhoneFormatting.displayUS(client.phone ?? "")
                    selectedClientName = client.name
                    toFieldFocused = false
                    messageFieldFocused = true
                    showingClientPicker = false
                }
            )
        }
    }

    private var filteredClients: [Client] {
        let query = clientPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return viewModel.composeClients }
        let qLower = query.lowercased()
        let qDigits = PhoneFormatting.digits(from: query)
        return viewModel.composeClients.filter { client in
            let nameMatch = client.name.lowercased().contains(qLower)
            let phoneDigits = PhoneFormatting.digits(from: client.phone ?? "")
            let phoneMatch = !qDigits.isEmpty && phoneDigits.contains(qDigits)
            return nameMatch || phoneMatch
        }
    }

    private var suggestionClients: [Client] {
        Array(filteredClients.prefix(6))
    }

    private var recipientPhoneForSend: String? {
        PhoneFormatting.e164US(clientPhone)
    }

    private func sendMessage() {
        guard let e164Phone = recipientPhoneForSend else { return }
        let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMessage.isEmpty else { return }
        var name = selectedClientName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            if let match = viewModel.composeClients.first(where: {
                PhoneFormatting.digits(from: $0.phone ?? "") == PhoneFormatting.digits(from: e164Phone)
            }) {
                name = match.name
            }
        }
        Task {
            let memberLine: String? = {
                let access = authViewModel.teamAccess
                guard access.usesOwnSms else { return nil }
                let phone = access.memberSmsPhoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
                return phone.isEmpty ? nil : phone
            }()
            let ok = await viewModel.sendMessage(
                threadId: e164Phone,
                content: trimmedMessage,
                clientName: name.isEmpty ? nil : name,
                clientId: e164Phone,
                isDemoMode: authViewModel.isDemoMode,
                sessionStore: sessionStore,
                memberLinePhone: memberLine
            )
            if ok {
                let openId: String = {
                    if let memberLine,
                       let scoped = PhoneFormatting.lineScopedThreadId(linePhone: memberLine, clientPhone: e164Phone) {
                        return scoped
                    }
                    return e164Phone
                }()
                onSent?(openId)
                dismiss()
            }
        }
    }

    private func sendPaymentRequest(kind: MessagePaymentSheetKind, amountCents: Int, url: String) {
        guard let e164Phone = recipientPhoneForSend else {
            viewModel.lastError = "Enter a valid phone number."
            return
        }
        var name = selectedClientName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            if let match = viewModel.composeClients.first(where: {
                PhoneFormatting.digits(from: $0.phone ?? "") == PhoneFormatting.digits(from: e164Phone)
            }) {
                name = match.name
            }
        }
        Task {
            let memberLine: String? = {
                let access = authViewModel.teamAccess
                guard access.usesOwnSms else { return nil }
                let phone = access.memberSmsPhoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
                return phone.isEmpty ? nil : phone
            }()
            let ok = await viewModel.sendMessage(
                threadId: e164Phone,
                content: "",
                clientName: name.isEmpty ? nil : name,
                clientId: e164Phone,
                paymentKind: kind.paymentKind,
                amountCents: amountCents,
                paymentUrl: url,
                isDemoMode: authViewModel.isDemoMode,
                sessionStore: sessionStore,
                memberLinePhone: memberLine
            )
            if ok {
                let openId: String = {
                    if let memberLine,
                       let scoped = PhoneFormatting.lineScopedThreadId(linePhone: memberLine, clientPhone: e164Phone) {
                        return scoped
                    }
                    return e164Phone
                }()
                onSent?(openId)
                dismiss()
            }
        }
    }

    private func sendPhoto(_ imageDataList: [Data], caption: String) {
        guard let e164Phone = recipientPhoneForSend else {
            viewModel.lastError = "Enter a valid phone number."
            return
        }
        var name = selectedClientName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            if let match = viewModel.composeClients.first(where: {
                PhoneFormatting.digits(from: $0.phone ?? "") == PhoneFormatting.digits(from: e164Phone)
            }) {
                name = match.name
            }
        }
        Task {
            let memberLine: String? = {
                let access = authViewModel.teamAccess
                guard access.usesOwnSms else { return nil }
                let phone = access.memberSmsPhoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
                return phone.isEmpty ? nil : phone
            }()
            let ok = await viewModel.sendPhotoMessage(
                threadId: e164Phone,
                imageDataList: imageDataList,
                caption: caption,
                clientName: name.isEmpty ? nil : name,
                clientId: e164Phone,
                isDemoMode: authViewModel.isDemoMode,
                sessionStore: sessionStore,
                memberLinePhone: memberLine
            )
            if ok {
                let openId: String = {
                    if let memberLine,
                       let scoped = PhoneFormatting.lineScopedThreadId(linePhone: memberLine, clientPhone: e164Phone) {
                        return scoped
                    }
                    return e164Phone
                }()
                onSent?(openId)
                dismiss()
            }
        }
    }
}

private struct ComposeClientPickerSheet: View {
    let clients: [Client]
    @Binding var searchText: String
    let onPick: (Client) -> Void
    @Environment(\.dismiss) private var dismiss

    private var filtered: [Client] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return clients }
        let qLower = query.lowercased()
        let qDigits = PhoneFormatting.digits(from: query)
        return clients.filter { client in
            let nameMatch = client.name.lowercased().contains(qLower)
            let phoneDigits = PhoneFormatting.digits(from: client.phone ?? "")
            let phoneMatch = !qDigits.isEmpty && phoneDigits.contains(qDigits)
            return nameMatch || phoneMatch
        }
    }

    var body: some View {
        NavigationView {
            List {
                ForEach(Array(filtered.enumerated()), id: \.offset) { _, client in
                    Button(action: {
                        onPick(client)
                        dismiss()
                    }) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(client.name)
                                    .foregroundColor(.primary)
                                Text(PhoneFormatting.displayUS(client.phone ?? ""))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .appListSurface()
            .searchable(text: $searchText, prompt: "Search name or number")
            .navigationTitle("Choose Recipient")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

