import SwiftUI
import UIKit
import FirebaseAuth

private enum ClientScheduleSheetMode: Identifiable {
    case confirmPending(BookingRequest)
    case reschedule(BookingRequest)
    case scheduleNew

    var id: String {
        switch self {
        case .confirmPending(let request):
            return "confirm-\(request.documentId ?? UUID().uuidString)"
        case .reschedule(let request):
            return "reschedule-\(request.documentId ?? UUID().uuidString)"
        case .scheduleNew:
            return "schedule-new"
        }
    }
}

/// What to open straight away when the client page is reached from the Clients hold-down menu.
enum ClientProfileAction {
    case book, edit
}

struct ClientProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var sessionStore: TenantSessionStore
    @StateObject private var viewModel: ClientProfileViewModel
    @StateObject private var requestsViewModel = RequestsViewModel()
    @ObservedObject var clientsViewModel: ClientsViewModel
    var drawerState: DrawerState
    /// Instagram username without @. When set, the brown header links to that chat instead of showing a phone.
    var instagramUsername: String?
    /// `ig:` thread id so Send message returns to the Instagram conversation.
    var instagramThreadId: String?
    var openOnAppear: ClientProfileAction?

    @State private var didOpenOnAppear = false
    @State private var showingEditSheet = false
    @State private var scheduleSheetMode: ClientScheduleSheetMode?
    @State private var selectedBookingDetail: BookingRequest?
    @State private var copiedHeaderContact: String?

    init(
        client: Client,
        clientsViewModel: ClientsViewModel,
        drawerState: DrawerState,
        instagramUsername: String? = nil,
        instagramThreadId: String? = nil,
        openOnAppear: ClientProfileAction? = nil
    ) {
        _viewModel = StateObject(wrappedValue: ClientProfileViewModel(client: client))
        self.clientsViewModel = clientsViewModel
        self.drawerState = drawerState
        self.instagramUsername = instagramUsername
        self.instagramThreadId = instagramThreadId
        self.openOnAppear = openOnAppear
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(spacing: 0) {
                    profileHeader
                    tabPicker
                    tabContent
                        .padding(.bottom, 96)
                }
            }
            .scrollDismissesKeyboard(.interactively)

            bottomActionBar
        }
        .appScreenBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { showingEditSheet = true }
            }
        }
        .task {
            await viewModel.load(isDemoMode: authViewModel.isDemoMode)
            await viewModel.loadMedia(
                instagramThreadId: instagramThreadId,
                instagramUsername: instagramHandle,
                isDemoMode: authViewModel.isDemoMode
            )
            requestsViewModel.sessionStore = sessionStore
            await requestsViewModel.loadRequests(
                isDemoMode: authViewModel.isDemoMode,
                sessionStore: sessionStore
            )
        }
        .onDisappear {
            Task { await viewModel.flushNoteEntriesSave() }
        }
        .task {
            guard !didOpenOnAppear, let openOnAppear else { return }
            didOpenOnAppear = true
            // Let the page finish sliding in, or the sheet can be dropped.
            try? await Task.sleep(nanoseconds: 450_000_000)
            switch openOnAppear {
            case .edit: showingEditSheet = true
            case .book:
                // Always a new booking, even when they already have one coming up.
                requestsViewModel.sessionStore = sessionStore
                await requestsViewModel.loadRequests(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                scheduleSheetMode = .scheduleNew
            }
        }
        .sheet(isPresented: $showingEditSheet) {
            ClientProfileEditSheet(
                viewModel: viewModel,
                onViewNotes: {
                    showingEditSheet = false
                    viewModel.selectedTab = .notes
                },
                onSaved: {
                    Task { await clientsViewModel.loadClients(isDemoMode: authViewModel.isDemoMode) }
                },
                // Only a saved client can be deleted, not a number that only has messages.
                canDelete: !authViewModel.isDemoMode
                    && clientsViewModel.clients.contains { $0.id == viewModel.client.id },
                onDeleted: {
                    clientsViewModel.clients.removeAll { $0.id == viewModel.client.id }
                    sessionStore.invalidateCustomers()
                    showingEditSheet = false
                    dismiss()
                }
            )
        }
        .sheet(item: $selectedBookingDetail, onDismiss: {
            Task { await reloadAfterSchedule() }
        }) { booking in
            BookingRequestDetailView(
                request: resolvedBooking(booking),
                viewModel: requestsViewModel,
                drawerState: drawerState,
                teamAccess: teamAccess
            )
            .environmentObject(sessionStore)
        }
        .sheet(item: $scheduleSheetMode, onDismiss: {
            Task { await reloadAfterSchedule() }
        }) { mode in
            scheduleSheet(for: mode)
        }
    }

    private var teamAccess: EffectiveTeamAccess {
        authViewModel.teamAccess
    }

    private var canManageAssignment: Bool {
        teamAccess.canViewAllBookings
    }

    private var canPickArtistOnConfirm: Bool {
        canManageAssignment && teamAccess.showsStaffAssignmentUI(
            rosterCount: requestsViewModel.teamFilterRoster.count
        )
    }

    private var canSendDepositSms: Bool {
        guard teamAccess.canSendClientSms else { return false }
        let phone = (viewModel.client.phone ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !PhoneFormatting.digits(from: phone).isEmpty
    }

    @ViewBuilder
    private func scheduleSheet(for mode: ClientScheduleSheetMode) -> some View {
        switch mode {
        case .confirmPending(let request):
            ConfirmBookingAppointmentSheet(
                request: resolvedBooking(request),
                viewModel: requestsViewModel,
                canPickArtist: canPickArtistOnConfirm,
                currentMemberUid: Auth.auth().currentUser?.uid,
                requiresDeposit: teamAccess.confirmationType.requiresDeposit,
                depositAmount: teamAccess.depositAmount ?? requestsViewModel.workflowDepositAmount,
                canSendDepositSms: canSendDepositSms
            )
        case .reschedule(let request):
            ConfirmBookingAppointmentSheet(
                request: resolvedBooking(request),
                viewModel: requestsViewModel,
                canPickArtist: canPickArtistOnConfirm,
                currentMemberUid: Auth.auth().currentUser?.uid,
                isReschedule: true,
                requiresDeposit: teamAccess.confirmationType.requiresDeposit,
                depositAmount: teamAccess.depositAmount ?? requestsViewModel.workflowDepositAmount,
                canSendDepositSms: canSendDepositSms
            )
        case .scheduleNew:
            StaffScheduleClientAppointmentSheet(
                client: viewModel.client,
                viewModel: requestsViewModel,
                canPickArtist: canPickArtistOnConfirm,
                requiresDeposit: teamAccess.confirmationType.requiresDeposit,
                depositAmount: teamAccess.depositAmount ?? requestsViewModel.workflowDepositAmount,
                studioCanSendSms: teamAccess.canSendClientSms,
                onConfirmed: {
                    Task { await reloadAfterSchedule() }
                }
            )
        }
    }

    private func resolvedBooking(_ booking: BookingRequest) -> BookingRequest {
        guard let id = booking.documentId,
              let fresh = requestsViewModel.bookingRequests.first(where: { $0.documentId == id }) else {
            return booking
        }
        return fresh
    }

    private func openScheduleSheet() async {
        requestsViewModel.sessionStore = sessionStore
        await requestsViewModel.loadRequests(
            isDemoMode: authViewModel.isDemoMode,
            sessionStore: sessionStore
        )
        let action = viewModel.scheduleAction(
            using: requestsViewModel.bookingRequests,
            canManageAssignment: canManageAssignment
        )
        await MainActor.run {
            switch action {
            case .confirm(let booking):
                scheduleSheetMode = .confirmPending(booking)
            case .reschedule(let booking):
                scheduleSheetMode = .reschedule(booking)
            case .scheduleNew:
                scheduleSheetMode = .scheduleNew
            }
        }
    }

    private func reloadAfterSchedule() async {
        sessionStore.invalidateBookings()
        await sessionStore.loadNewBookingsIfNeeded(force: true, isDemoMode: authViewModel.isDemoMode)
        await viewModel.load(isDemoMode: authViewModel.isDemoMode)
        await requestsViewModel.refreshRequests(
            isDemoMode: authViewModel.isDemoMode,
            sessionStore: sessionStore
        )
    }

    private var profileHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(viewModel.client.displayName)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)

            if hasHeaderContact {
                headerContactRow
            }

            HStack(spacing: 8) {
                headerActionButton(
                    title: "Book",
                    systemImage: "calendar",
                    disabled: authViewModel.isDemoMode
                ) {
                    Task { await openScheduleSheet() }
                }
                headerActionButton(
                    title: "Payment",
                    systemImage: "creditcard"
                ) {
                    drawerState.selectedSection = .payments
                    drawerState.isOpen = false
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 22)
        .padding(.horizontal, 16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppDesign.brandDark)
        )
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    /// Instagram username without @. Empty when this card is a normal customer.
    private var instagramHandle: String? {
        let raw = (instagramUsername ?? viewModel.client.instagramUsername ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let handle = raw.hasPrefix("@") ? String(raw.dropFirst()) : raw
        let trimmed = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private var hasInstagramThread: Bool {
        guard let threadId = instagramThreadId else { return false }
        return PhoneFormatting.isInstagramThreadId(threadId)
    }

    /// A stored US number. Instagram thread ids are not phone numbers.
    private var headerPhone: String? {
        guard let phone = viewModel.client.phone?.trimmingCharacters(in: .whitespacesAndNewlines),
              !phone.isEmpty else { return nil }
        let digits = PhoneFormatting.digits(from: phone)
        let isUS = digits.count == 10 || (digits.count == 11 && digits.hasPrefix("1"))
        return isUS ? phone : nil
    }

    private var hasHeaderContact: Bool {
        instagramHandle != nil || !viewModel.client.email.isEmpty || headerPhone != nil
    }

    private var headerContactRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !viewModel.client.email.isEmpty {
                headerContactItem(systemImage: "envelope", text: viewModel.client.email)
            }
            if let phone = headerPhone {
                headerContactItem(systemImage: "phone", text: PhoneFormatting.displayUS(phone))
            }
            if let handle = instagramHandle {
                instagramConversationLink(handle)
            }
        }
    }

    private func instagramConversationLink(_ handle: String) -> some View {
        Button {
            openInstagramConversation(handle)
        } label: {
            HStack(spacing: 6) {
                InstagramMark()
                Text("@\(handle)")
                    .font(.subheadline)
                    .lineLimit(1)
                Image(systemName: "arrow.up.right")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(Color.white.opacity(0.7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open Instagram conversation with @\(handle)")
    }

    private func openInstagramConversation(_ handle: String) {
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        guard let url = URL(string: "https://ig.me/m/\(encoded)") else { return }
        UIApplication.shared.open(url)
    }

    private func headerContactItem(systemImage: String, text: String) -> some View {
        let copied = copiedHeaderContact == text
        return Button {
            copyHeaderContact(text)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: copied ? "checkmark" : systemImage)
                    .font(.caption)
                Text(copied ? "Copied" : text)
                    .font(.subheadline)
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white.opacity(0.7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? "Copied" : "Copy \(text)")
    }

    private func copyHeaderContact(_ value: String) {
        UIPasteboard.general.string = value
        copiedHeaderContact = value
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await MainActor.run {
                if copiedHeaderContact == value { copiedHeaderContact = nil }
            }
        }
    }

    private func headerActionButton(
        title: String,
        systemImage: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .foregroundStyle(AppDesign.brandDark)
            .background(AppDesign.brandCream)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }

    private var tabPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ClientProfileTab.allCases) { tab in
                    Button {
                        viewModel.selectedTab = tab
                    } label: {
                        Text(tab.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(viewModel.selectedTab == tab ? Color.white : AppDesign.textPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(viewModel.selectedTab == tab ? AppDesign.brandDark : AppDesign.cardBackground)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(viewModel.selectedTab == tab ? Color.clear : AppDesign.chipBorder, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        if viewModel.isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        } else {
            switch viewModel.selectedTab {
            case .overview:
                overviewTab
            case .history:
                historyTab
            case .photos:
                ClientPhotosTab(
                    items: viewModel.mediaItems,
                    isLoading: viewModel.isLoadingMedia,
                    onShowConversation: showMediaConversation,
                    onOpenBooking: { item in
                        if let id = item.bookingId { openBookingDetail(id: id) }
                    }
                )
            case .payments:
                paymentsTab
            case .notes:
                notesTab
            }
        }
    }

    private var overviewTab: some View {
        VStack(spacing: 22) {
            HStack(spacing: 12) {
                ProfileStatCard(title: "Visits", value: "\(viewModel.visitCount)")
                ProfileStatCard(title: "Total spent", value: formatCurrency(viewModel.totalSpent))
                ProfileStatCard(title: "Avg/month", value: formatCurrency(viewModel.averagePerMonth))
            }

            if let upcoming = viewModel.upcomingBooking, let date = upcoming.departureStart {
                Button {
                    openBookingDetail(upcoming)
                } label: {
                    ProfileDetailCard(sectionTitle: "Upcoming appointment") {
                        upcomingAppointmentContent(booking: upcoming, date: date)
                    }
                }
                .buttonStyle(.plain)
            }

            if hasExtraProfileDetails {
                ProfileDetailCard(sectionTitle: "Details") {
                    extraProfileDetailsContent
                }
            }

            if showsSmsConsent {
                ProfileDetailCard(sectionTitle: "Messaging consent") {
                    messagingConsentContent
                }
            }

            if hasPreferences {
                ProfileDetailCard(sectionTitle: "Preferences") {
                    preferencesContent
                }
            }

            if let preview = viewModel.client.latestNotePreview {
                Button {
                    viewModel.selectedTab = .notes
                } label: {
                    ProfileDetailCard(sectionTitle: "Internal notes") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(preview)
                                .font(.subheadline)
                                .foregroundStyle(AppDesign.textPrimary)
                                .lineLimit(4)
                                .multilineTextAlignment(.leading)
                            HStack {
                                if viewModel.client.resolvedNoteEntries.count > 1 {
                                    Text("\(viewModel.client.resolvedNoteEntries.count) notes")
                                        .font(.caption)
                                        .foregroundStyle(AppDesign.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppDesign.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(Color.yellow.opacity(0.12))
                        .cornerRadius(10)
                        .padding(.top, 4)
                    }
                }
                .buttonStyle(.plain)
            }

            if !viewModel.recentVisits.isEmpty {
                ProfileDetailCard(sectionTitle: "Recent visits") {
                    VStack(spacing: 0) {
                        ForEach(Array(viewModel.recentVisits.enumerated()), id: \.element.id) { index, visit in
                            Button {
                                openBookingDetail(id: visit.id)
                            } label: {
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(visit.serviceName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AppDesign.textPrimary)
                                        Text(visit.date.formatted(date: .abbreviated, time: .omitted))
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if let price = visit.price {
                                        Text(formatCurrency(price))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AppDesign.textPrimary)
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppDesign.textSecondary)
                                }
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if index < viewModel.recentVisits.count - 1 {
                                Divider()
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 20)
    }

    @ViewBuilder
    private func upcomingAppointmentContent(booking: BookingRequest, date: Date) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 2) {
                Text(date.formatted(.dateTime.month(.abbreviated)))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                Text(date.formatted(.dateTime.day()))
                    .font(.title2.weight(.bold))
            }
            .frame(width: 54)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(10)

            VStack(alignment: .leading, spacing: 4) {
                Text(booking.serviceName ?? "Appointment")
                    .font(.headline)
                if let staff = booking.assignedMemberDisplayLabel {
                    Text("\(date.formatted(date: .omitted, time: .shortened)) with \(staff)")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                } else {
                    Text(date.formatted(date: .omitted, time: .shortened))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }

            Spacer(minLength: 8)

            if let price = viewModel.price(for: booking) {
                Text(formatCurrency(price))
                    .font(.headline)
            }
        }
    }

    @ViewBuilder
    private var extraProfileDetailsContent: some View {
        VStack(spacing: 0) {
            let birthday = viewModel.client.birthday
            let referral = viewModel.client.referralSource
            let extras = (viewModel.client.profileExtras ?? []).filter {
                !$0.label.isEmpty || !$0.value.isEmpty
            }
            if let birthday, !birthday.isEmpty {
                ProfileKeyValueRow(label: "Birthday", value: birthday)
            }
            if let referral, !referral.isEmpty {
                if birthday != nil, !(birthday ?? "").isEmpty { Divider() }
                ProfileKeyValueRow(label: "Referral", value: referral)
            }
            ForEach(Array(extras.enumerated()), id: \.element.id) { index, extra in
                if index > 0 || !(birthday ?? "").isEmpty || !(referral ?? "").isEmpty {
                    Divider()
                }
                ProfileKeyValueRow(
                    label: extra.label.isEmpty ? "Detail" : extra.label,
                    value: extra.value.isEmpty ? "—" : extra.value
                )
            }
        }
    }

    private var messagingConsentContent: some View {
        VStack(spacing: 14) {
            ProfileKeyValueRow(
                label: "SMS opt-in",
                value: viewModel.smsOptedIn
                    ? "Opted in"
                    : (viewModel.smsOptedOut ? "Opted out (replied STOP)" : "Not opted in"),
                showsStatusDot: true,
                statusColor: viewModel.smsOptedIn
                    ? AppDesign.accentGreen
                    : (viewModel.smsOptedOut ? .red : .secondary)
            )
            if viewModel.smsOptedIn, let consentDate = viewModel.smsConsentDate {
                ProfileKeyValueRow(
                    label: "Consent date",
                    value: consentDate.formatted(date: .abbreviated, time: .omitted)
                )
            }
            if viewModel.smsOptedIn, let method = viewModel.smsConsentMethod {
                ProfileKeyValueRow(label: "Method", value: method)
            }
        }
    }

    @ViewBuilder
    private var preferencesContent: some View {
        VStack(spacing: 14) {
            if let staff = viewModel.preferredStaff {
                ProfileKeyValueRow(label: "Preferred staff", value: staff)
            }
            if let days = viewModel.preferredDays {
                ProfileKeyValueRow(label: "Preferred days", value: days)
            }
            if let time = viewModel.preferredTimeDisplay {
                ProfileKeyValueRow(label: "Preferred time", value: time)
            }
            let styles = viewModel.client.preferences?.resolvedTattooStyles ?? []
            if !styles.isEmpty {
                ProfileKeyValueRow(label: "Style", value: styles.joined(separator: ", "))
            }
            if let allergies = viewModel.client.preferences?.allergies, !allergies.isEmpty {
                ProfileKeyValueRow(label: "Allergies", value: allergies.joined(separator: ", "))
            }
        }
    }

    private var historyTab: some View {
        VStack(spacing: 22) {
            if viewModel.matchingBookings.isEmpty {
                ContentUnavailableView("No booking history", systemImage: "calendar")
                    .padding(.top, 40)
            } else {
                ForEach(viewModel.matchingBookings) { booking in
                    Button {
                        openBookingDetail(booking)
                    } label: {
                        ProfileDetailCard(sectionTitle: booking.serviceName ?? "Booking") {
                            VStack(alignment: .leading, spacing: 10) {
                                BookingRequestDetailRow(label: "Status", value: BookingRequestStatus.displayLabel(booking.status))
                                if let date = booking.departureStart ?? booking.createdAt {
                                    BookingRequestDetailRow(
                                        label: "Date",
                                        value: date.formatted(.dateTime.month(.abbreviated).day().year().hour().minute()),
                                        systemImage: "calendar"
                                    )
                                }
                                if let notes = booking.notes, !notes.isEmpty {
                                    BookingRequestDetailRow(label: "Notes", value: notes)
                                }
                                HStack {
                                    Spacer()
                                    Text("View request")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppDesign.brandWarm)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppDesign.textSecondary)
                                }
                                .padding(.top, 4)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var paymentsTab: some View {
        VStack(spacing: 22) {
            if viewModel.matchingPayments.isEmpty {
                ContentUnavailableView(
                    "No payments yet",
                    systemImage: "creditcard",
                    description: Text("Charges and refunds linked to this customer will show up here.")
                )
                .padding(.top, 40)
            } else {
                ProfileDetailCard(sectionTitle: "Recent payments") {
                    VStack(spacing: 0) {
                        ForEach(Array(viewModel.matchingPayments.enumerated()), id: \.element.id) { index, txn in
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(txn.displayTitle)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppDesign.textPrimary)
                                    Text(txn.createdAt.map { $0.formatted(.dateTime.month(.abbreviated).day().hour().minute()) } ?? txn.channelLabel)
                                        .font(.caption)
                                        .foregroundStyle(AppDesign.textSecondary)
                                }
                                Spacer(minLength: 8)
                                Text("\(txn.isCredit ? "+" : "-")\(formatCurrency(txn.amount))")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(txn.isCredit ? AppDesign.accentGreen : AppDesign.textPrimary)
                            }
                            .padding(.vertical, 12)
                            if index < viewModel.matchingPayments.count - 1 {
                                Divider()
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var notesTab: some View {
        VStack(spacing: 22) {
            HStack {
                notesSaveStatusLabel
                Spacer()
                Button {
                    viewModel.addNoteEntry()
                } label: {
                    Label("Add note", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                }
            }

            if viewModel.noteEntries.isEmpty {
                ProfileDetailCard(sectionTitle: "Internal notes") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("No notes yet. Add one to track preferences, allergies, or session details.")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.textSecondary)
                        Button {
                            viewModel.addNoteEntry()
                        } label: {
                            Label("Add note", systemImage: "plus.circle.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                }
            } else {
                ForEach($viewModel.noteEntries) { $entry in
                    ProfileDetailCard(sectionTitle: noteCardTitle(for: entry)) {
                        VStack(alignment: .leading, spacing: 10) {
                            TextEditor(text: $entry.body)
                                .frame(minHeight: 120)
                                .scrollContentBackground(.hidden)
                                .scrollDismissesKeyboard(.interactively)
                                .onChange(of: entry.body) { _, _ in
                                    viewModel.noteEntryBodyChanged(id: entry.id)
                                }

                            HStack {
                                if let author = entry.authorName, !author.isEmpty {
                                    Text(author)
                                        .font(.caption)
                                        .foregroundStyle(AppDesign.textSecondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    viewModel.deleteNoteEntry(id: entry.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var notesSaveStatusLabel: some View {
        switch viewModel.notesSaveState {
        case .idle:
            EmptyView()
        case .saving:
            Text("Saving…")
                .font(.caption)
                .foregroundStyle(AppDesign.textSecondary)
        case .saved:
            Text("Saved")
                .font(.caption)
                .foregroundStyle(AppDesign.accentGreen)
        case .failed(let message):
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(+2)
        }
    }

    private func noteCardTitle(for entry: Client.ClientNoteEntry) -> String {
        let stamp = entry.updatedAt ?? entry.createdAt
        return stamp.formatted(date: .abbreviated, time: .shortened)
    }

    private var bottomActionBar: some View {
        HStack(spacing: 12) {
            Button {
                openMessagesCompose()
            } label: {
                Label("Send message", systemImage: "message.fill")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppDesign.brandDark)
            .disabled(viewModel.messageThreadId == nil && !hasInstagramThread)
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    private var hasExtraProfileDetails: Bool {
        let birthday = (viewModel.client.birthday ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let referral = (viewModel.client.referralSource ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let extras = viewModel.client.profileExtras ?? []
        return !birthday.isEmpty || !referral.isEmpty || extras.contains { !$0.label.isEmpty || !$0.value.isEmpty }
    }

    private var hasPreferences: Bool {
        let prefs = viewModel.client.preferences
        let hasPreferredTime = viewModel.preferredTimeDisplay != nil
        let hasStyle = !(prefs?.resolvedTattooStyles ?? []).isEmpty
        let hasAllergies = !(prefs?.allergies ?? []).isEmpty
        let hasStaff = viewModel.preferredStaff != nil
        let hasDays = viewModel.preferredDays != nil
        return hasPreferredTime || hasStyle || hasAllergies || hasStaff || hasDays
    }

    private func openBookingDetail(_ booking: BookingRequest) {
        selectedBookingDetail = booking
    }

    private func openBookingDetail(id: String) {
        if let booking = viewModel.matchingBookings.first(where: { $0.id == id || $0.documentId == id }) {
            selectedBookingDetail = booking
        } else {
            viewModel.selectedTab = .history
        }
    }

    /// SMS opt-in applies to a phone number. An Instagram conversation has none.
    private var showsSmsConsent: Bool {
        if instagramHandle != nil, headerPhone == nil { return false }
        return true
    }

    /// Opens the conversation a photo came from.
    private func showMediaConversation(_ item: ClientMediaItem) {
        guard let threadId = item.threadId else { return }
        dismiss()
        drawerState.openExistingMessagesThread(
            phone: threadId,
            clientName: viewModel.client.name
        )
    }

    private func openMessagesCompose() {
        if hasInstagramThread, let threadId = instagramThreadId {
            dismiss()
            drawerState.openExistingMessagesThread(
                phone: threadId,
                clientName: viewModel.client.name
            )
            return
        }
        guard let phone = viewModel.client.phone else { return }
        drawerState.openExistingMessagesThread(
            phone: phone,
            clientName: viewModel.client.name,
            bookingRequestId: BookingRequestPaymentLookup.bookingRequestId(
                forClientPhone: phone,
                in: viewModel.bookings
            )
        )
    }

    private func formatCurrency(_ value: Double) -> String {
        if value <= 0 { return "$0" }
        if value.rounded() == value {
            return "$\(Int(value))"
        }
        return String(format: "$%.2f", value)
    }
}

/// Small camera mark for the Instagram conversation link. Matches the phone row in the brown header.
private struct InstagramMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .stroke(lineWidth: 1.15)
                .frame(width: 13, height: 13)
            Circle()
                .stroke(lineWidth: 1.15)
                .frame(width: 5.5, height: 5.5)
            Circle()
                .fill()
                .frame(width: 1.6, height: 1.6)
                .offset(x: 3.1, y: -3.1)
        }
        .frame(width: 14, height: 14)
    }
}

private struct ProfileDetailCard<Content: View>: View {
    let sectionTitle: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            BookingRequestSectionHeader(title: sectionTitle)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .appCard()
    }
}

private struct ProfileKeyValueRow: View {
    let label: String
    let value: String
    var showsStatusDot = false
    var statusColor: Color = .green

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer(minLength: 16)
            HStack(spacing: 6) {
                if showsStatusDot {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                }
                Text(value)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(.vertical, 8)
    }
}

private struct ProfileStatCard: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.headline.weight(.bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .appCard()
    }
}

private struct ClientProfileEditSheet: View {
    @ObservedObject var viewModel: ClientProfileViewModel
    var onViewNotes: () -> Void
    var onSaved: () -> Void
    var canDelete: Bool
    var onDeleted: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var confirmingDelete = false
    @State private var deleteError: String?
    @State private var name = ""
    @State private var email = ""
    @State private var phone = ""
    @State private var instagram = ""
    @State private var birthday = ""
    @State private var preferredTime = ""
    @State private var profileExtras: [Client.ClientProfileExtra] = []
    @State private var isSaving = false

    private var notesCount: Int {
        viewModel.client.resolvedNoteEntries.count
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Contact") {
                    TextField("Name", text: $name)
                    TextField("Email", text: $email)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                    TextField("(555) 123-4567", text: Binding(
                        get: { phone },
                        set: { phone = PhoneFormatting.formatAsYouType($0) }
                    ))
                    .keyboardType(.phonePad)
                    TextField("Instagram handle", text: $instagram)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("Profile") {
                    TextField("Birthday", text: $birthday)
                    ForEach($profileExtras) { $extra in
                        HStack(spacing: 8) {
                            TextField("Label", text: $extra.label)
                            TextField("Value", text: $extra.value)
                            Button(role: .destructive) {
                                profileExtras.removeAll { $0.id == extra.id }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundColor(.red.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    addRowButton(title: "Add field") {
                        profileExtras.append(Client.ClientProfileExtra())
                    }
                }
                Section("Preferences") {
                    TextField("Preferred time", text: $preferredTime)
                }
                Section("Notes") {
                    Button {
                        onViewNotes()
                    } label: {
                        HStack {
                            Label("View notes", systemImage: "note.text")
                            Spacer()
                            if notesCount > 0 {
                                Text("\(notesCount)")
                                    .foregroundStyle(AppDesign.textSecondary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppDesign.textSecondary)
                        }
                    }
                }

                if canDelete {
                    Section {
                        Button(role: .destructive) {
                            confirmingDelete = true
                        } label: {
                            Text("Delete client")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(isSaving)
                    } footer: {
                        if let deleteError {
                            Text(deleteError).foregroundStyle(.red)
                        }
                    }
                }
            }
            .appListSurface()
            .alert("Delete \(viewModel.client.displayName)?", isPresented: $confirmingDelete) {
                Button("Delete client", role: .destructive) { delete() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("They're removed from your Clients, along with their notes. Bookings, payments and messages stay. This can't be undone.")
            }
            .navigationTitle("Edit client")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Saving…" : "Save") {
                        Task {
                            isSaving = true
                            await viewModel.saveEdits(
                                name: name,
                                email: email,
                                phone: phone,
                                instagram: instagram,
                                birthday: birthday,
                                preferredTime: preferredTime,
                                profileExtras: profileExtras
                            )
                            isSaving = false
                            onSaved()
                            dismiss()
                        }
                    }
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                name = viewModel.client.name
                email = viewModel.client.email
                phone = PhoneFormatting.displayUS(viewModel.client.phone ?? "")
                instagram = viewModel.client.instagramUsername ?? ""
                birthday = viewModel.client.birthday ?? ""
                preferredTime = viewModel.client.preferences?.preferredTime ?? ""
                profileExtras = viewModel.client.profileExtras ?? []
            }
        }
    }

    private func delete() {
        Task {
            isSaving = true
            deleteError = nil
            do {
                try await viewModel.deleteClient()
                onDeleted()
            } catch {
                deleteError = error.localizedDescription
                isSaving = false
            }
        }
    }

    private func addRowButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                Text(title)
            }
        }
    }
}
