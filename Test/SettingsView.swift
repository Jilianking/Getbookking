//
//  SettingsView.swift
//
//  Generic settings: account, business info, app info.
//

import SwiftUI
import PhotosUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var sessionStore: TenantSessionStore
    @StateObject private var viewModel = SettingsViewModel()
    @StateObject private var teamPolicyViewModel = ManagerSettingsViewModel()
    @StateObject private var paymentsViewModel = PaymentsViewModel()
    @StateObject private var aiViewModel = AIAssistantViewModel()
    @State private var showingLogoutAlert = false
    @State private var showingDeleteAccountSheet = false
    @State private var settingsAlertMessage: String?
    var drawerState: DrawerState
    let sectionTitle: String

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    AppScreenTitle(title: sectionTitle)
                    profileCard

                    if !authViewModel.isDemoMode && viewModel.hasProfile {
                        businessSection
                        paymentsSection
                        if AIAssistantViewModel.isAvailable && viewModel.isTenantOwner && aiViewModel.showRow {
                            aiSection
                        }
                    }

                    accountSection

                    if let msg = viewModel.errorMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 4)
                    }

                    HStack(alignment: .center) {
                        HStack(spacing: 6) {
                            Text("Version")
                            Text(Constants.App.version)
                        }
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary)
                        Spacer(minLength: 0)
                        AppSunMoonAppearanceToggle(isDark: appearanceIsDark)
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 24)
                }
                .padding(16)
            }
            .appScreenBackground()
            .appNavigationChrome()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: { drawerState.isOpen = true }) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(AppDesign.textPrimary)
                    }
                }
            }
            .alert("Logout", isPresented: $showingLogoutAlert) {
                Button("Cancel", role: .cancel) { }
                Button("Logout", role: .destructive) {
                    authViewModel.logout()
                }
            } message: {
                Text("Are you sure you want to logout?")
            }
            .alert("Settings", isPresented: Binding(
                get: { settingsAlertMessage != nil },
                set: { if !$0 { settingsAlertMessage = nil } }
            )) {
                Button("OK", role: .cancel) { settingsAlertMessage = nil }
            } message: {
                Text(settingsAlertMessage ?? "")
            }
            .task {
                await loadSettings(refresh: false)
            }
            .refreshable {
                await loadSettings(refresh: true)
            }
            .sheet(isPresented: $showingDeleteAccountSheet) {
                DeleteAccountSettingsSheet(viewModel: viewModel)
                    .environmentObject(authViewModel)
            }
            .onReceive(NotificationCenter.default.publisher(for: .stripeConnectShouldRefresh)) { _ in
                Task { await paymentsViewModel.refreshStripeConnectStatus(isDemoMode: authViewModel.isDemoMode) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .subscriptionDidChange)) { _ in
                guard viewModel.isTenantOwner else { return }
                Task { await teamPolicyViewModel.load(isDemoMode: authViewModel.isDemoMode) }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var profileCard: some View {
        Group {
            if authViewModel.isDemoMode {
                HStack(spacing: 14) {
                    AppAvatarView(
                        tenantLogoURL: nil,
                        accountPhotoURL: nil,
                        displayNameFallback: authViewModel.currentUserDisplayName,
                        size: 56
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        Text(sessionStore.businessDisplayName.isEmpty
                            ? (authViewModel.demoPersona?.businessName ?? "Demo")
                            : sessionStore.businessDisplayName)
                            .font(.headline)
                            .foregroundStyle(AppDesign.textPrimary)
                        Text(authViewModel.currentUserDisplayName ?? "Owner")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.textSecondary)
                        Text("Demo · nothing is saved")
                            .font(.caption)
                            .foregroundStyle(AppDesign.textSecondary)
                    }
                    Spacer()
                }
                .padding(16)
                .appCard()
            } else {
                NavigationLink {
                    AccountSettingsDetailView(viewModel: viewModel)
                        .environmentObject(authViewModel)
                } label: {
                    HStack(spacing: 14) {
                        AppAvatarView(
                            tenantLogoURL: authViewModel.tenantLogoUrl,
                            accountPhotoURL: authViewModel.accountPhotoUrl,
                            displayNameFallback: profileDisplayName,
                            size: 56
                        )
                        VStack(alignment: .leading, spacing: 6) {
                            Text(profileDisplayName)
                                .font(.headline)
                                .foregroundStyle(AppDesign.textPrimary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .appCard()
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var profileDisplayName: String {
        if !viewModel.accountDisplayName.isEmpty { return viewModel.accountDisplayName }
        if !viewModel.businessDisplayName.isEmpty { return viewModel.businessDisplayName }
        return authViewModel.currentUserDisplayName ?? "Account"
    }

    /// Non-owners only, when the studio owner does not set a shared booking type.
    private var showsMyBookingTypeOnMainSettings: Bool {
        !viewModel.isTenantOwner && !viewModel.managersApproveAppointments
    }

    @ViewBuilder
    private var businessSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            AppSectionHeader(title: "Business")

            VStack(spacing: 0) {
                if viewModel.isTenantOwner {
                    if viewModel.tenantSubscriptionPlan.usesBusinessSettingsHub {
                        NavigationLink {
                            BusinessSettingsDetailView(
                                teamPolicyViewModel: teamPolicyViewModel,
                                settingsViewModel: viewModel,
                                isDemoMode: authViewModel.isDemoMode
                            )
                            .environmentObject(authViewModel)
                        } label: {
                            AppSettingsRow(
                                icon: "storefront.fill",
                                iconColor: AppDesign.brandWarm,
                                title: "Business settings"
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        NavigationLink {
                            TeamSettingsDetailView(
                                teamPolicyViewModel: teamPolicyViewModel,
                                settingsViewModel: viewModel,
                                isDemoMode: authViewModel.isDemoMode
                            )
                            .environmentObject(authViewModel)
                        } label: {
                            AppSettingsRow(
                                icon: "person.3.fill",
                                iconColor: AppDesign.brandWarm,
                                title: "Team settings"
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    if teamPolicyViewModel.smsStatus == "active", !teamPolicyViewModel.smsPhoneNumber.isEmpty {
                        NavigationLink {
                            TeamClientMessagingSettingsView(viewModel: teamPolicyViewModel)
                                .environmentObject(authViewModel)
                        } label: {
                            AppSettingsRow(
                                icon: "message.fill",
                                iconColor: AppDesign.brandWarm,
                                title: "Messaging",
                                value: PhoneFormatting.displayUS(teamPolicyViewModel.smsPhoneNumber)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Divider().padding(.leading, 52)

                    if showsDomainRow {
                        NavigationLink {
                            DomainSettingsView()
                                .environmentObject(authViewModel)
                        } label: {
                            AppSettingsRow(
                                icon: "globe",
                                iconColor: AppDesign.accentBlue,
                                title: "Domain",
                                value: "Buy or transfer"
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().padding(.leading, 52)
                    }
                }

                if viewModel.isTenantOwner && viewModel.tenantSubscriptionPlan.allowsTeamInvites,
                   let ownerMember = teamPolicyViewModel.members.first(where: { $0.accessRole == .owner }) {
                    NavigationLink {
                        OwnerPublicBookingProfileView(
                            viewModel: teamPolicyViewModel,
                            member: ownerMember
                        )
                        .environmentObject(authViewModel)
                    } label: {
                        AppSettingsRow(
                            icon: "person.crop.circle.badge.checkmark",
                            iconColor: AppDesign.accentBlue,
                            title: "Your booking profile",
                            value: ownerMember.jobTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? nil
                                : ownerMember.jobTitle
                        )
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 52)
                }

                if showsMyBookingTypeOnMainSettings {
                    NavigationLink {
                        PersonalBookingSettingsView(viewModel: viewModel)
                            .environmentObject(authViewModel)
                    } label: {
                        AppSettingsRow(
                            icon: "calendar.badge.clock",
                            iconColor: AppDesign.accentBlue,
                            title: "My booking type",
                            value: viewModel.effectiveBookingConfirmationType.displayName
                        )
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 52)
                }

                NavigationLink {
                    PersonalSchedulingSettingsView(viewModel: viewModel)
                        .environmentObject(authViewModel)
                } label: {
                    AppSettingsRow(
                        icon: "calendar",
                        iconColor: AppDesign.accentGreen,
                        title: "Scheduling & hours",
                        value: SettingsViewModel.shortTimeZoneLabel(viewModel.timeZoneId)
                    )
                }
                .buttonStyle(.plain)
            }
            .appCard()
        }
    }

    @ViewBuilder
    private var paymentsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            AppSectionHeader(title: "Payments")

            VStack(spacing: 0) {
                NavigationLink {
                    PaymentSettingsView(
                        viewModel: paymentsViewModel,
                        isDemoMode: authViewModel.isDemoMode
                    )
                } label: {
                    let status = paymentsSetupStatus
                    AppSettingsRow(
                        icon: "s.circle.fill",
                        iconColor: AppDesign.accentGreen,
                        title: "Payment settings",
                        status: status.label,
                        statusColor: status.color
                    )
                }
                .buttonStyle(.plain)
            }
            .appCard()
        }
    }

    /// Loads everything the Settings list shows. Rows fill from last-known values first,
    /// then independent loads run at the same time instead of one after another.
    private func loadSettings(refresh: Bool) async {
        let demo = authViewModel.isDemoMode
        if !demo && AIAssistantViewModel.isAvailable {
            aiViewModel.restoreCache()
        }
        if !demo {
            teamPolicyViewModel.restoreCachedSms()
        }

        // AI connections only need a signed-in owner; start right away.
        async let ai: Void = {
            guard !demo, AIAssistantViewModel.isAvailable else { return }
            if refresh { await aiViewModel.load(quiet: true) } else { await aiViewModel.checkAccess() }
        }()
        async let payments: Void = paymentsViewModel.loadData(isDemoMode: demo, sessionStore: sessionStore)

        // Business info decides owner / plan, which the team load needs.
        await viewModel.loadData(isDemoMode: demo)
        async let lifecycle: Void = viewModel.loadAccountLifecycle(isDemoMode: demo)
        async let team: Void = {
            if viewModel.isTenantOwner { await teamPolicyViewModel.load(isDemoMode: demo) }
        }()
        async let access: Void = {
            if refresh { await authViewModel.refreshTeamAccess() }
        }()

        _ = await (ai, payments, lifecycle, team, access)

        // Slow, nothing on screen waits for it.
        if !refresh {
            await paymentsViewModel.prewarmConnectLinkIfNeeded(isDemoMode: demo)
        }
    }

    /// AI assistant (early access only, like the website).
    private var aiSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            AppSectionHeader(title: "AI assistant")
            VStack(spacing: 0) {
                NavigationLink {
                    AIAssistantSettingsView(viewModel: aiViewModel)
                } label: {
                    AppSettingsRow(
                        icon: "sparkles",
                        iconColor: AppDesign.brandWarm,
                        title: "Connect an AI assistant",
                        value: aiViewModel.connectedLabel
                    )
                }
                .buttonStyle(.plain)
            }
            .appCard()
        }
    }

    /// Domains aren't for sale yet; the row shows only for a shop that already has one
    /// or has been let in early.
    /// Every owner can search, buy, or transfer a domain (the TestFlight-era hide is gone).
    private var showsDomainRow: Bool {
        sessionStore.tenant != nil && viewModel.isTenantOwner
    }

    private var paymentsSetupStatus: (label: String, color: Color) {
        if !paymentsViewModel.stripeConnected {
            return ("Setup", AppDesign.brandWarm)
        }
        #if TAP_TO_PAY_ENABLED
        if TapToPayLocationStore.shared.resolvedLocationId.isEmpty {
            return ("Connected", AppDesign.accentGreen)
        }
        return ("Ready", AppDesign.accentGreen)
        #else
        return ("Connected", AppDesign.accentGreen)
        #endif
    }

    @AppStorage(AppAppearanceStorage.key) private var appearanceRaw = AppAppearance.light.rawValue

    private var appearanceIsDark: Binding<Bool> {
        Binding(
            get: { AppAppearance.resolved(from: appearanceRaw).isDark },
            set: { appearanceRaw = ($0 ? AppAppearance.dark : AppAppearance.light).rawValue }
        )
    }

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            AppSectionHeader(title: "Account")

            VStack(spacing: 0) {
                if !authViewModel.isDemoMode, viewModel.isTenantOwner {
                    NavigationLink {
                        PlanBillingView()
                            .environmentObject(authViewModel)
                    } label: {
                        AppSettingsRow(
                            icon: "creditcard.fill",
                            iconColor: AppDesign.brandWarm,
                            title: "Plan & billing",
                            status: PlanBillingStatus.label(for: teamPolicyViewModel),
                            statusColor: PlanBillingStatus.color(for: teamPolicyViewModel)
                        )
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 52)
                }

                if !authViewModel.isDemoMode, authViewModel.currentUserEmail != nil {
                    Button { sendPasswordReset() } label: {
                        AppSettingsRow(icon: "lock.fill", iconColor: .gray, title: "Change password")
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 52)
                    Button {
                        if let url = URL(string: Constants.Hosting.marketingContactURL) {
                            InAppSafari.openSync(url, context: .general)
                        }
                    } label: {
                        AppSettingsRow(icon: "info.circle.fill", iconColor: .gray, title: "Support")
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 52)
                }

                Button {
                    if let url = URL(string: Constants.Hosting.marketingPrivacyURL) {
                        InAppSafari.openSync(url, context: .general)
                    }
                } label: {
                    AppSettingsRow(icon: "hand.raised.fill", iconColor: .gray, title: "Privacy Policy")
                }
                .buttonStyle(.plain)

                Divider().padding(.leading, 52)

                Button {
                    if let url = URL(string: Constants.Hosting.marketingTermsURL) {
                        InAppSafari.openSync(url, context: .general)
                    }
                } label: {
                    AppSettingsRow(icon: "doc.text.fill", iconColor: .gray, title: "Terms of Service")
                }
                .buttonStyle(.plain)

                Divider().padding(.leading, 52)

                if authViewModel.isDemoMode {
                    Button {
                        sessionStore.reset()
                        authViewModel.exitDemo()
                    } label: {
                        HStack {
                            AppSettingsRow(icon: "rectangle.portrait.and.arrow.right", iconColor: .red, title: "Exit demo")
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    Button { showingLogoutAlert = true } label: {
                        HStack {
                            AppSettingsRow(icon: "rectangle.portrait.and.arrow.right", iconColor: .red, title: authViewModel.isSigningOut ? "Logging out…" : "Log out")
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(authViewModel.isSigningOut)
                }
            }
            .appCard()

            if !authViewModel.isDemoMode, authViewModel.currentUserEmail != nil {
                Button { showingDeleteAccountSheet = true } label: {
                    Text("Delete account")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.textSecondary.opacity(0.7))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
            }
        }
    }

    private func sendPasswordReset() {
        guard let email = authViewModel.currentUserEmail else { return }
        Task {
            do {
                try await authViewModel.sendPasswordReset(email: email)
                await MainActor.run {
                    settingsAlertMessage = "Password reset email sent to \(email)."
                }
            } catch {
                await MainActor.run {
                    settingsAlertMessage = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Personal scheduling (hours + time zone)

struct PersonalSchedulingSettingsView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @ObservedObject var viewModel: SettingsViewModel
    @State private var showBusinessHoursSheet = false

    var body: some View {
        List {
            Section(
                footer: Text(
                    "Weekly hours are shared with Design → About and shown on your public site. Use the calendar below for days off or fixed appointment dates."
                )
                .font(.caption2)
            ) {
                Button {
                    showBusinessHoursSheet = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Weekly business hours")
                                .foregroundStyle(.primary)
                            Text(viewModel.businessHoursSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Text("Edit")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .disabled(viewModel.tenantId == nil || viewModel.isLoading)

                Toggle("Show hours on site", isOn: $viewModel.showBusinessHoursOnPage)
                    .disabled(viewModel.tenantId == nil || viewModel.isLoading)
                    .onChange(of: viewModel.showBusinessHoursOnPage) { _, _ in
                        Task { await viewModel.saveBusinessHours() }
                    }
            }

            Section(
                header: Text("Appointment reminders"),
                footer: Text(
                    viewModel.shopTextingActive
                        ? "Texts confirmed clients from your shop's number. They can reply C to confirm or R to reschedule."
                        : "Set up your texting number in Messaging to send reminders."
                )
                .font(.caption2)
            ) {
                Toggle(isOn: $viewModel.remindDayBefore) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Day before")
                        Text("Sent between 10 AM and 9 PM the day before.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: viewModel.remindDayBefore) { _, _ in
                    Task { await viewModel.saveReminderSettings() }
                }
                Toggle(isOn: $viewModel.remindTwoHours) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("2 hours before")
                        Text("Sent about 2 hours before the appointment.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: viewModel.remindTwoHours) { _, _ in
                    Task { await viewModel.saveReminderSettings() }
                }
            }
            .disabled(viewModel.tenantId == nil || viewModel.isLoading || !authViewModel.teamAccess.isOwner)

            Section(
                footer: Text(schedulingSettingsFooter)
                .font(.caption2)
            ) {
                Picker("Time zone", selection: $viewModel.timeZoneId) {
                    ForEach(SettingsViewModel.sortedTimeZoneIdentifiers, id: \.self) { zoneId in
                        Text(zoneId).tag(zoneId)
                    }
                }
                NavigationLink("Edit availability calendar") {
                    DaysOpenCalendarSheet(viewModel: viewModel)
                }
                Button("Save calendar & time zone") {
                    Task {
                        await viewModel.saveAvailability()
                        await authViewModel.refreshTeamAccess()
                    }
                }
                .disabled(viewModel.isLoading)
                if viewModel.saveSuccess {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(AppDesign.accentGreen)
                }
            }
        }
        .appListSurface()
        .navigationTitle("Scheduling & hours")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showBusinessHoursSheet) {
            SettingsBusinessHoursSheet(viewModel: viewModel)
        }
    }

    private var schedulingSettingsFooter: String {
        if viewModel.tenantSubscriptionPlan.isCharterPlan {
            return "Hours and the availability calendar set the slots guests can pick on /book. Deposit vs no deposit is in Business settings → Booking settings."
        }
        let calNote: String
        if viewModel.bookingMode == .calendarSlots {
            calNote = "Booking type is Calendar / slots — these hours and the availability calendar power public /book times."
        } else {
            calNote = "Choose Booking type Calendar / slots in Booking settings to use this calendar for public online booking."
        }
        if viewModel.isTenantOwner && viewModel.tenantSubscriptionPlan.usesBusinessSettingsHub {
            return "\(calNote) Booking type & confirmation are in Business settings → Booking settings."
        }
        if viewModel.isTenantOwner {
            return "\(calNote) Studio booking policy is in Team settings → Booking settings."
        }
        if !viewModel.managersApproveAppointments {
            return "\(calNote) Your confirmation type is in Settings → My booking type."
        }
        return "\(calNote) Your owner sets confirmation in Team settings → Booking settings."
    }
}

private struct SettingsBusinessHoursSheet: View {
    @ObservedObject var viewModel: SettingsViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                BusinessHoursWeeklyEditor(viewModel: viewModel) {
                    await viewModel.saveBusinessHours()
                }
                .padding(16)
            }
            .appScreenBackground()
            .navigationTitle("Business hours")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Account detail (name, plan, profile photo)
private struct AccountSettingsDetailView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @ObservedObject var viewModel: SettingsViewModel
    @State private var profilePhotoPickerItem: PhotosPickerItem?
    @State private var profilePhotoCropItem: SingleImageCropSheetItem?
    @State private var showIndustryChangeAlert = false
    @State private var previousIndustryForCancel: String = ""
    @State private var isRestoringIndustry = false
    @State private var hasLoadedIndustryOnce = false

    var body: some View {
        List {
            if authViewModel.isDemoMode {
                Section {
                    Text("Account details aren’t available in demo mode.")
                        .foregroundStyle(.secondary)
                }
            } else {
                if let email = authViewModel.currentUserEmail {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Signed in as")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(email)
                                .font(.body)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if viewModel.hasProfile, viewModel.tenantId != nil {
                    Section(
                        footer: Text("Used for your account profile. Website logo is managed in Web Page Design. \(UploadImageAdvice.profile)")
                            .font(.caption2)
                    ) {
                        HStack(alignment: .center, spacing: 12) {
                            PhotosPicker(
                                selection: $profilePhotoPickerItem,
                                matching: .images,
                                photoLibrary: .shared()
                            ) {
                                ZStack(alignment: .bottomTrailing) {
                                    Group {
                                        if viewModel.profilePhotoUrl.isEmpty {
                                            Circle()
                                                .fill(Color(.secondarySystemGroupedBackground))
                                                .overlay(
                                                    Image(systemName: "person.fill")
                                                        .font(.system(size: 22))
                                                        .foregroundColor(.secondary)
                                                )
                                        } else if let url = URL(string: viewModel.profilePhotoUrl) {
                                            AsyncImage(url: url) { phase in
                                                switch phase {
                                                case .success(let image):
                                                    image
                                                        .resizable()
                                                        .scaledToFill()
                                                case .failure:
                                                    Image(systemName: "exclamationmark.triangle")
                                                        .font(.caption)
                                                        .foregroundColor(.secondary)
                                                default:
                                                    Color(.secondarySystemGroupedBackground)
                                                        .overlay(ProgressView().scaleEffect(0.7))
                                                }
                                            }
                                        } else {
                                            Circle()
                                                .fill(Color(.secondarySystemGroupedBackground))
                                        }
                                    }
                                    .frame(width: 52, height: 52)
                                    .clipShape(Circle())
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color(.separator), lineWidth: 0.5)
                                    )

                                    Image(systemName: "camera.circle.fill")
                                        .symbolRenderingMode(.multicolor)
                                        .font(.system(size: 20))
                                        .background(
                                            Circle()
                                                .fill(Color(.systemBackground))
                                                .frame(width: 16, height: 16)
                                        )
                                        .offset(x: 1, y: 1)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.isUploadingLogo)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Tap photo to change")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                if viewModel.isUploadingLogo {
                                    ProgressView()
                                        .scaleEffect(0.85)
                                }
                                if !viewModel.profilePhotoUrl.isEmpty {
                                    Button(role: .destructive) {
                                        Task {
                                            await viewModel.removeProfilePhoto()
                                            await MainActor.run {
                                                authViewModel.accountPhotoUrl = nil
                                            }
                                        }
                                    } label: {
                                        Text("Remove")
                                            .font(.caption.weight(.medium))
                                    }
                                    .disabled(viewModel.isUploadingLogo)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 2)
                    }
                }
                if viewModel.hasProfile {
                    Section(
                        header: Text("Your name"),
                        footer: Text("Your personal name as shown to clients and team members.")
                            .font(.caption2)
                    ) {
                        HStack {
                            Text("Full name")
                            Spacer(minLength: 12)
                            Text(accountNameReadOnlyLabel)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
                if viewModel.hasProfile, viewModel.isTenantOwner, viewModel.tenantId != nil {
                    Section(
                        header: Text("Business name"),
                        footer: Text("Shown in the app sidebar. Your website and Tap to Pay customer name can use different names.")
                            .font(.caption2)
                    ) {
                        TextField("Business name", text: $viewModel.businessNameDraft)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                        Button {
                            Task { await viewModel.saveBusinessName() }
                        } label: {
                            HStack {
                                Text("Save business name")
                                if viewModel.isSavingBusinessName {
                                    Spacer()
                                    ProgressView()
                                        .scaleEffect(0.9)
                                }
                            }
                        }
                        .disabled(
                            viewModel.isSavingBusinessName
                                || viewModel.businessNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                        if viewModel.businessNameSaveSuccess {
                            HStack {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(AppDesign.accentGreen)
                                Text("Business name saved")
                                    .foregroundColor(AppDesign.accentGreen)
                            }
                        }
                    }
                }
                if viewModel.hasProfile, viewModel.isTenantOwner {
                    if viewModel.tenantSubscriptionPlan.isCharterPlan {
                        Section(
                            header: Text("Industry"),
                            footer: Text("Boat / Fishing charter is a subscription plan. Your site uses the fishing charter template; industry isn’t selectable.")
                                .font(.caption2)
                        ) {
                            LabeledContent("Business type", value: BookingTemplate.charters.displayName)
                        }
                    } else {
                    Section(
                        header: Text("Industry"),
                        footer: Text("Industry controls your booking form, default services, and how template copy is auto-filled. Changing it asks for confirmation because your current services are replaced. Template choice lives in Website Design.")
                            .font(.caption2)
                    ) {
                        Picker("Industry", selection: $viewModel.selectedIndustry) {
                            ForEach(BookingTemplate.selectableCases) { template in
                                Text(template.displayName).tag(template.rawValue)
                            }
                        }
                        .onChange(of: viewModel.selectedIndustry) { oldValue, newValue in
                            guard hasLoadedIndustryOnce else { return }
                            if isRestoringIndustry {
                                isRestoringIndustry = false
                                return
                            }
                            previousIndustryForCancel = oldValue
                            showIndustryChangeAlert = true
                        }
                        if viewModel.selectedIndustry == BookingTemplate.custom.rawValue,
                           !viewModel.industryCustomLabel.isEmpty {
                            LabeledContent("Custom industry name", value: viewModel.industryCustomLabel)
                        }
                        Button(action: {
                            Task { await viewModel.applyTemplateAndSave() }
                        }) {
                            HStack {
                                Text("Save and apply to website")
                                if viewModel.isSavingService {
                                    Spacer()
                                    ProgressView()
                                        .scaleEffect(0.9)
                                }
                            }
                        }
                        .disabled(viewModel.isSavingService)
                        if viewModel.saveSuccess {
                            HStack {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(AppDesign.accentGreen)
                                Text("Saved — booking form and services applied")
                                    .foregroundColor(AppDesign.accentGreen)
                            }
                        }
                    }
                    }
                }
                if authViewModel.currentUserEmail != nil && !viewModel.hasProfile {
                    Section {
                        Text("Your business profile is still loading. Pull to refresh on Settings, or try again in a moment.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .appListSurface()
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .alert(industryChangeAlertTitle, isPresented: $showIndustryChangeAlert) {
            Button("Cancel", role: .cancel) {
                isRestoringIndustry = true
                viewModel.selectedIndustry = previousIndustryForCancel
            }
            Button("Continue") {
                Task { await viewModel.applyTemplateAndSave() }
            }
        } message: {
            Text(industryChangeAlertMessage)
        }
        .task {
            hasLoadedIndustryOnce = true
        }
        .onChange(of: profilePhotoPickerItem) { _, newItem in
            Task {
                guard let newItem else { return }
                guard let data = try? await newItem.loadTransferable(type: Data.self), !data.isEmpty,
                      let uiImage = UIImage(data: data) else {
                    await MainActor.run { profilePhotoPickerItem = nil }
                    return
                }
                await MainActor.run {
                    profilePhotoCropItem = SingleImageCropSheetItem(image: uiImage)
                    profilePhotoPickerItem = nil
                }
            }
        }
        .sheet(item: $profilePhotoCropItem, onDismiss: { profilePhotoCropItem = nil }) { item in
            UploadImagePreparationSheet(
                images: [item.image],
                advice: UploadImageAdvice.profile,
                navigationTitle: "Profile photo",
                allowedChoices: UploadCropPresetMenu.profile,
                defaultChoice: .square,
                onUseJPEGData: { dataList in
                    profilePhotoCropItem = nil
                    guard let data = dataList.first else { return }
                    Task {
                        await viewModel.uploadProfilePhoto(imageData: data)
                        await MainActor.run {
                            let trimmed = viewModel.profilePhotoUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                            authViewModel.accountPhotoUrl = trimmed.isEmpty ? nil : trimmed
                        }
                    }
                }
            )
        }
    }

    private var accountNameReadOnlyLabel: String {
        let trimmed = viewModel.accountDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let authName = authViewModel.currentUserDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !authName.isEmpty {
            return authName
        }
        return "—"
    }

    private var industryChangeAlertTitle: String {
        let name = BookingTemplate.displayLabel(
            forIndustryRaw: viewModel.selectedIndustry,
            customLabel: viewModel.industryCustomLabel
        )
        return "Switch to \(name)?"
    }

    private var industryChangeAlertMessage: String {
        guard let template = BookingTemplate(rawValue: viewModel.selectedIndustry) else {
            return "Your booking form and services will update to match this industry. Website templates in Website Design follow the industry you set here."
        }
        switch template {
        case .custom:
            let customName = viewModel.industryCustomLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let modeLabel = customName.isEmpty ? "Custom" : customName
            return """
            You're entering \(modeLabel) mode.

            • Booking form switches to a generic field set (editable in Website Design).
            • Your current services are removed and replaced with four generic starter services.

            You can customize everything after saving.
            """
        default:
            let label = template.displayName
            return """
            You're entering \(label) mode.

            • Booking form switches to fields for this industry (editable afterward).
            • Your current services are removed and replaced with starter services for \(label).
            • Website Design → Website templates only shows options that match this industry.

            Tap Continue to apply, or Cancel to keep your previous type.
            """
        }
    }
}

// MARK: - Days open calendar sheet
struct DaysOpenCalendarSheet: View {
    @ObservedObject var viewModel: SettingsViewModel
    @State private var displayDate = Date()
    @State private var dayDraft: Date?
    @Environment(\.dismiss) var dismiss

    private var monthYearText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: displayDate)
    }

    private var calendarDays: [Date?] {
        let cal = Calendar.current
        guard let range = cal.range(of: .day, in: .month, for: displayDate),
              let first = cal.date(from: cal.dateComponents([.year, .month], from: displayDate)) else { return [] }
        let weekday = cal.component(.weekday, from: first) - 1
        let count = range.count
        var out: [Date?] = Array(repeating: nil, count: weekday)
        for day in 1...count {
            if let d = cal.date(byAdding: .day, value: day - 1, to: first) {
                out.append(d)
            }
        }
        while out.count % 7 != 0 { out.append(nil) }
        return out
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 20) {
                    Text("Open hours follow weekly shop hours. Tap a day to take the whole day off or block part of the day.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 24)
                        .padding(.top, 8)

                    HStack {
                        Button(action: previousMonth) {
                            Image(systemName: "chevron.left")
                                .font(.body.weight(.semibold))
                        }
                        Text(monthYearText)
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                        Button(action: nextMonth) {
                            Image(systemName: "chevron.right")
                                .font(.body.weight(.semibold))
                        }
                    }
                    .padding(.horizontal, 24)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 7), spacing: 8) {
                        ForEach(Array(["S", "M", "T", "W", "T", "F", "S"].enumerated()), id: \.offset) { _, label in
                            Text(label)
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(.secondary)
                                .frame(height: 20)
                        }
                        ForEach(Array(calendarDays.enumerated()), id: \.offset) { _, dateOpt in
                            if let date = dateOpt {
                                CalendarDateCell(
                                    date: date,
                                    isBlocked: viewModel.isDateBlocked(date),
                                    isPartialBlock: viewModel.hasPartialBlocks(on: date),
                                    isAvailable: false,
                                    isToday: Calendar.current.isDateInToday(date)
                                ) {
                                    dayDraft = date
                                }
                            } else {
                                Color.clear
                                    .frame(height: 40)
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)

                    VStack(alignment: .leading, spacing: 6) {
                        legendRow(color: Color.red.opacity(0.3), text: "Full day off")
                        legendRow(color: AppDesign.statusPending.opacity(0.35), text: "Part of day blocked")
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                }
            }
            .appScreenBackground()
            .navigationTitle("Availability calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Task {
                            await viewModel.saveAvailability()
                            dismiss()
                        }
                    }
                }
            }
            .sheet(item: Binding(
                get: { dayDraft.map { DayEditIdent(date: $0) } },
                set: { dayDraft = $0?.date }
            )) { wrap in
                DayAvailabilityEditSheet(date: wrap.date, viewModel: viewModel)
            }
        }
        .onAppear {
            displayDate = Date()
        }
    }

    private func legendRow(color: Color, text: String) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 4)
                .fill(color)
                .frame(width: 16, height: 16)
            Text(text)
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private func previousMonth() {
        if let d = Calendar.current.date(byAdding: .month, value: -1, to: displayDate) {
            displayDate = d
        }
    }

    private func nextMonth() {
        if let d = Calendar.current.date(byAdding: .month, value: 1, to: displayDate) {
            displayDate = d
        }
    }
}

private struct DayEditIdent: Identifiable {
    let date: Date
    var id: TimeInterval { date.timeIntervalSince1970 }
}

// MARK: - Day off / partial block editor
private struct DayAvailabilityEditSheet: View {
    let date: Date
    @ObservedObject var viewModel: SettingsViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var startDate: Date
    @State private var endDate: Date

    init(date: Date, viewModel: SettingsViewModel) {
        self.date = date
        self.viewModel = viewModel
        let cal = Calendar.current
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        let two = cal.date(bySettingHour: 14, minute: 0, second: 0, of: date) ?? date
        _startDate = State(initialValue: noon)
        _endDate = State(initialValue: two)
    }

    private var titleText: String {
        let f = DateFormatter()
        f.dateStyle = .medium
        return f.string(from: date)
    }

    private var isDayOff: Bool {
        viewModel.isDateBlocked(date)
    }

    private var partials: [BlockedTimeRange] {
        viewModel.blockedTimeRanges(on: date)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Day off (closed all day)", isOn: Binding(
                        get: { isDayOff },
                        set: { viewModel.setFullDayBlocked(date, blocked: $0) }
                    ))
                } footer: {
                    Text("Shop weekly hours still apply on other days. Blocks only change this date.")
                        .font(.caption2)
                }

                if !isDayOff {
                    Section {
                        if partials.isEmpty {
                            Text("No partial blocks")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(partials) { block in
                                HStack {
                                    Text(block.summaryLine)
                                    Spacer()
                                    Button(role: .destructive) {
                                        viewModel.removeBlockedTimeRange(id: block.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    } header: {
                        Text("Blocked times")
                    }

                    Section {
                        DatePicker("Start", selection: $startDate, displayedComponents: .hourAndMinute)
                        DatePicker("End", selection: $endDate, displayedComponents: .hourAndMinute)
                        Button("Add blocked time") {
                            let s = minutes(from: startDate)
                            let e = minutes(from: endDate)
                            guard e > s else { return }
                            viewModel.addBlockedTimeRange(on: date, startMinutes: s, endMinutes: e)
                        }
                    } header: {
                        Text("Block part of day")
                    } footer: {
                        Text("Clients cannot book starts that overlap this range. Open hours still come from weekly shop hours.")
                            .font(.caption2)
                    }
                }
            }
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func minutes(from d: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}

struct CalendarDateCell: View {
    let date: Date
    let isBlocked: Bool
    var isPartialBlock: Bool = false
    let isAvailable: Bool
    let isToday: Bool
    let onTap: () -> Void

    private var dayNumber: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "d"
        return formatter.string(from: date)
    }

    var body: some View {
        Button(action: onTap) {
            Text(dayNumber)
                .font(.caption.weight(isToday ? .bold : .medium))
                .frame(width: 36, height: 36)
                .background(backgroundColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isToday ? AppDesign.brandDark : Color.clear, lineWidth: 2)
                )
                .foregroundColor(foregroundColor)
                .cornerRadius(8)
                .strikethrough(isBlocked, color: .primary)
        }
        .buttonStyle(.plain)
    }

    private var backgroundColor: Color {
        if isBlocked { return Color.red.opacity(0.3) }
        if isPartialBlock { return AppDesign.statusPending.opacity(0.35) }
        if isAvailable { return AppDesign.accentGreen.opacity(0.4) }
        if isToday { return AppDesign.searchBackground }
        return Color.clear
    }

    private var foregroundColor: Color {
        if isBlocked { return .secondary }
        return .primary
    }
}
