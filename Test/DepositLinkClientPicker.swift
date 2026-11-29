//
//  DepositLinkClientPicker.swift
//  Who a deposit / pay link is for: an existing client, a new client (saved to Clients),
//  or a guest (this link only). The name goes on the payment so Payments and Stripe show it.
//

import SwiftUI

enum DepositLinkClientChoice: Equatable {
    case client(id: String, name: String, phone: String?)
    case newClient(name: String, phone: String, email: String)
    case guest(name: String)

    var name: String {
        switch self {
        case .client(_, let name, _), .newClient(let name, _, _), .guest(let name): return name
        }
    }

    var tag: String {
        switch self {
        case .client: return "Client on file"
        case .newClient: return "New client · saved to Clients"
        case .guest(let name):
            return name.isEmpty ? "No name? They enter it when they pay" : "This link only · not saved to Clients"
        }
    }

    /// Phone for "Send in Messages" (opens that client's thread).
    var phone: String? {
        switch self {
        case .client(_, _, let phone): return phone
        case .newClient(_, let phone, _): return phone.isEmpty ? nil : phone
        case .guest: return nil
        }
    }

    /// `customer` for createDepositLink; nil means the pay page asks for the client's name.
    var payload: [String: Any]? {
        switch self {
        case .client(let id, _, _):
            return ["id": id]
        case .newClient(let name, let phone, let email):
            var out: [String: Any] = ["name": name, "save": true]
            if !phone.isEmpty { out["phone"] = phone }
            if !email.isEmpty { out["email"] = email }
            return out
        case .guest(let name):
            return name.isEmpty ? nil : ["name": name]
        }
    }
}

struct DepositLinkClientField: View {
    let clients: [Client]
    @Binding var choice: DepositLinkClientChoice?
    /// Payments "Add name" shows a few clients before anything is typed.
    var showsRecentClients = false
    var showsLabel = true
    /// Guest card subtitle when no name is typed (deposit links: the client types it when paying).
    var guestEmptyHint: String? = nil
    /// Guest card subtitle once a name is typed.
    var guestNamedHint: String? = nil

    @State private var query = ""
    @State private var addingNew = false
    @State private var newName = ""
    @State private var newPhone = ""
    @State private var newEmail = ""
    @FocusState private var focus: Field?

    private enum Field { case search, newName, newPhone, newEmail, guestName }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [Client] {
        let q = trimmedQuery.lowercased()
        guard !q.isEmpty else { return [] }
        let digits = PhoneFormatting.digits(from: q)
        return clients.filter { client in
            client.id != nil && (client.name.lowercased().contains(q)
                || (digits.count >= 3 && PhoneFormatting.digits(from: client.phone ?? "").contains(digits)))
        }
        .prefix(5)
        .map { $0 }
    }

