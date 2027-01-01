import Foundation
import Combine
import FirebaseAuth
import FirebaseFirestore

class ClientsViewModel: ObservableObject {
    @Published var clients: [Client] = []
    @Published var isLoading = false
    
    private let firebaseService = FirebaseService()
    
    func loadClients(isDemoMode: Bool = false, sessionStore: TenantSessionStore? = nil) async {
        await MainActor.run { isLoading = true }
        
        if isDemoMode {
            if let sessionStore, sessionStore.isDemoSession {
                await MainActor.run {
                    clients = sessionStore.customers
                    isLoading = false
                }
                return
            }
            await MainActor.run {
                clients = []
                isLoading = false
            }
            return
        }
        
        do {
            guard Auth.auth().currentUser?.uid != nil else {
                await MainActor.run { isLoading = false }
                return
            }

            if let sessionStore {
                await sessionStore.ensureSessionLoaded(isDemoMode: false)
                await sessionStore.loadCustomersIfNeeded(force: false, isDemoMode: false)
                await MainActor.run {
                    clients = sessionStore.customers
                    isLoading = false
                }
                return
            }

            guard let uid = Auth.auth().currentUser?.uid else {
                await MainActor.run { isLoading = false }
                return
            }
            let profile = try await firebaseService.fetchProviderProfile(uid: uid)
            if let tid = profile?.tenantId {
                let fetched = try await firebaseService.fetchTenantCustomers(tenantId: tid)
                await MainActor.run {
                    clients = fetched
                    isLoading = false
                }
            } else {
                let fetched = try await firebaseService.fetchClients()
                await MainActor.run {
                    clients = fetched
                    isLoading = false
                }
            }
        } catch {
            await MainActor.run { isLoading = false }
            print("Error loading clients: \(error)")
        }
    }

    func refreshClients(isDemoMode: Bool = false, sessionStore: TenantSessionStore? = nil) async {
        sessionStore?.invalidateCustomers()
        await loadClients(isDemoMode: isDemoMode, sessionStore: sessionStore)
    }
    
