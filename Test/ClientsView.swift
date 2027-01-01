import SwiftUI
import UIKit

struct ClientsView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var sessionStore: TenantSessionStore
    @StateObject private var viewModel = ClientsViewModel()
    @State private var searchText = ""
    @State private var navPath: [String] = []
    @State private var showingAddCustomer = false
    @State private var alertMessage: String?
    /// Book or Edit picked from the hold-down menu, for the client page about to open.
    @State private var pendingAction: (clientId: String, action: ClientProfileAction)?
    @State private var clientToDelete: Client?
    var drawerState: DrawerState
    let sectionTitle: String

    var body: some View {
        NavigationStack(path: $navPath) {
            VStack(spacing: 0) {
                // Add Customer button
                Button {
                    if authViewModel.isDemoMode {
                        alertMessage = "Adding customers is not available in demo mode."
                    } else {
                        showingAddCustomer = true
                    }
                } label: {
                    HStack {
                        Image(systemName: "plus")
                        Text("Add Customer")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(AppDesign.brandDark)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)

                AppSearchField(placeholder: "Search clients...", text: $searchText)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)

                if viewModel.isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(alphabeticalSections, id: \.letter) { section in
                            Section(header: sectionHeader(section.letter)) {
                                ForEach(section.clients) { client in
                                    if let clientId = client.id {
                                        // The row draws its own arrow, so the link sits behind it invisibly
                                        // instead of adding the list's second arrow.
                                        ZStack {
                                            ClientRow(client: client)
                                            NavigationLink(value: clientId) { EmptyView() }
                                                .opacity(0)
                                        }
                                        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .contextMenu { holdMenu(for: client, id: clientId) }
                                    } else {
                                        ClientRow(client: client)
                                    }
                                }
                                // The row is already a card, so the list's own white band and divider
                                // lines behind it only show up as rough edges on wide screens.
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(AppDesign.background)
                    .refreshable {
                        await viewModel.refreshClients(
                            isDemoMode: authViewModel.isDemoMode,
                            sessionStore: sessionStore
                        )
                        openPendingCustomerProfileIfNeeded()
                    }
                }
            }
            .appScreenBackground()
            .appNavigationChrome()
            .navigationTitle(sectionTitle)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: { drawerState.isOpen = true }) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(AppDesign.textPrimary)
                    }
                }
            }
            .navigationDestination(for: String.self) { clientId in
                if let client = viewModel.clients.first(where: { $0.id == clientId }) {
                    ClientProfileView(
                        client: client,
                        clientsViewModel: viewModel,
                        drawerState: drawerState,
                        openOnAppear: pendingAction?.clientId == clientId ? pendingAction?.action : nil
                    )
                } else {
                    ContentUnavailableView("Customer not found", systemImage: "person.crop.circle.badge.questionmark")
                }
            }
            .task {
                await viewModel.loadClients(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                openPendingCustomerProfileIfNeeded()
            }
            .onChange(of: drawerState.customersDetailClientId) { _, _ in
                openPendingCustomerProfileIfNeeded()
            }
            .sheet(isPresented: $showingAddCustomer) {
                AddCustomerSheet(viewModel: viewModel) { customerId in
                    showingAddCustomer = false
                    navPath.append(customerId)
                }
            }
            .onChange(of: navPath) { _, path in
                if path.isEmpty { pendingAction = nil }
            }
            .alert(
                "Delete \(clientToDelete?.displayName ?? "client")?",
                isPresented: Binding(
                    get: { clientToDelete != nil },
                    set: { if !$0 { clientToDelete = nil } }
                ),
                presenting: clientToDelete
            ) { client in
                Button("Delete client", role: .destructive) { delete(client) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("They're removed from your Clients, along with their notes. Bookings, payments and messages stay. This can't be undone.")
            }
            .alert("Customers", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("OK", role: .cancel) { alertMessage = nil }
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    @ViewBuilder
    private func holdMenu(for client: Client, id: String) -> some View {
        let phone = (client.phone ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        Button { open(id, .book) } label: { Label("Book", systemImage: "calendar.badge.plus") }
        if PhoneFormatting.digits(from: phone).count >= 10 {
            Button {
                drawerState.openExistingMessagesThread(phone: phone, clientName: client.name)
            } label: { Label("Message", systemImage: "message") }
            Button {
                let number = PhoneFormatting.e164US(phone) ?? PhoneFormatting.digits(from: phone)
                if let url = URL(string: "tel:\(number)") { UIApplication.shared.open(url) }
            } label: { Label("Call", systemImage: "phone") }
            Button {
                UIPasteboard.general.string = PhoneFormatting.displayUS(phone)
            } label: { Label("Copy number", systemImage: "doc.on.doc") }
        }
        Button { open(id, .edit) } label: { Label("Edit", systemImage: "pencil") }
        Divider()
        Button(role: .destructive) {
            if authViewModel.isDemoMode {
                alertMessage = "Deleting customers is not available in demo mode."
            } else {
                clientToDelete = client
            }
        } label: { Label("Delete client", systemImage: "trash") }
    }

    private func open(_ clientId: String, _ action: ClientProfileAction) {
        pendingAction = (clientId, action)
        navPath = [clientId]
    }

    private func delete(_ client: Client) {
        guard let id = client.id else { return }
        Task {
            do {
                try await viewModel.deleteClient(id, sessionStore: sessionStore)
            } catch {
                await MainActor.run { alertMessage = error.localizedDescription }
            }
        }
    }

    private func openPendingCustomerProfileIfNeeded() {
        guard !viewModel.isLoading else { return }
        guard let clientId = drawerState.customersDetailClientId?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !clientId.isEmpty else { return }
        drawerState.customersDetailClientId = nil
        guard viewModel.clients.contains(where: { $0.id == clientId }) else { return }
        navPath = [clientId]
    }

    private var filteredClients: [Client] {
        if searchText.isEmpty {
            return viewModel.clients
        }
        return viewModel.clients.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.email.localizedCaseInsensitiveContains(searchText) ||
            (PhoneFormatting.digits(from: $0.phone ?? "").contains(PhoneFormatting.digits(from: searchText)))
        }
    }

    private var alphabeticalSections: [(letter: String, clients: [Client])] {
        let grouped = Dictionary(grouping: filteredClients) { client in
            let first = client.displayName.prefix(1).uppercased()
            return first.rangeOfCharacter(from: .letters) == nil ? "#" : String(first)
        }
        return grouped.keys.sorted().map { letter in
            (letter: letter, clients: grouped[letter] ?? [])
        }
    }

    private func sectionHeader(_ letter: String) -> some View {
        Text(letter)
            .font(.title2.weight(.bold))
            .foregroundColor(.secondary)
    }
}

private struct AddCustomerSheet: View {
    @ObservedObject var viewModel: ClientsViewModel
    var onCreated: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var email = ""
    @State private var phone = ""
    @State private var instagram = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var canSave: Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = PhoneFormatting.digits(from: phone)
        // Only a name is needed. A half-typed phone or email is still a mistake.
        return !trimmedName.isEmpty
            && (digits.isEmpty || digits.count >= 10)
            && (trimmedEmail.isEmpty || trimmedEmail.contains("@"))
            && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .textContentType(.name)
                    TextField("Email", text: $email)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                    TextField("(555) 123-4567", text: Binding(
                        get: { phone },
                        set: { phone = PhoneFormatting.formatAsYouType($0) }
                    ))
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    TextField("Instagram handle", text: $instagram)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Add Customer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPhone = PhoneFormatting.normalizedForStorage(phone)
        guard !trimmedName.isEmpty else {
            errorMessage = "Enter the customer's name."
            return
        }
        isSaving = true
        errorMessage = nil
        let client = Client(
            name: trimmedName,
            email: trimmedEmail,
            phone: normalizedPhone,
            instagramUsername: Client.cleanInstagramHandle(instagram)
        )
        Task {
            do {
                let customerId = try await viewModel.createClient(client)
                await MainActor.run {
                    isSaving = false
                    onCreated(customerId)
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    isSaving = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

struct ClientRow: View {
    let client: Client

    var body: some View {
        HStack(spacing: 12) {
            AppAvatarView(
                accountPhotoURL: nil,
                displayNameFallback: client.displayName,
                size: 44
            )
            VStack(alignment: .leading, spacing: 4) {
                Text(client.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppDesign.textPrimary)
                if let phone = client.phone, !phone.isEmpty,
                   PhoneFormatting.displayUS(phone) != client.displayName {
                    Text(PhoneFormatting.displayUS(phone))
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary)
                }
                if !client.email.isEmpty {
                    Text(client.email)
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppDesign.textSecondary.opacity(0.6))
        }
        .padding(14)
        .appCard()
        .padding(.vertical, 4)
    }
}
