import Foundation
import Combine
import FirebaseFunctions

class MessagesViewModel: ObservableObject {
    @Published var threadSummaries: [SmsThreadSummary] = []
    @Published var messages: [String: [Message]] = [:]
    @Published var composeClients: [Client] = []
    @Published var smsQuickPresets: [String] = []
    @Published var lastError: String?
    @Published var isSending = false

    private let firebaseService = FirebaseService()
    private let functions = Functions.functions(region: Constants.Firebase.cloudFunctionsRegion)
    private var activeMessageThreadId: String?
    private var smsThreadsCancellable: AnyCancellable?

    var threads: [String] {
        threadSummaries.map(\.threadId)
    }

    /// Permanently deletes conversations (and their messages) on the server. Returns true on success.
    func deleteThreads(_ threadIds: [String]) async -> Bool {
        let ids = Array(Set(threadIds)).filter { !$0.isEmpty }
        guard !ids.isEmpty else { return true }
        do {
            _ = try await functions.httpsCallable("deleteSmsThreads").call(["threadIds": ids])
            // The live list updates on its own; drop them now so the rows go immediately.
            threadSummaries.removeAll { ids.contains($0.threadId) }
            return true
        } catch {
            lastError = FirebaseFunctionsErrorHelper.message(from: error)
            return false
        }
    }

    func loadThreads(isDemoMode: Bool = false, sessionStore: TenantSessionStore? = nil) async {
        if isDemoMode {
            if let sessionStore, sessionStore.isDemoSession {
                await MainActor.run {
                    threadSummaries = sessionStore.smsThreads
                    lastError = nil
                }
                return
            }
            await MainActor.run {
                threadSummaries = []
            }
            return
        }
        if let sessionStore {
            await sessionStore.refreshSmsThreads(isDemoMode: false)
            await MainActor.run {
                threadSummaries = sessionStore.smsThreads
                lastError = nil
            }
            return
        }
        do {
            let fetched = try await firebaseService.fetchAllThreads()
            await MainActor.run {
                threadSummaries = fetched
                lastError = nil
            }
        } catch {
            print("Error loading threads: \(error)")
            await MainActor.run {
                lastError = error.localizedDescription
            }
        }
    }

    /// Binds to `TenantSessionStore.smsThreads` — session owns the Firestore listener.
    func startThreadsListening(isDemoMode: Bool = false, sessionStore: TenantSessionStore? = nil) {
        smsThreadsCancellable?.cancel()
        smsThreadsCancellable = nil

        if isDemoMode {
            if let sessionStore, sessionStore.isDemoSession {
                threadSummaries = sessionStore.smsThreads
                smsThreadsCancellable = sessionStore.$smsThreads
                    .receive(on: RunLoop.main)
                    .sink { [weak self] summaries in
                        self?.threadSummaries = summaries
                    }
                return
            }
            threadSummaries = []
            return
        }

        guard let sessionStore else {
            // Fallback for callers that omit the store — keep prior behavior.
            firebaseService.startThreadsListener(
                onUpdate: { [weak self] summaries in
                    Task { @MainActor in
                        self?.threadSummaries = summaries
                    }
                },
                onError: { [weak self] errorMessage in
                    print("Threads listener error: \(errorMessage)")
                    Task { @MainActor in
                        self?.lastError = errorMessage
                    }
                }
            )
            return
        }

        sessionStore.startSmsThreadsListening(isDemoMode: false)
        threadSummaries = sessionStore.smsThreads
        smsThreadsCancellable = sessionStore.$smsThreads
            .receive(on: RunLoop.main)
            .sink { [weak self] summaries in
                self?.threadSummaries = summaries
            }
    }

    /// Stops observing the session store. Does **not** tear down the session listener
    /// (Activity / Dashboard still need live SMS for the bell).
    func stopThreadsListening() {
        smsThreadsCancellable?.cancel()
        smsThreadsCancellable = nil
    }