    /// Creates a customer; returns document id for navigation.
    func createClient(_ client: Client) async throws -> String {
        guard let uid = Auth.auth().currentUser?.uid else {
            throw NSError(
                domain: "ClientsViewModel",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "You must be signed in to add a customer."]
            )
        }
        let profile = try await firebaseService.fetchProviderProfile(uid: uid)
        if let tid = profile?.tenantId {
            let docId = Self.tenantCustomerDocumentId(email: client.email, phone: client.phone)
            try await firebaseService.upsertTenantCustomer(
                tenantId: tid,
                customerId: docId,
                name: client.name,
                email: client.email,
                phone: client.phone,
                instagramUsername: client.instagramUsername
            )
            await syncSmsThreadNames(phone: client.phone, name: client.name)
            await loadClients()
            return docId
        }
        let legacyId = try await firebaseService.createClient(client)
        await loadClients()
        return legacyId
    }

    /// Delete from the Clients list (the client page deletes through its own view model).
    func deleteClient(_ clientId: String, sessionStore: TenantSessionStore) async throws {
        guard let tid = sessionStore.tenantId else { return }
        try await firebaseService.deleteTenantCustomer(tenantId: tid, customerId: clientId)
        await MainActor.run {
            clients.removeAll { $0.id == clientId }
            sessionStore.invalidateCustomers()
        }
    }

    static func tenantCustomerDocumentId(email: String, phone: String?) -> String {
        let digits = PhoneFormatting.digits(from: PhoneFormatting.normalizedForStorage(phone) ?? "")
        if digits.count >= 10 { return String(digits.suffix(10)) }
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normalizedEmail.isEmpty {
            let safe = normalizedEmail.replacingOccurrences(
                of: "[^a-z0-9]+",
                with: "_",
                options: .regularExpression
            )
            return String(safe.prefix(120))
        }
        return UUID().uuidString
    }

    /// Customer whose phone matches (last 10 digits), if any.
    static func clientMatchingPhone(in clients: [Client], phone: String) -> Client? {
        guard let target = PhoneFormatting.last10Digits(from: phone) else { return nil }
        return clients.first { client in
            PhoneFormatting.last10Digits(from: client.phone) == target
        }
    }

    /// Generic labels that are not real contact names — show the phone until a name is saved.
    static func isPlaceholderContactName(_ raw: String) -> Bool {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "customer", "client", "guest":
            return true
        default:
            return false
        }
    }

    /// Prefer a saved customer's name over a phone-only SMS thread title.
    static func displayName(stored: String, phone: String, clients: [Client]) -> String {
        if let match = clientMatchingPhone(in: clients, phone: phone) {
            let name = match.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !isPlaceholderContactName(name) { return name }
        }
        let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, !isPlaceholderContactName(trimmed) { return trimmed }
        return PhoneFormatting.displayUS(phone)
    }

    /// Best matching saved customer, or a lightweight client for message/request phone contacts.
    func resolveClient(name: String, phone: String) -> Client {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName: String = {
            if !trimmedName.isEmpty, !Self.isPlaceholderContactName(trimmedName) {
                return trimmedName
            }
            return PhoneFormatting.displayUS(phone)
        }()
        let dig = PhoneFormatting.digits(from: phone)
        if dig.count >= 10 {
            let suffix = String(dig.suffix(10))
            if let match = clients.first(where: {
                let p = PhoneFormatting.digits(from: $0.phone ?? "")
                return p.count >= 10 && String(p.suffix(10)) == suffix
            }) {
                return match
            }
            let stored = PhoneFormatting.normalizedForStorage(phone) ?? phone
            return Client(
                id: suffix,
                name: displayName,
                email: "",
                phone: stored
            )
        }
        if !trimmedName.isEmpty,
           let match = clients.first(where: {
               $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trimmedName.lowercased()
           }) {
            return match
        }
        return Client(
            id: UUID().uuidString,
            name: displayName,
            email: "",
            phone: phone.isEmpty ? nil : phone
        )
    }

    func updateClient(_ clientId: String, updates: [String: Any]) async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        do {
            let profile = try await firebaseService.fetchProviderProfile(uid: uid)
            let existingPhone = clients.first(where: { $0.id == clientId })?.phone
            if let tid = profile?.tenantId {
                let before = clients.first(where: { $0.id == clientId })
                var updates = updates
                if updates["name"] != nil || updates["email"] != nil || updates["phone"] != nil {
                    // Marks a shop edit so the server copies it onto this client's bookings.
                    updates["contactEditedAt"] = FieldValue.serverTimestamp()
                }
                try await firebaseService.updateTenantCustomer(tenantId: tid, customerId: clientId, updates: updates)
                // Keep bookings' copy of the contact in step (calendar, booking details, reminder texts).
                if updates["name"] != nil || updates["email"] != nil || updates["phone"] != nil {
                    let changed = (try? await firebaseService.syncCustomerContactToBookings(
                        tenantId: tid,
                        customerId: clientId,
                        oldEmail: before?.email,
                        oldPhone: before?.phone,
                        name: (updates["name"] as? String) ?? before?.name ?? "",
                        email: (updates["email"] as? String) ?? before?.email ?? "",
                        phone: (updates["phone"] as? String) ?? before?.phone
                    )) ?? 0
                    if changed > 0 { NotificationCenter.default.post(name: .bookingContactsChanged, object: nil) }
                }
            } else {
                try await firebaseService.updateClient(clientId, updates: updates)
            }
            if let name = updates["name"] as? String {
                let phone = (updates["phone"] as? String) ?? existingPhone
                await syncSmsThreadNames(phone: phone, name: name)
            }
            await loadClients()
        } catch {
            print("Error updating client: \(error)")
        }
    }

    private func syncSmsThreadNames(phone: String?, name: String) async {
        do {
            try await firebaseService.updateSmsThreadsClientName(phone: phone, name: name)
        } catch {
            print("Error syncing SMS thread names: \(error)")
        }
    }
}