    private var newEmailLooksOK: Bool {
        let e = newEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        return e.isEmpty || (e.contains("@") && e.contains(".") && !e.contains(" "))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsLabel {
                Text("Client")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppDesign.textSecondary)
            }
            if addingNew {
                newClientForm
            } else if let choice {
                chosenRow(choice)
            } else {
                searchArea
            }
        }
    }

    private var isGuest: Bool {
        if case .guest = choice { return true }
        return false
    }

    /// Guest name typed right in the chosen card.
    private var guestNameBinding: Binding<String> {
        Binding(
            get: { choice?.name ?? "" },
            set: { choice = .guest(name: String($0.prefix(80))) }
        )
    }

    private func chosenRow(_ choice: DepositLinkClientChoice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            chosenHeader(choice)
            if isGuest {
                TextField("Guest name (optional)", text: guestNameBinding)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .textContentType(.name)
                    .focused($focus, equals: .guestName)
                    .submitLabel(.done)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 40)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AppDesign.background))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppDesign.chipBorder, lineWidth: 1))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppDesign.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppDesign.chipBorder, lineWidth: 1))
    }

    private func chosenHeader(_ choice: DepositLinkClientChoice) -> some View {
        HStack(spacing: 12) {
            Image(systemName: {
                switch choice {
                case .client: return "person.crop.circle.fill"
                case .newClient: return "person.crop.circle.badge.plus"
                case .guest: return "person.crop.circle.badge.questionmark"
                }
            }())
            .font(.title2)
            .foregroundStyle(AppDesign.brandWarm)
            VStack(alignment: .leading, spacing: 2) {
                Text(isGuest ? "Guest" : choice.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppDesign.textPrimary)
                Text(!isGuest ? choice.tag : choice.name.isEmpty ? (guestEmptyHint ?? choice.tag) : (guestNamedHint ?? choice.tag))
                    .font(.caption)
                    .foregroundStyle(AppDesign.textSecondary)
            }
            Spacer()
            Button("Change") {
                self.choice = nil
                query = ""
                focus = .search
            }
            .font(.subheadline.weight(.medium))
        }
    }

    private var searchArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(AppDesign.textSecondary)
                TextField("Search or type a name", text: $query)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .search)
                    .submitLabel(.done)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AppDesign.cardBackground))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppDesign.chipBorder, lineWidth: 1))

            if trimmedQuery.isEmpty {
                HStack(spacing: 10) {
                    optionChip("New client", systemImage: "plus") {
                        newName = ""
                        addingNew = true
                        focus = .newName
                    }
                    optionChip("Guest", systemImage: "person") {
                        choice = .guest(name: "")
                        focus = .guestName
                    }
                }
                if showsRecentClients, !recentClients.isEmpty {
                    Text("Clients")
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary)
                        .padding(.top, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(recentClients.enumerated()), id: \.offset) { index, client in
                            clientRow(client)
                            if index < recentClients.count - 1 { Divider() }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppDesign.cardBackground))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppDesign.chipBorder, lineWidth: 1))
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(matches, id: \.id) { client in
                        clientRow(client)
                        Divider()
                    }
                    Button {
                        newName = trimmedQuery
                        addingNew = true
                        focus = .newPhone
                    } label: {
                        Label("Add \u{201C}\(trimmedQuery)\u{201D} as a new client", systemImage: "person.crop.circle.badge.plus")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppDesign.brandWarm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 12)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                    Button {
                        choice = .guest(name: trimmedQuery)
                        focus = nil
                    } label: {
                        Label("Use \u{201C}\(trimmedQuery)\u{201D} as a guest", systemImage: "tag")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 12)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppDesign.cardBackground))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppDesign.chipBorder, lineWidth: 1))
            }
        }
    }

    private var recentClients: [Client] {
        clients.filter { $0.id != nil && !$0.name.isEmpty }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .prefix(5)
            .map { $0 }
    }

    private func clientRow(_ client: Client) -> some View {
        Button {
            choice = .client(id: client.id ?? "", name: client.name, phone: client.phone)
            focus = nil
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(client.name)
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.textPrimary)
                if let phone = client.phone, !phone.isEmpty {
                    Text(PhoneFormatting.displayUS(phone))
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 9)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func optionChip(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.bordered)
        .tint(AppDesign.brandWarm)
    }

    private var newClientForm: some View {
        VStack(spacing: 10) {
            TextField("Name", text: $newName)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .textContentType(.name)
                .focused($focus, equals: .newName)
                .textFieldStyle(.roundedBorder)
            TextField("Phone (optional)", text: $newPhone)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .focused($focus, equals: .newPhone)
                .textFieldStyle(.roundedBorder)
            TextField("Email (optional)", text: $newEmail)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.emailAddress)
                .focused($focus, equals: .newEmail)
                .textFieldStyle(.roundedBorder)
            if !newEmailLooksOK {
                Text("Check the email address.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Cancel") {
                    addingNew = false
                    focus = .search
                }
                .foregroundStyle(AppDesign.textSecondary)
                Spacer()
                Button("Save and use") {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    choice = .newClient(
                        name: name,
                        phone: newPhone.trimmingCharacters(in: .whitespacesAndNewlines),
                        email: newEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                    addingNew = false
                    focus = nil
                }
                .fontWeight(.semibold)
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 || !newEmailLooksOK)
            }
            .font(.subheadline)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppDesign.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppDesign.chipBorder, lineWidth: 1))
    }
}