    func loadSmsQuickPresets(isDemoMode: Bool = false, sessionStore: TenantSessionStore? = nil) async {
        if isDemoMode {
            await MainActor.run {
                smsQuickPresets = ManagerSettingsViewModel.defaultQuickReplyPresets
            }
            return
        }
        if let sessionStore {
            await sessionStore.loadTeamMembersIfNeeded(force: false, isDemoMode: false)
            await MainActor.run {
                smsQuickPresets = sessionStore.smsQuickPresets
            }
            return
        }
        do {
            let result = try await functions.httpsCallable("listTenantMembers").call([:])
            guard let data = result.data as? [String: Any] else { return }
            let quick = (data["smsQuickPresets"] as? [String])?
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty } ?? []
            await MainActor.run {
                smsQuickPresets = quick.isEmpty
                    ? ManagerSettingsViewModel.defaultQuickReplyPresets
                    : quick
            }
        } catch {
            print("Error loading SMS quick presets: \(error)")
        }
    }

    func loadComposeClients(isDemoMode: Bool = false, sessionStore: TenantSessionStore? = nil) async {
        if isDemoMode {
            if let sessionStore, sessionStore.isDemoSession {
                await MainActor.run {
                    composeClients = sessionStore.customers
                }
                return
            }
            await MainActor.run {
                composeClients = []
            }
            return
        }
        do {
            let clients = try await firebaseService.fetchCurrentTenantCustomers()
            let sorted = clients.sorted { a, b in
                a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
            await MainActor.run {
                composeClients = sorted
            }
        } catch {
            print("Error loading compose clients: \(error)")
        }
    }

    func loadMessages(for threadId: String, isDemoMode: Bool = false, sessionStore: TenantSessionStore? = nil) async -> [Message] {
        if isDemoMode {
            if let sessionStore, sessionStore.isDemoSession {
                let normalizedId = PhoneFormatting.smsThreadId(threadId)
                let fetched = sessionStore.demoMessages(for: normalizedId)
                await MainActor.run {
                    messages[normalizedId] = fetched
                }
                return fetched
            }
            return []
        }
        let normalizedId = PhoneFormatting.smsThreadId(threadId)
        do {
            let fetchedMessages = try await firebaseService.fetchMessages(threadId: normalizedId)
            await MainActor.run {
                messages[normalizedId] = fetchedMessages
            }
            return fetchedMessages
        } catch {
            print("Error loading messages: \(error)")
            await MainActor.run {
                lastError = error.localizedDescription
            }
            return []
        }
    }

    func sendMessage(
        threadId: String,
        content: String,
        clientName: String? = nil,
        clientId: String? = nil,
        paymentKind: MessagePaymentKind? = nil,
        amountCents: Int? = nil,
        paymentUrl: String? = nil,
        mediaUrls: [String] = [],
        isDemoMode: Bool = false,
        sessionStore: TenantSessionStore? = nil,
        memberLinePhone: String? = nil
    ) async -> Bool {
        let normalizedThreadId = PhoneFormatting.smsThreadId(threadId)
        let summary = summary(for: normalizedThreadId)
        if summary?.isInstagram == true || PhoneFormatting.isInstagramThreadId(normalizedThreadId) {
            return await sendInstagramReply(
                threadId: normalizedThreadId,
                content: content,
                clientName: clientName ?? summary?.clientName,
                paymentKind: paymentKind,
                amountCents: amountCents,
                paymentUrl: paymentUrl,
                isDemoMode: isDemoMode,
                sessionStore: sessionStore
            )
        }
        var finalClientId = clientId.flatMap { PhoneFormatting.e164US($0) }
            ?? summary.map { $0.clientPhoneForSend }
        var finalClientName = clientName?.trimmingCharacters(in: .whitespacesAndNewlines)

        if finalClientId == nil || (finalClientName ?? "").isEmpty {
            if let existingMessages = messages[normalizedThreadId], let firstMessage = existingMessages.first {
                finalClientId = finalClientId ?? PhoneFormatting.e164US(firstMessage.clientId)
                if (finalClientName ?? "").isEmpty {
                    finalClientName = firstMessage.clientName
                }
            }
        }

        if finalClientId == nil {
            finalClientId = PhoneFormatting.clientPhoneFromThreadId(normalizedThreadId)
        }

        guard let clientId = finalClientId else {
            await MainActor.run {
                lastError = "Enter a valid phone number."
            }
            return false
        }

        // New compose from a personal line: use line-scoped thread id up front.
        var outboundThreadId = normalizedThreadId
        if !PhoneFormatting.isLineScopedThreadId(outboundThreadId),
           let linePhone = memberLinePhone?.trimmingCharacters(in: .whitespacesAndNewlines),
           !linePhone.isEmpty,
           let scoped = PhoneFormatting.lineScopedThreadId(linePhone: linePhone, clientPhone: clientId) {
            outboundThreadId = scoped
        }

        let resolvedName: String = {
            let trimmed = (finalClientName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return ClientsViewModel.displayName(
                    stored: trimmed,
                    phone: clientId,
                    clients: composeClients
                )
            }
            return ClientsViewModel.displayName(
                stored: "",
                phone: clientId,
                clients: composeClients
            )
        }()

        let trimmedUrl = paymentUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPaymentKind: MessagePaymentKind? = {
            guard let paymentKind,
                  let amountCents, amountCents > 0,
                  let trimmedUrl, !trimmedUrl.isEmpty else { return nil }
            return paymentKind
        }()
        let cleanedMedia = mediaUrls
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let resolvedContent: String = {
            if let kind = resolvedPaymentKind,
               let cents = amountCents,
               let url = trimmedUrl, !url.isEmpty {
                return Message.paymentRequestSMSBody(kind: kind, amountCents: cents, url: url)
            }
            return content
        }()

        if resolvedContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           cleanedMedia.isEmpty {
            await MainActor.run {
                lastError = "Enter a message or choose a photo."
            }
            return false
        }

        let message = Message(
            id: nil,
            clientId: clientId,
            clientName: resolvedName,
            content: resolvedContent,
            sender: .admin,
            createdAt: Date(),
            read: false,
            threadId: outboundThreadId,
            paymentKind: resolvedPaymentKind,
            amountCents: resolvedPaymentKind != nil ? amountCents : nil,
            paymentUrl: resolvedPaymentKind != nil ? trimmedUrl : nil,
            mediaUrls: cleanedMedia
        )

        await MainActor.run {
            isSending = true
            lastError = nil
        }

        if isDemoMode, let sessionStore, sessionStore.isDemoSession {
            sessionStore.appendDemoOutboundMessage(threadId: outboundThreadId, message: message)
            _ = await loadMessages(for: outboundThreadId, isDemoMode: true, sessionStore: sessionStore)
            await loadThreads(isDemoMode: true, sessionStore: sessionStore)
            await MainActor.run { isSending = false }
            return true
        }

        do {
            let returnedThreadId = try await firebaseService.sendMessage(message)
            _ = await loadMessages(for: returnedThreadId)
            await loadThreads()
            await MainActor.run {
                isSending = false
            }
            return true
        } catch {
            print("Error sending message: \(error)")
            await MainActor.run {
                isSending = false
                lastError = error.localizedDescription
            }
            return false
        }
    }

    private func sendInstagramReply(
        threadId: String,
        content: String,
        clientName: String?,
        paymentKind: MessagePaymentKind? = nil,
        amountCents: Int? = nil,
        paymentUrl: String? = nil,
        isDemoMode: Bool,
        sessionStore: TenantSessionStore?
    ) async -> Bool {
        var trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        // Instagram has no payment card: the link goes as text, and the app still draws it as a card.
        if trimmed.isEmpty, let kind = paymentKind, let url = paymentUrl, !url.isEmpty {
            let amount = amountCents.map { String(format: "$%.2f ", Double($0) / 100) } ?? ""
            trimmed = kind == .deposit ? "Pay your \(amount)deposit here: \(url)" : "Complete your \(amount)payment here: \(url)"
        }
        guard !trimmed.isEmpty else {
            await MainActor.run { lastError = "Enter a message." }
            return false
        }
        let summary = summary(for: threadId)
        let message = Message(
            id: nil,
            clientId: summary?.igScopedUserId ?? threadId,
            clientName: (clientName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? summary?.clientName
                ?? "Instagram",
            content: trimmed,
            sender: .admin,
            createdAt: Date(),
            read: false,
            threadId: threadId,
            paymentKind: paymentKind,
            amountCents: amountCents,
            paymentUrl: paymentUrl
        )
        await MainActor.run {
            isSending = true
            lastError = nil
        }
        if isDemoMode, let sessionStore, sessionStore.isDemoSession {
            sessionStore.appendDemoOutboundMessage(threadId: threadId, message: message)
            _ = await loadMessages(for: threadId, isDemoMode: true, sessionStore: sessionStore)
            await loadThreads(isDemoMode: true, sessionStore: sessionStore)
            await MainActor.run { isSending = false }
            return true
        }
        // Show it at once, dimmed, until Instagram accepts it.
        var pending = message
        pending.isPending = true
        let pendingTime = pending.createdAt
        await MainActor.run {
            var list = messages[threadId] ?? []
            list.append(pending)
            messages[threadId] = list
        }
        func dropPending() {
            messages[threadId]?.removeAll { $0.isPending && $0.createdAt == pendingTime }
        }
        do {
            let returnedThreadId = try await firebaseService.sendMessage(message)
            await MainActor.run { isSending = false }
            // The real message replaces the dimmed one when the list reloads; don't make the person wait for it.
            Task {
                _ = await self.loadMessages(for: returnedThreadId)
                await MainActor.run { dropPending() }
                await self.loadThreads()
            }
            return true
        } catch {
            await MainActor.run {
                dropPending()
                isSending = false
                lastError = error.localizedDescription
            }
            return false
        }
    }

    /// Texting consent for a conversation. Nil when it can't be checked (the server still enforces it).
    func loadSmsConsentStatus(threadId: String) async -> SmsConsentStatus? {
        let normalizedId = PhoneFormatting.smsThreadId(threadId)
        guard !normalizedId.isEmpty else { return nil }
        do {
            let result = try await functions.httpsCallable("getSmsConsentStatus")
                .call(["threadId": normalizedId])
            guard let data = result.data as? [String: Any] else { return nil }
            return SmsConsentStatus(callableData: data)
        } catch {
            print("Error loading SMS consent status: \(error)")
            return nil
        }
    }

    /// Sends the "Reply YES" opt-in text again. Returns true on success.
    func resendSmsConsentPrompt(threadId: String) async -> Bool {
        let normalizedId = PhoneFormatting.smsThreadId(threadId)
        do {
            _ = try await functions.httpsCallable("resendSmsConsentPrompt")
                .call(["threadId": normalizedId])
            return true
        } catch {
            await MainActor.run {
                lastError = FirebaseFunctionsErrorHelper.message(from: error)
            }
            return false
        }
    }

    @discardableResult
    func sendPhotoMessage(
        threadId: String,
        imageDataList: [Data],
        caption: String = "",
        clientName: String? = nil,
        clientId: String? = nil,
        isDemoMode: Bool = false,
        sessionStore: TenantSessionStore? = nil,
        memberLinePhone: String? = nil
    ) async -> Bool {
        if isDemoMode {
            await MainActor.run {
                lastError = "Photos aren't available in demo mode."
            }
            return false
        }
        let payloads = imageDataList.filter { !$0.isEmpty }
        guard !payloads.isEmpty else {
            await MainActor.run {
                lastError = "Choose at least one photo."
            }
            return false
        }
        await MainActor.run {
            isSending = true
            lastError = nil
        }
        if PhoneFormatting.isInstagramThreadId(threadId) {
            return await sendInstagramPhotos(threadId: threadId, payloads: payloads, caption: caption, clientName: clientName)
        }
        do {
            var urls: [String] = []
            for data in payloads.prefix(Message.maxPhotosPerText) {
                let url = try await firebaseService.uploadSmsMediaImage(imageData: data)
                urls.append(url)
            }
            return await sendMessage(
                threadId: threadId,
                content: caption,
                clientName: clientName,
                clientId: clientId,
                mediaUrls: urls,
                isDemoMode: false,
                sessionStore: sessionStore,
                memberLinePhone: memberLinePhone
            )
        } catch {
            await MainActor.run {
                isSending = false
                lastError = error.localizedDescription
            }
            return false
        }
    }

    /// Instagram takes one photo per message, and a caption as its own message after them.
    private func sendInstagramPhotos(threadId: String, payloads: [Data], caption: String, clientName: String?) async -> Bool {
        let photos = Array(payloads.prefix(Message.maxPhotosPerText))
        var sent = 0
        do {
            for data in photos {
                let url = try await firebaseService.uploadSmsMediaImage(imageData: data)
                try await firebaseService.sendInstagramPhoto(threadId: threadId, url: url, clientName: clientName ?? "")
                sent += 1
            }
        } catch {
            let reason = error.localizedDescription
            _ = await loadMessages(for: threadId)
            await MainActor.run {
                isSending = false
                lastError = sent == 0 ? reason : "Sent \(sent) of \(photos.count) photos. \(reason)"
            }
            return false
        }
        if !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return await sendInstagramReply(threadId: threadId, content: caption, clientName: clientName, isDemoMode: false, sessionStore: nil)
        }
        _ = await loadMessages(for: threadId)
        await loadThreads()
        await MainActor.run { isSending = false }
        return true
    }

    func listenToMessages(threadId: String, onUpdate: @escaping ([Message]) -> Void) {
        let normalizedId = PhoneFormatting.smsThreadId(threadId)
        activeMessageThreadId = normalizedId
        firebaseService.startMessagesListener(
            threadId: normalizedId,
            onUpdate: { [weak self] newMessages in
                Task { @MainActor in
                    self?.messages[normalizedId] = newMessages
                    onUpdate(newMessages)
                }
            },
            onError: { [weak self] errorMessage in
                print("Messages listener error: \(errorMessage)")
                Task { @MainActor in
                    self?.lastError = errorMessage
                }
            }
        )
    }

    func stopListeningToMessages(threadId: String) {
        let normalizedId = PhoneFormatting.smsThreadId(threadId)
        firebaseService.stopMessagesListener(threadId: normalizedId)
        if activeMessageThreadId == normalizedId {
            activeMessageThreadId = nil
        }
    }

    func summary(for threadId: String) -> SmsThreadSummary? {
        let normalized = PhoneFormatting.smsThreadId(threadId)
        return threadSummaries.first {
            PhoneFormatting.smsThreadId($0.threadId) == normalized
        }
    }

    /// Inbox / thread title: prefer a saved customer name over a phone-only thread label.
    func resolvedDisplayName(for summary: SmsThreadSummary) -> String {
        if summary.isInstagram {
            return summary.clientName
        }
        return ClientsViewModel.displayName(
            stored: summary.clientName,
            phone: summary.clientPhoneForSend,
            clients: composeClients
        )
    }

    func resolvedDisplayName(stored: String, phone: String) -> String {
        ClientsViewModel.displayName(
            stored: stored,
            phone: phone,
            clients: composeClients
        )
    }

    deinit {
        firebaseService.stopAllSmsListeners()
    }
}
