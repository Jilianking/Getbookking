//
//  FirebaseService.swift
//  Test
//
//  Firebase Firestore operations for bookings, tenants, and legacy collections.
//

import Foundation
import Combine
import UIKit
import FirebaseFirestore
import FirebaseStorage
import FirebaseAuth
import FirebaseFunctions

class FirebaseService: ObservableObject {
    @Published var bookings: [Booking] = []
    @Published var services: [Service] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let db = Firestore.firestore()
    private let functions = Functions.functions(region: Constants.Firebase.cloudFunctionsRegion)
    private var bookingsListener: ListenerRegistration?
    private var smsThreadsListener: ListenerRegistration?
    private var smsMessageListeners: [String: ListenerRegistration] = [:]

    private func sanitizedFirestoreId(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard !trimmed.contains("/") else { return nil }
        guard trimmed != "." && trimmed != ".." else { return nil }
        return trimmed
    }

    // MARK: - Fetch Services (legacy)
    func fetchServices() async {
        await MainActor.run { isLoading = true }
        do {
            let snapshot = try await db.collection("services").getDocuments()
            let fetchedServices = snapshot.documents.compactMap { doc -> Service? in
                let data = doc.data()
                return Service(
                    id: doc.documentID,
                    name: data["name"] as? String ?? "",
                    description: data["description"] as? String,
                    price: data["price"] as? Double,
                    duration: data["duration"] as? Int
                )
            }
            await MainActor.run {
                self.services = fetchedServices
                self.isLoading = false
            }
        } catch {
            await MainActor.run {
                self.errorMessage = "Failed to fetch services: \(error.localizedDescription)"
                self.isLoading = false
            }
        }
    }

    // MARK: - Create Booking
    func createBooking(_ booking: Booking) async throws -> String {
        let bookingData: [String: Any] = [
            "name": booking.name,
            "email": booking.email,
            "phone": booking.phone,
            "service": booking.service,
            "date": booking.date,
            "timeSlot": booking.timeSlot ?? "",
            "promoCode": booking.promoCode ?? "",
            "status": booking.status.rawValue,
            "createdAt": Timestamp(date: Date()),
            "notes": booking.notes ?? ""
        ]
        let docRef = try await db.collection("bookings").addDocument(data: bookingData)
        return docRef.documentID
    }

    // MARK: - Fetch Available Time Slots
    func fetchAvailableTimeSlots(
        for date: Date,
        availability: ProviderAvailability
    ) async throws -> [String] {
        var calendar = Calendar.current
        let tzId = availability.timeZone.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tzId.isEmpty, let tz = TimeZone(identifier: tzId) {
            calendar.timeZone = tz
        }
        let startOfDay = calendar.startOfDay(for: date)
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay)!
        let startTimestamp = Timestamp(date: startOfDay)
        let endTimestamp = Timestamp(date: endOfDay)

        let snapshot = try await db.collection("bookings")
            .whereField("date", isGreaterThanOrEqualTo: startTimestamp)
            .whereField("date", isLessThan: endTimestamp)
            .whereField("status", in: ["pending", "approved"])
            .getDocuments()

        let bookedSlots = Set(snapshot.documents.compactMap { doc -> String? in
            doc.data()["timeSlot"] as? String
        })
        let allSlots = BookingAssignSchedulePlanner.bookableSlotLabels(
            on: date,
            availability: availability,
            calendar: calendar
        )
        return allSlots.filter { !bookedSlots.contains($0) }
    }

    // MARK: - Validate Promo Code
    func validatePromoCode(_ code: String) async throws -> PromoCode? {
        let snapshot = try await db.collection("promoCodes")
            .whereField("code", isEqualTo: code.uppercased())
            .whereField("isActive", isEqualTo: true)
            .limit(to: 1)
            .getDocuments()
        guard let doc = snapshot.documents.first else { return nil }
        let data = doc.data()
        guard let codeString = data["code"] as? String,
              let discount = data["discount"] as? Double,
              let isActive = data["isActive"] as? Bool else { return nil }
        return PromoCode(
            id: doc.documentID,
            code: codeString,
            discount: discount,
            isActive: isActive,
            validUntil: data["validUntil"] as? Timestamp
        )
    }

    // MARK: - Fetch Requests (legacy)
    func fetchRequests() async throws -> [Request] {
        let snapshot = try await db.collection("requests").getDocuments()
        return snapshot.documents.compactMap { doc -> Request? in
            var data = firestoreDictToJSONCompatible(doc.data())
            data["id"] = doc.documentID
            guard let jsonData = try? JSONSerialization.data(withJSONObject: data) else { return nil }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            guard var request = try? decoder.decode(Request.self, from: jsonData) else { return nil }
            request.id = doc.documentID
            return request
        }
    }

    func updateRequest(_ requestId: String, updates: [String: Any]) async throws {
        var firestoreUpdates = updates
        if let reviewedAt = firestoreUpdates["reviewedAt"] as? Date {
            firestoreUpdates["reviewedAt"] = Timestamp(date: reviewedAt)
        }
        try await db.collection("requests").document(requestId).updateData(firestoreUpdates)
    }

    func deleteRequest(_ requestId: String) async throws {
        try await db.collection("requests").document(requestId).delete()
    }

    // MARK: - Fetch Clients (legacy)
    func fetchClients() async throws -> [Client] {
        let snapshot = try await db.collection("clients").getDocuments()
        return snapshot.documents.compactMap { doc -> Client? in
            var data = firestoreDictToJSONCompatible(doc.data())
            data["id"] = doc.documentID
            guard let jsonData = try? JSONSerialization.data(withJSONObject: data) else { return nil }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            guard var client = try? decoder.decode(Client.self, from: jsonData) else { return nil }
            client.id = doc.documentID
            return client
        }
    }

    func createClient(_ client: Client) async throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(client)
        guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "FirebaseService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode client"])
        }
        let docRef = try await db.collection("clients").addDocument(data: dict)
        return docRef.documentID
    }

    func updateClient(_ clientId: String, updates: [String: Any]) async throws {
        var data = updates
        for key in ["createdAt", "lastContact", "updatedAt"] {
            if let date = data[key] as? Date { data[key] = Timestamp(date: date) }
        }
        try await db.collection("clients").document(clientId).updateData(data)
    }

    // MARK: - Fetch Events
    func fetchEvents(startDate: Date, endDate: Date) async throws -> [Event] {
        let startTimestamp = Timestamp(date: startDate)
        let endTimestamp = Timestamp(date: endDate)
        let snapshot = try await db.collection("events")
            .whereField("start", isGreaterThanOrEqualTo: startTimestamp)
            .whereField("start", isLessThan: endTimestamp)
            .getDocuments()
        return snapshot.documents.compactMap { doc -> Event? in
            var data = firestoreDictToJSONCompatible(doc.data())
            data["id"] = doc.documentID
            guard let jsonData = try? JSONSerialization.data(withJSONObject: data) else { return nil }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            guard var event = try? decoder.decode(Event.self, from: jsonData) else { return nil }
            event.id = doc.documentID
            return event
        }
    }

    func createEvent(_ event: Event) async throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(event)
        guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "FirebaseService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode event"])
        }
        let docRef = try await db.collection("events").addDocument(data: dict)
        return docRef.documentID
    }

    // MARK: - Messages
    private func currentTenantId() async throws -> String {
        guard let uid = sanitizedFirestoreId(Auth.auth().currentUser?.uid) else {
            throw NSError(domain: "FirebaseService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Not signed in"])
        }
        let profile = try await fetchProviderProfile(uid: uid)
        guard let tenantId = profile?.tenantId, !tenantId.isEmpty else {
            throw NSError(domain: "FirebaseService", code: -1, userInfo: [NSLocalizedDescriptionKey: "No tenant linked to account"])
        }
        return tenantId
    }

    func fetchAllThreads() async throws -> [SmsThreadSummary] {
        let tenantId = try await currentTenantId()
        let snapshot = try await db.collection("tenants").document(tenantId)
            .collection("smsThreads")
            .order(by: "lastMessageAt", descending: true)
            .getDocuments()
        return snapshot.documents.compactMap { SmsThreadSummary.fromFirestore(document: $0) }
    }

    private func mapSmsLogDocument(_ doc: QueryDocumentSnapshot, threadId: String) -> Message {
        let data = doc.data()
        let createdAt = (data["createdAt"] as? Timestamp)?.dateValue() ?? Date()
        let body = data["body"] as? String ?? ""
        let direction = (data["direction"] as? String ?? "").lowercased()
        let from = data["from"] as? String ?? ""
        let to = data["to"] as? String ?? ""
        let channel = (data["channel"] as? String ?? "").lowercased()
        let isInstagram = channel == "instagram" || threadId.hasPrefix("ig:")
        let counterpartyPhone = direction == "outbound" ? to : from
        let displayName = (data["clientName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let paymentKindRaw = (data["paymentKind"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        let paymentKind = MessagePaymentKind(rawValue: paymentKindRaw)
        let amountCents: Int? = {
            if let n = data["amountCents"] as? Int { return n }
            if let n = data["amountCents"] as? NSNumber { return n.intValue }
            return nil
        }()
        let paymentUrl = (data["paymentUrl"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaUrls = Self.parseMediaUrls(data["mediaUrls"])
        let status = (data["status"] as? String ?? "").lowercased()
        let systemKind = (data["systemKind"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let media = InstagramPage.sort(
            urls: mediaUrls,
            kinds: (data["mediaKinds"] as? [Any] ?? []).map { ($0 as? String) ?? "image" },
            share: InstagramShare.from(data["igShare"])
        )
        return Message(
            id: doc.documentID,
            clientId: counterpartyPhone,
            clientName: {
                if isInstagram {
                    if !displayName.isEmpty, !ClientsViewModel.isPlaceholderContactName(displayName) {
                        return displayName
                    }
                    return "Instagram"
                }
                return displayName.isEmpty || ClientsViewModel.isPlaceholderContactName(displayName)
                    ? PhoneFormatting.displayUS(counterpartyPhone)
                    : displayName
            }(),
            content: body,
            sender: direction == "outbound" ? .admin : .client,
            createdAt: createdAt,
            read: true,
            threadId: threadId,
            paymentKind: paymentKind,
            amountCents: (amountCents ?? 0) > 0 ? amountCents : nil,
            paymentUrl: (paymentUrl?.isEmpty == false) ? paymentUrl : nil,
            mediaUrls: media.urls,
            deliveryFailed: direction == "outbound" && (status == "failed" || status == "undelivered"),
            systemKind: (systemKind?.isEmpty == false) ? systemKind : nil,
            igUnsent: data["igUnsent"] as? Bool ?? false,
            igShare: media.share,
            mediaKinds: media.kinds,
            hiddenFromInbox: data["hiddenAt"] != nil
        )
    }

    private static func parseMediaUrls(_ raw: Any?) -> [String] {
        let list: [Any]
        if let arr = raw as? [Any] {
            list = arr
        } else if let arr = raw as? [String] {
            return arr
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            return []
        }
        return list.compactMap { item in
            let s = (item as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return s.isEmpty ? nil : s
        }
    }

    func startThreadsListener(
        onUpdate: @escaping ([SmsThreadSummary]) -> Void,
        onError: @escaping (String) -> Void
    ) {
        Task {
            do {
                let tenantId = try await currentTenantId()
                stopThreadsListener()
                smsThreadsListener = db.collection("tenants").document(tenantId)
                    .collection("smsThreads")
                    .order(by: "lastMessageAt", descending: true)
                    .addSnapshotListener { snapshot, error in
                        if let error {
                            onError(error.localizedDescription)
                            return
                        }
                        guard let snapshot else {
                            onUpdate([])
                            return
                        }
                        let summaries = snapshot.documents.compactMap {
                            SmsThreadSummary.fromFirestore(document: $0)
                        }
                        onUpdate(summaries)
                    }
            } catch {
                onError(error.localizedDescription)
            }
        }
    }

    func stopThreadsListener() {
        smsThreadsListener?.remove()
        smsThreadsListener = nil
    }

    func startMessagesListener(
        threadId: String,
        onUpdate: @escaping ([Message]) -> Void,
        onError: @escaping (String) -> Void
    ) {
        Task {
            do {
                let tenantId = try await currentTenantId()
                let queryThreadId = PhoneFormatting.smsThreadId(threadId)
                stopMessagesListener(threadId: threadId)
                smsMessageListeners[threadId] = db.collection("tenants").document(tenantId)
                    .collection("smsLog")
                    .whereField("threadId", isEqualTo: queryThreadId)
                    .order(by: "createdAt", descending: false)
                    .addSnapshotListener { snapshot, error in
                        if let error {
                            onError(error.localizedDescription)
                            return
                        }
                        guard let snapshot else {
                            onUpdate([])
                            return
                        }
                        onUpdate(snapshot.documents.map { self.mapSmsLogDocument($0, threadId: threadId) })
                    }
            } catch {
                onError(error.localizedDescription)
            }
        }
    }

    func stopMessagesListener(threadId: String) {
        smsMessageListeners[threadId]?.remove()
        smsMessageListeners[threadId] = nil
    }

    func stopAllSmsListeners() {
        stopThreadsListener()
        for key in smsMessageListeners.keys {
            smsMessageListeners[key]?.remove()
        }
        smsMessageListeners.removeAll()
    }

    func fetchMessages(threadId: String) async throws -> [Message] {
        let tenantId = try await currentTenantId()
        let queryThreadId = PhoneFormatting.smsThreadId(threadId)
        let snapshot = try await db.collection("tenants").document(tenantId)
            .collection("smsLog")
            .whereField("threadId", isEqualTo: queryThreadId)
            .order(by: "createdAt", descending: false)
            .getDocuments()
        return snapshot.documents.map { mapSmsLogDocument($0, threadId: queryThreadId) }
    }

    func sendMessage(_ message: Message) async throws -> String {
        if PhoneFormatting.isInstagramThreadId(message.threadId) {
            return try await sendInstagramMessage(message)
        }
        let toPhone = PhoneFormatting.e164US(message.clientId) ?? message.clientId
        var payload: [String: Any] = [
            "to": toPhone,
            "body": message.content,
            "clientName": message.clientName,
            "threadId": message.threadId
        ]
        if let kind = message.paymentKind {
            payload["paymentKind"] = kind.rawValue
        }
        if let cents = message.amountCents, cents > 0 {
            payload["amountCents"] = cents
        }
        if let url = message.paymentUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
            payload["paymentUrl"] = url
        }
        if let preview = message.paymentKind.flatMap({ kind in
            message.amountCents.map { Message.paymentRequestPreview(kind: kind, amountCents: $0) }
        }) {
            payload["threadPreview"] = preview
        } else if message.hasMedia, message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["threadPreview"] = Message.photoThreadPreview(count: message.mediaUrls.count)
        }
        let media = message.mediaUrls
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !media.isEmpty {
            payload["mediaUrls"] = media
        }
        do {
            let result = try await functions.httpsCallable("sendClientSms").call(payload)
            let data = result.data as? [String: Any] ?? [:]
            if let returnedThreadId = data["threadId"] as? String,
               !returnedThreadId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return PhoneFormatting.smsThreadId(returnedThreadId)
            }
            return PhoneFormatting.smsThreadId(message.threadId)
        } catch {
            let msg = FirebaseFunctionsErrorHelper.message(from: error)
            throw NSError(domain: "FirebaseService", code: -1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    /// One photo per Instagram message. The URL must be in the shop's message storage.
    func sendInstagramPhoto(threadId: String, url: String, clientName: String) async throws {
        do {
            _ = try await functions.httpsCallable("sendClientInstagramMessage")
                .call(["threadId": PhoneFormatting.smsThreadId(threadId), "mediaUrl": url, "mediaKind": "image", "clientName": clientName])
        } catch {
            let msg = FirebaseFunctionsErrorHelper.message(from: error)
            throw NSError(domain: "FirebaseService", code: -1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private func sendInstagramMessage(_ message: Message) async throws -> String {
        let threadId = PhoneFormatting.smsThreadId(message.threadId)
        var payload: [String: Any] = [
            "threadId": threadId,
            "body": message.content,
            "clientName": message.clientName,
        ]
        if let kind = message.paymentKind, let url = message.paymentUrl, let cents = message.amountCents {
            payload["paymentKind"] = kind.rawValue
            payload["paymentUrl"] = url
            payload["amountCents"] = cents
        }
        do {
            let result = try await functions.httpsCallable("sendClientInstagramMessage").call(payload)
            let data = result.data as? [String: Any] ?? [:]
            if let returnedThreadId = data["threadId"] as? String,
               !returnedThreadId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return PhoneFormatting.smsThreadId(returnedThreadId)
            }
            return threadId
        } catch {
            let msg = FirebaseFunctionsErrorHelper.message(from: error)
            throw NSError(domain: "FirebaseService", code: -1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    // MARK: - Tenant / Multi-tenant
    func slug(from business: String) -> String {
        business.lowercased()
            .components(separatedBy: .alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined()
    }

    func fetchTenantSlug(tenantId: String) async throws -> String? {
        let doc = try await db.collection("tenants").document(tenantId).getDocument()
        return doc.data()?["slug"] as? String
    }

    func fetchTenant(tenantId: String) async throws -> [String: Any]? {
        let doc = try await db.collection("tenants").document(tenantId).getDocument()
        return doc.data()
    }

    func fetchTenantStripeAccountId(tenantId: String) async throws -> String? {
        let doc = try await db.collection("tenants").document(tenantId).getDocument()
        return doc.data()?["stripeAccountId"] as? String
    }

    func fetchTenantBookingRequests(
        tenantId: String,
        limit: Int? = nil,
        status: String? = nil,
        startsFrom: Date? = nil,
        startsBefore: Date? = nil
    ) async throws -> [BookingRequest] {
        var query: Query = db.collection("tenants").document(tenantId)
            .collection("bookingRequests")
        if let startsFrom, let startsBefore {
            // By appointment date (e.g. Balances due), whenever the booking was created.
            query = query
                .whereField("requestedStartTime", isGreaterThanOrEqualTo: Timestamp(date: startsFrom))
                .whereField("requestedStartTime", isLessThan: Timestamp(date: startsBefore))
        } else if let status {
            query = query.whereField("status", isEqualTo: status.uppercased())
        } else {
            query = query.order(by: "createdAt", descending: true)
            if let limit {
                query = query.limit(to: limit)
            }
        }
        let snapshot = try await query.getDocuments()
        let results = snapshot.documents.compactMap { doc -> BookingRequest? in
            let d = doc.data()
            return BookingRequest(
                documentId: doc.documentID,
                status: d["status"] as? String ?? "NEW",
                source: d["source"] as? String,
                serviceId: d["serviceId"] as? String,
                serviceSlug: d["serviceSlug"] as? String,
                serviceName: d["serviceName"] as? String,
                tenantId: d["tenantId"] as? String,
                customerId: d["customerId"] as? String,
                customerName: d["customerName"] as? String,
                customerPhone: d["customerPhone"] as? String,
                customerEmail: d["customerEmail"] as? String,
                bookingModeUsed: d["bookingModeUsed"] as? String,
                preferredDays: d["preferredDays"] as? [String],
                preferredTime: d["preferredTime"] as? String,
                requestedStartTime: (d["requestedStartTime"] as? Timestamp)?.dateValue()
                    ?? BookingRequest.date(
                        fromScheduledDate: d["scheduledDate"] as? String,
                        startMin: BookingRequest.intField(d["scheduledStartMin"])
                    ),
                scheduledDate: d["scheduledDate"] as? String,
                scheduledStartMin: BookingRequest.intField(d["scheduledStartMin"]),
                boatId: d["boatId"] as? String,
                durationMinutes: BookingRequest.intField(d["durationMinutes"]),
                notes: d["notes"] as? String,
                formResponses: d["formResponses"] as? [String: Any],
                createdAt: (d["createdAt"] as? Timestamp)?.dateValue(),
                readAt: (d["readAt"] as? Timestamp)?.dateValue(),
                assignedMemberUid: d["assignedMemberUid"] as? String,
                assignedMemberName: d["assignedMemberName"] as? String,
                assignedMemberEmail: d["assignedMemberEmail"] as? String,
                smsConsentAccepted: d["smsConsentAccepted"] as? Bool,
                smsConsentAt: (d["smsConsentAt"] as? Timestamp)?.dateValue(),
                paidCents: BookingRequest.intField(d["paidCents"]),
                stripePaymentIntentId: d["stripePaymentIntentId"] as? String,
                cancelRefundStatus: d["cancelRefundStatus"] as? String,
                holdUntil: (d["holdUntil"] as? Timestamp)?.dateValue(),
                clientConfirmedAt: (d["clientConfirmedAt"] as? Timestamp)?.dateValue(),
                rescheduleRequestedAt: (d["rescheduleRequestedAt"] as? Timestamp)?.dateValue(),
                noShowAt: (d["noShowAt"] as? Timestamp)?.dateValue(),
                createdByUid: d["createdByUid"] as? String,
                customerInstagram: d["customerInstagram"] as? String,
                priceCents: BookingRequest.intField(d["priceCents"]),
                bookingPayments: BookingPaymentEntry.parse(d["payments"]),
                tripCents: BookingRequest.intField(d["tripCents"]),
                addonCents: BookingRequest.intField(d["addonCents"]),
                depositPartCents: BookingRequest.intField(d["depositPartCents"]),
                paidAt: (d["paidAt"] as? Timestamp)?.dateValue(),
                depositPaidAt: (d["depositPaidAt"] as? Timestamp)?.dateValue(),
                depositRequestCents: BookingRequest.intField(d["depositRequestCents"])
            )
        }
        if status != nil {
            return results.sorted {
                ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
            }
        }
        return results
    }

    func updateTenantBookingRequest(tenantId: String, requestId: String, updates: [String: Any]) async throws {
        var firestoreUpdates = updates
        if let reviewedAt = firestoreUpdates["reviewedAt"] as? Date {
            firestoreUpdates["reviewedAt"] = Timestamp(date: reviewedAt)
        }
        if let readAt = firestoreUpdates["readAt"] as? Date {
            firestoreUpdates["readAt"] = Timestamp(date: readAt)
        }
        if let requestedStart = firestoreUpdates["requestedStartTime"] as? Date {
            firestoreUpdates["requestedStartTime"] = Timestamp(date: requestedStart)
        }
        try await db.collection("tenants").document(tenantId)
            .collection("bookingRequests").document(requestId)
            .setData(firestoreUpdates, merge: true)
    }

    /// Charter only: assign a hull and write website occupancy fields.
    @discardableResult
    func syncCharterBookingSlot(_ payload: [String: Any]) async throws -> String {
        var data: [String: Any] = [:]
        do {
            let result = try await functions.httpsCallable("syncCharterBookingSlot").call(payload)
            data = result.data as? [String: Any] ?? [:]
        } catch {
            throw NSError(
                domain: "FirebaseService",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: FirebaseFunctionsErrorHelper.message(from: error)]
            )
        }
        if let id = (data["requestId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return id
        }
        throw NSError(
            domain: "FirebaseService",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "Could not reserve that departure."]
        )
    }

    func createTenantBookingRequest(tenantId: String, customerName: String, customerEmail: String, customerPhone: String?, serviceId: String?, serviceSlug: String?, serviceName: String?, preferredTime: String?, requestedStartTime: Date?, notes: String?, formResponses: [String: Any]?, skipConfirmationSms: Bool = false, customerId: String? = nil) async throws -> String {
        var data: [String: Any] = [
            "status": "NEW",
            "source": "admin_app",
            "tenantId": tenantId,
            "customerName": customerName,
            "customerEmail": customerEmail,
            "createdAt": Timestamp(date: Date())
        ]
        if let phone = PhoneFormatting.normalizedForStorage(customerPhone) {
            data["customerPhone"] = phone
        }
        if let sid = serviceId { data["serviceId"] = sid }
        if let slug = serviceSlug { data["serviceSlug"] = slug }
        if let name = serviceName { data["serviceName"] = name }
        if let pt = preferredTime, !pt.isEmpty { data["preferredTime"] = pt }
        if let start = requestedStartTime { data["requestedStartTime"] = Timestamp(date: start) }
        if let n = notes, !n.isEmpty { data["notes"] = n }
        if skipConfirmationSms { data["skipConfirmationSms"] = true }
        // Links the booking to a saved client, even one with no phone or email.
        if let customerId, !customerId.isEmpty { data["customerId"] = customerId }
        // Lets the server skip the "new booking" alert for whoever booked it themselves.
        if let uid = Auth.auth().currentUser?.uid { data["createdByUid"] = uid }
        if var fr = formResponses {
            if let p = fr["phone"] as? String, let norm = PhoneFormatting.normalizedForStorage(p) {
                fr["phone"] = norm
            }
            data["formResponses"] = fr
        }
        let ref = try await db.collection("tenants").document(tenantId)
            .collection("bookingRequests")
            .addDocument(data: data)
        return ref.documentID
    }

    private func clientFromFirestoreData(documentId: String, data: [String: Any]) -> Client? {
        guard let name = data["name"] as? String else { return nil }
        let email = data["email"] as? String ?? ""
        let createdAt = (data["createdAt"] as? Timestamp)?.dateValue()
        let updatedAt = (data["updatedAt"] as? Timestamp)?.dateValue()
        let prefsData = data["preferences"] as? [String: Any]
        let preferences: Client.ClientPreferences? = {
            guard let prefsData else { return nil }
            return Client.ClientPreferences(
                preferredTime: prefsData["preferredTime"] as? String,
                tattooStyle: prefsData["tattooStyle"] as? String,
                tattooStyles: prefsData["tattooStyles"] as? [String],
                allergies: prefsData["allergies"] as? [String]
            )
        }()
        let profileExtras: [Client.ClientProfileExtra]? = {
            guard let raw = data["profileExtras"] as? [[String: Any]] else { return nil }
            let parsed = raw.compactMap { item -> Client.ClientProfileExtra? in
                let label = (item["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let value = (item["value"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty || !value.isEmpty else { return nil }
                let id = (item["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
                return Client.ClientProfileExtra(id: id, label: label, value: value)
            }
            return parsed.isEmpty ? nil : parsed
        }()
        let noteEntries: [Client.ClientNoteEntry]? = {
            guard let raw = data["noteEntries"] as? [[String: Any]] else { return nil }
            let parsed = raw.compactMap { item -> Client.ClientNoteEntry? in
                let body = (item["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !body.isEmpty else { return nil }
                let id = (item["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
                let createdAt = (item["createdAt"] as? Timestamp)?.dateValue()
                    ?? (item["updatedAt"] as? Timestamp)?.dateValue()
                    ?? Date()
                return Client.ClientNoteEntry(
                    id: id,
                    body: body,
                    createdAt: createdAt,
                    updatedAt: (item["updatedAt"] as? Timestamp)?.dateValue(),
                    authorName: item["authorName"] as? String
                )
            }
            return parsed.isEmpty ? nil : parsed
        }()
        let legacyNotes = data["notes"] as? String ?? data["internalNotes"] as? String
        return Client(
            id: documentId,
            name: name,
            email: email,
            phone: data["phone"] as? String,
            createdAt: createdAt ?? updatedAt ?? Date(),
            lastContact: updatedAt,
            totalAppointments: data["totalAppointments"] as? Int ?? 0,
            notes: legacyNotes,
            noteEntries: noteEntries,
            preferences: preferences,
            vip: data["vip"] as? Bool ?? false,
            smsOptedIn: data["smsOptedIn"] as? Bool,
            smsConsentAt: (data["smsConsentAt"] as? Timestamp)?.dateValue(),
            smsConsentSource: data["smsConsentSource"] as? String,
            smsOptedOutAt: (data["smsOptedOutAt"] as? Timestamp)?.dateValue(),
            birthday: data["birthday"] as? String,
            referralSource: data["referralSource"] as? String,
            profileExtras: profileExtras,
            instagramUsername: data["instagramUsername"] as? String
        )
    }

    func fetchTenantCustomers(tenantId: String, limit: Int? = nil) async throws -> [Client] {
        var query: Query = db.collection("tenants").document(tenantId)
            .collection("customers")
        if let limit {
            query = query.limit(to: limit)
        }
        let snapshot = try await query.getDocuments()
        return snapshot.documents.compactMap { clientFromFirestoreData(documentId: $0.documentID, data: $0.data()) }
    }

    func countTenantCustomers(tenantId: String) async throws -> Int {
        let snapshot = try await db.collection("tenants").document(tenantId)
            .collection("customers")
            .count
            .getAggregation(source: .server)
        return Int(truncating: snapshot.count)
    }

    func fetchTenantCustomer(tenantId: String, customerId: String) async throws -> Client? {
        let doc = try await db.collection("tenants").document(tenantId)
            .collection("customers").document(customerId).getDocument()
        guard doc.exists, let data = doc.data() else { return nil }
        return clientFromFirestoreData(documentId: doc.documentID, data: data)
    }

    func fetchCurrentTenantCustomers() async throws -> [Client] {
        let tenantId = try await currentTenantId()
        return try await fetchTenantCustomers(tenantId: tenantId)
    }

    func upsertTenantCustomer(tenantId: String, customerId: String, name: String, email: String, phone: String?, instagramUsername: String? = nil) async throws {
        var data: [String: Any] = [
            "name": name,
            "email": email,
            "updatedAt": Timestamp(date: Date())
        ]
        if let p = phone { data["phone"] = p }
        if let handle = Client.cleanInstagramHandle(instagramUsername) { data["instagramUsername"] = handle }
        try await db.collection("tenants").document(tenantId).collection("customers").document(customerId).setData(data, merge: true)
    }

    /// Adds someone to Clients, only when the shop asks. A client already filed under that phone or
    /// email is left as they are, so a booking never renames them. Returns the client's id.
    func saveClientIfNew(tenantId: String, name: String, email: String, phone: String?, instagramUsername: String? = nil) async throws -> String {
        let normalizedPhone = PhoneFormatting.normalizedForStorage(phone)
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digits = PhoneFormatting.digits(from: normalizedPhone ?? "")
        let customerId: String
        if digits.count >= 10 {
            customerId = String(digits.suffix(10))
        } else if !cleanEmail.isEmpty {
            let safe = cleanEmail.replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression)
            customerId = String(safe.prefix(120))
        } else {
            customerId = UUID().uuidString
        }
        let existing = try await fetchTenantCustomer(tenantId: tenantId, customerId: customerId)
        if existing == nil {
            try await upsertTenantCustomer(
                tenantId: tenantId,
                customerId: customerId,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                email: cleanEmail,
                phone: normalizedPhone,
                instagramUsername: instagramUsername
            )
        } else if existing?.instagramUsername == nil, let handle = Client.cleanInstagramHandle(instagramUsername) {
            // Fills a blank handle without touching anything else on the saved client.
            try await updateTenantCustomer(tenantId: tenantId, customerId: customerId, updates: ["instagramUsername": handle])
        }
        return customerId
    }

    func setBookingCustomer(tenantId: String, requestId: String, customerId: String) async throws {
        try await db.collection("tenants").document(tenantId)
            .collection("bookingRequests").document(requestId)
            .updateData(["customerId": customerId])
    }

    /// Removes the client record and its notes. Bookings, payments and messages are separate and stay,
    /// as do STOP replies (smsOptOuts).
    func deleteTenantCustomer(tenantId: String, customerId: String) async throws {
        try await db.collection("tenants").document(tenantId).collection("customers").document(customerId).delete()
    }

    func updateTenantCustomer(tenantId: String, customerId: String, updates: [String: Any]) async throws {
        var data = updates
        data["updatedAt"] = Timestamp(date: Date())
        try await db.collection("tenants").document(tenantId).collection("customers").document(customerId).setData(data, merge: true)
    }

    /// After a contact edit: copies the new name / email / phone onto that client's bookings, so the calendar,
    /// booking details, the website, and reminder texts all use the current details. Matches bookings by the
    /// customer id, the old email, or the old phone (in the formats bookings store it). Returns how many changed.
    @discardableResult
    func syncCustomerContactToBookings(
        tenantId: String,
        customerId: String,
        oldEmail: String?,
        oldPhone: String?,
        name: String,
        email: String,
        phone: String?
    ) async throws -> Int {
        let col = db.collection("tenants").document(tenantId).collection("bookingRequests")
        var docs: [String: DocumentSnapshot] = [:]
        func collect(_ q: Query) async {
            if let snap = try? await q.getDocuments() {
                for d in snap.documents { docs[d.documentID] = d }
            }
        }
        await collect(col.whereField("customerId", isEqualTo: customerId))
        let oldMail = (oldEmail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !oldMail.isEmpty {
            await collect(col.whereField("customerEmail", in: Array(Set([oldMail, oldMail.lowercased()]))))
        }
        // The old phone, plus the number the client record was first filed under (its id is often the
        // original phone's 10 digits), so a number changed before this sync existed still finds its bookings.
        var tens: [String] = []
        if let ten = PhoneFormatting.last10Digits(from: oldPhone) { tens.append(ten) }
        if customerId.count == 10, customerId.allSatisfy(\.isNumber), !tens.contains(customerId) { tens.append(customerId) }
        for ten in tens {
            var forms = Set([ten, "+1" + ten, "1" + ten, PhoneFormatting.displayUS(ten)])
            if ten == PhoneFormatting.last10Digits(from: oldPhone),
               let raw = oldPhone?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty { forms.insert(raw) }
            await collect(col.whereField("customerPhone", in: Array(forms.prefix(10))))
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var batch = db.batch()
        var pending = 0
        var changed = 0
        for (_, doc) in docs {
            let d = doc.data() ?? [:]
            var patch: [String: Any] = [:]
            if !cleanName.isEmpty, (d["customerName"] as? String) != cleanName { patch["customerName"] = cleanName }
            if !cleanEmail.isEmpty, ((d["customerEmail"] as? String) ?? "").lowercased() != cleanEmail { patch["customerEmail"] = cleanEmail }
            if let phone, !phone.isEmpty,
               PhoneFormatting.last10Digits(from: d["customerPhone"] as? String) != PhoneFormatting.last10Digits(from: phone) {
                patch["customerPhone"] = phone
            }
            if ((d["customerId"] as? String) ?? "").isEmpty { patch["customerId"] = customerId }
            guard !patch.isEmpty else { continue }
            patch["updatedAt"] = Timestamp(date: Date())
            batch.updateData(patch, forDocument: doc.reference)
            pending += 1
            changed += 1
            if pending >= 400 {
                try await batch.commit()
                batch = db.batch()
                pending = 0
            }
        }
        if pending > 0 { try await batch.commit() }
        return changed
    }

    /// Patches `clientName` on SMS threads that match the customer's phone (inbox + thread titles).
    func updateSmsThreadsClientName(phone: String?, name: String) async throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty,
              let target = PhoneFormatting.last10Digits(from: phone) else { return }
        let tenantId = try await currentTenantId()
        let snapshot = try await db.collection("tenants").document(tenantId)
            .collection("smsThreads")
            .getDocuments()
        let batch = db.batch()
        var writes = 0
        for doc in snapshot.documents {
            let data = doc.data()
            let threadId = ((data["threadId"] as? String) ?? doc.documentID)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let counterpart = (data["counterpartPhone"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let clientPhone = PhoneFormatting.clientPhoneFromThreadId(threadId)
                ?? (counterpart.isEmpty ? threadId : counterpart)
            guard PhoneFormatting.last10Digits(from: clientPhone) == target else { continue }
            batch.setData(
                [
                    "clientName": trimmedName,
                    "updatedAt": Timestamp(date: Date()),
                ],
                forDocument: doc.reference,
                merge: true
            )
            writes += 1
        }
        guard writes > 0 else { return }
        try await batch.commit()
    }

    // MARK: - Provider Profile
    func createProviderProfile(
        uid: String,
        email: String,
        name: String,
        firstName: String,
        lastName: String,
        business: String,
        industry: String,
        subscriptionPlan: String
    ) async throws {
        if let existing = try await fetchProviderProfile(uid: uid),
           let existingTenantId = existing.tenantId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !existingTenantId.isEmpty {
            throw NSError(
                domain: "FirebaseService",
                code: 409,
                userInfo: [NSLocalizedDescriptionKey: "This account already has a business set up."]
            )
        }
        let slugValue = slug(from: business).isEmpty ? "business\(uid.prefix(8))" : slug(from: business)
        let plan = SubscriptionPlan.normalized(fromFirestore: subscriptionPlan)
        let indNorm = industry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedIndustry = industry.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestedTemplate = BookingTemplate(rawValue: indNorm) ?? BookingTemplate(rawValue: trimmedIndustry) ?? .custom
        let template: BookingTemplate = plan.isCharterPlan ? .charters : requestedTemplate

        let tenantId = try await createTenant(
            displayName: business,
            slug: slugValue,
            industry: template.rawValue,
            ownerUid: uid,
            subscriptionPlan: plan.rawValue
        )

        // Apply booking template immediately so services/form fields are ready right after sign up.
        // (Settings → "Save and apply to website" should no longer be required for initial setup.)
        let schema = template.formFields.map { $0.toFirestore() }
        for (index, item) in template.defaultServices.enumerated() {
            _ = try await createTenantService(
                tenantId: tenantId,
                name: item.name,
                durationMinutes: item.durationMinutes,
                sortOrder: index
            )
        }
        let webThemeId = WebTheme.defaultTheme(
            forIndustry: template.rawValue,
            subscriptionPlan: plan
        ).rawValue
        try await updateTenant(tenantId: tenantId, updates: [
            "formSchema": schema,
            "industry": template.rawValue,
            "webThemeId": webThemeId,
            "resolvedWebThemeId": webThemeId,
            "shopEnabled": plan.isCharterPlan,
            "bookingMode": plan.isCharterPlan ? "calendar_slots" : "form",
            "charterBoatSetupPending": plan.isCharterPlan
        ])

        let data: [String: Any] = [
            "tenantId": tenantId,
            "tenantSlug": slugValue,
            "email": email,
            "name": name,
            "firstName": firstName,
            "lastName": lastName,
            "profilePhotoUrl": "",
            "business": business,
            "industry": template.rawValue,
            "subscriptionPlan": plan.rawValue,
            "subscriptionStatus": "trialing",
            "availability": [
                "timeSlots": [["open": 9, "close": 18, "type": "open_booking"]],
                "daysOpen": ProviderAvailability.default.daysOpen,
                "timeZone": ProviderAvailability.default.timeZone
            ],
            "workflow": [
                "confirmationType": ProviderWorkflow.default.confirmationType.rawValue,
                "responseTimeHours": ProviderWorkflow.default.responseTimeHours,
                "bookingMode": plan.isCharterPlan ? "calendar_slots" : "form"
            ],
            "createdAt": Timestamp(date: Date()),
            "onboarding": [
                "appTourPending": false,
                "tapToPayDashboardTipPending": true,
            ],
        ]
        try await db.collection("users").document(uid).setData(data)
    }

    func completeAppTour(uid: String) async throws {
        guard let safeUid = sanitizedFirestoreId(uid) else {
            throw NSError(domain: "FirebaseService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid user id"])
        }
        try await db.collection("users").document(safeUid).updateData([
            "onboarding.appTourPending": false,
            "onboarding.appTourCompleted": true,
            "onboarding.appTourCompletedAt": Timestamp(date: Date()),
            "onboarding.tapToPayDashboardTipPending": false,
        ])
    }

    func fetchProviderProfile(uid: String) async throws -> ProviderProfile? {
        guard let safeUid = sanitizedFirestoreId(uid) else { return nil }
        let doc = try await db.collection("users").document(safeUid).getDocument()
        guard doc.exists, let data = doc.data() else { return nil }
        return parseProviderProfile(data: data)
    }

    func fetchUserDocument(uid: String) async throws -> [String: Any]? {
        guard let safeUid = sanitizedFirestoreId(uid) else { return nil }
        let doc = try await db.collection("users").document(safeUid).getDocument()
        guard doc.exists, let data = doc.data() else { return nil }
        return data
    }

    func fetchUserMemberSettings(uid: String) async throws -> TeamMemberSettings {
        guard let safeUid = sanitizedFirestoreId(uid) else { return TeamMemberSettings() }
        let doc = try await db.collection("users").document(safeUid).getDocument()
        guard doc.exists, let data = doc.data() else { return TeamMemberSettings() }
        return TeamMemberSettings(dictionary: data["memberSettings"] as? [String: Any])
    }

    func updateProviderProfile(uid: String, updates: [String: Any]) async throws {
        guard let safeUid = sanitizedFirestoreId(uid) else {
            throw NSError(domain: "FirebaseService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid user id"])
        }
        try await db.collection("users").document(safeUid).setData(updates, merge: true)
    }

    /// Keeps `users.business` and tenant `businessName` aligned (app identity). Website `displayName` is separate.
    func syncBusinessName(uid: String, tenantId: String, name: String) async throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(
                domain: "FirebaseService",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Business name cannot be empty."]
            )
        }
        try await updateProviderProfile(uid: uid, updates: ["business": trimmed])
        try await updateTenant(tenantId: tenantId, updates: [
            "businessName": trimmed,
        ])
    }

    // MARK: - Tenant design (branding, services)
    func updateTenant(tenantId: String, updates: [String: Any]) async throws {
        try await db.collection("tenants").document(tenantId).setData(updates, merge: true)
    }

    /// Writes each field as given. `updateTenant` merges maps, so an entry removed from one would stay behind.
    func replaceTenantFields(tenantId: String, updates: [String: Any]) async throws {
        try await db.collection("tenants").document(tenantId).updateData(updates)
    }

    func fetchTenantServices(tenantId: String) async throws -> [TenantService] {
        let snapshot = try await db.collection("tenants").document(tenantId).collection("services").getDocuments()
        let mapped = snapshot.documents.compactMap { doc -> TenantService? in
            let d = doc.data()
            guard let slug = d["slug"] as? String, let name = d["name"] as? String else { return nil }
            if d["isActive"] as? Bool == false { return nil }
            let rawPrice = d["price"]
            let price: Double? = {
                if let x = rawPrice as? Double, x > 0 { return x }
                if let x = rawPrice as? Int, x > 0 { return Double(x) }
                return nil
            }()
            let rawDur = d["durationMinutes"]
            let durationParsed: Int? = {
                if let n = rawDur as? Int, n > 0 { return n }
                if let n = rawDur as? Double, n > 0 { return Int(n) }
                if let s = rawDur as? String, let v = Int(s.trimmingCharacters(in: .whitespaces)), v > 0 { return v }
                return nil
            }()
            return TenantService(
                id: doc.documentID,
                slug: slug,
                name: name,
                durationMinutes: durationParsed,
                description: d["description"] as? String,
                sortOrder: d["sortOrder"] as? Int ?? Int.max,
                price: price,
                isActive: d["isActive"] as? Bool ?? true,
                bookingModeOverride: d["bookingModeOverride"] as? String,
                formSchema: d["formSchema"] as? [[String: Any]],
                itinerary: CharterItineraryStep.fromFirestore(d["itinerary"]),
                hasConfiguredItinerary: d.keys.contains("itinerary"),
                boatIds: TenantService.parseBoatIds(d),
                imageUrl: {
                    let dedicated = (d["imageUrl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !dedicated.isEmpty { return dedicated }
                    return (d["photoUrl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                }()
            )
        }
        let sorted = mapped.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        var seen = Set<String>()
        return sorted.filter { seen.insert($0.slug).inserted }
    }

    /// Merge payload for name, slug, duration, optional description, optional starting price on Blade.
    func tenantServiceDisplayUpdates(
        name: String,
        slug: String,
        durationMinutes: Int?,
        description: String?,
        startingPrice: Double?,
        itinerary: [CharterItineraryStep]? = nil,
        boatIds: [String]? = nil
    ) -> [String: Any] {
        var u: [String: Any] = [
            "name": name,
            "slug": slug
        ]
        if let dm = durationMinutes, dm > 0 {
            u["durationMinutes"] = dm
        } else {
            u["durationMinutes"] = FieldValue.delete()
        }
        let desc = description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if desc.isEmpty {
            u["description"] = FieldValue.delete()
        } else {
            u["description"] = desc
        }
        if let p = startingPrice, p > 0 {
            u["price"] = p
        } else {
            u["price"] = FieldValue.delete()
        }
        if let itinerary {
            let rows = itinerary
                .map { CharterItineraryStep(offsetMinutes: $0.offsetMinutes, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .filter { !$0.text.isEmpty }
                .map(\.firestoreDict)
            // Keep an explicit empty array so deleting every step does not restore defaults later.
            u["itinerary"] = rows
        }
        if let boatIds {
            let cleaned = boatIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if cleaned.isEmpty {
                u["boatIds"] = FieldValue.delete()
            } else {
                u["boatIds"] = cleaned
            }
            u["boatId"] = FieldValue.delete()
        }
        return u
    }

    func createTenantService(
        tenantId: String,
        name: String,
        durationMinutes: Int?,
        slug: String? = nil,
        description: String? = nil,
        sortOrder: Int = 0,
        startingPrice: Double? = nil,
        itinerary: [CharterItineraryStep]? = nil,
        boatIds: [String]? = nil
    ) async throws -> String {
        let slugValue = slug ?? self.slug(from: name)
        var data: [String: Any] = [
            "slug": slugValue,
            "name": name,
            "isActive": true,
            "sortOrder": sortOrder
        ]
        if let dm = durationMinutes, dm > 0 {
            data["durationMinutes"] = dm
        }
        if let d = description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
            data["description"] = d
        }
        if let p = startingPrice, p > 0 {
            data["price"] = p
        }
        if let itinerary {
            let rows = itinerary
                .map { CharterItineraryStep(offsetMinutes: $0.offsetMinutes, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .filter { !$0.text.isEmpty }
                .map(\.firestoreDict)
            if !rows.isEmpty {
                data["itinerary"] = rows
            }
        }
        if let boatIds {
            let cleaned = boatIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !cleaned.isEmpty {
                data["boatIds"] = cleaned
            }
        }
        let ref = try await db.collection("tenants").document(tenantId).collection("services").addDocument(data: data)
        return ref.documentID
    }

    func updateTenantService(tenantId: String, serviceId: String, updates: [String: Any]) async throws {
        try await db.collection("tenants").document(tenantId).collection("services").document(serviceId).setData(updates, merge: true)
    }

    /// Drop a deleted hull from every trip's `boatIds` so occupancy does not keep a dead id.
    func stripBoatIdFromTenantServices(tenantId: String, boatId: String) async throws {
        let wanted = boatId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return }
        let services = try await fetchTenantServices(tenantId: tenantId)
        for svc in services {
            guard svc.boatIds.contains(wanted) else { continue }
            let next = svc.boatIds.filter { $0 != wanted }
            var updates: [String: Any] = ["boatId": FieldValue.delete()]
            if next.isEmpty {
                updates["boatIds"] = FieldValue.delete()
            } else {
                updates["boatIds"] = next
            }
            try await updateTenantService(tenantId: tenantId, serviceId: svc.id, updates: updates)
        }
    }

    func updateTenantServiceItinerary(
        tenantId: String,
        serviceId: String,
        itinerary: [CharterItineraryStep]
    ) async throws {
        let rows = itinerary
            .map {
                CharterItineraryStep(
                    offsetMinutes: $0.offsetMinutes,
                    text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
            .filter { !$0.text.isEmpty }
            .map(\.firestoreDict)
        try await updateTenantService(
            tenantId: tenantId,
            serviceId: serviceId,
            updates: ["itinerary": rows]
        )
    }

    func deleteTenantService(tenantId: String, serviceId: String) async throws {
        try await db.collection("tenants").document(tenantId).collection("services").document(serviceId).delete()
    }

    func uploadTenantLogo(tenantId: String, imageData: Data) async throws -> String {
        let storage = Storage.storage()
        let ref = storage.reference().child("tenants/\(tenantId)/logo.jpg")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let payload = ImageUploadPreprocessor.prepareJPEGForUpload(imageData, maxLongEdge: 1024, compressionQuality: 0.88)
        _ = try await ref.putDataAsync(payload, metadata: metadata)
        let url = try await ref.downloadURL()
        return url.absoluteString
    }

    /// Website logo from the builder: keeps a see-through PNG background (JPEG would turn it white),
    /// sized to 1024 px max. Saved as `tenants/{id}/logo-{time}.png|jpg`, like the web editor.
    func uploadTenantWebLogo(tenantId: String, imageData: Data) async throws -> String {
        var payload = ImageUploadPreprocessor.prepareJPEGForUpload(imageData, maxLongEdge: 1024, compressionQuality: 0.9)
        var ext = "jpg"
        var contentType = "image/jpeg"
        if let image = UIImage(data: imageData), let cg = image.cgImage,
           [.first, .last, .premultipliedFirst, .premultipliedLast].contains(cg.alphaInfo) {
            let longEdge = max(image.size.width, image.size.height)
            let scale = longEdge > 1024 ? 1024 / longEdge : 1
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            if let png = resized.pngData() {
                payload = png
                ext = "png"
                contentType = "image/png"
            }
        }
        let stamp = String(Int(Date().timeIntervalSince1970), radix: 36)
        let ref = Storage.storage().reference().child("tenants/\(tenantId)/logo-\(stamp).\(ext)")
        let metadata = StorageMetadata()
        metadata.contentType = contentType
        _ = try await ref.putDataAsync(payload, metadata: metadata)
        return try await ref.downloadURL().absoluteString
    }

    func deleteTenantLogoFile(tenantId: String) async throws {
        let ref = Storage.storage().reference().child("tenants/\(tenantId)/logo.jpg")
        try await ref.delete()
    }

    func uploadProviderProfilePhoto(uid: String, imageData: Data) async throws -> String {
        let storage = Storage.storage()
        let ref = storage.reference().child("users/\(uid)/profile.jpg")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let payload = ImageUploadPreprocessor.prepareJPEGForUpload(imageData, maxLongEdge: 900, compressionQuality: 0.85)
        _ = try await ref.putDataAsync(payload, metadata: metadata)
        let url = try await ref.downloadURL()
        return url.absoluteString
    }

    func deleteProviderProfilePhotoFile(uid: String) async throws {
        let ref = Storage.storage().reference().child("users/\(uid)/profile.jpg")
        try await ref.delete()
    }

    /// Owner-uploaded team roster portrait (public read via tenant storage path).
    func uploadTeamMemberProfilePhoto(tenantId: String, memberUid: String, imageData: Data) async throws -> String {
        let storage = Storage.storage()
        let ref = storage.reference().child("tenants/\(tenantId)/team/\(memberUid)/profile.jpg")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let payload = ImageUploadPreprocessor.prepareJPEGForUpload(imageData, maxLongEdge: 1200, compressionQuality: 0.85)
        _ = try await ref.putDataAsync(payload, metadata: metadata)
        let url = try await ref.downloadURL()
        return url.absoluteString
    }

    // MARK: - Tenant Products
    func fetchTenantProducts(tenantId: String) async throws -> [Product] {
        let snapshot = try await db.collection("tenants").document(tenantId).collection("products").getDocuments()
        return snapshot.documents.compactMap { doc -> Product? in
            let d = doc.data()
            guard let name = d["name"] as? String else { return nil }
            return Product(
                id: doc.documentID,
                name: name,
                category: d["category"] as? String ?? "",
                description: d["description"] as? String ?? "",
                price: d["price"] as? Double ?? 0,
                salePrice: d["salePrice"] as? Double,
                imageUrl: d["imageUrl"] as? String ?? "",
                isActive: d["isActive"] as? Bool ?? true,
                weightOz: d["weightOz"] as? Double,
                lengthIn: d["lengthIn"] as? Double,
                widthIn: d["widthIn"] as? Double,
                heightIn: d["heightIn"] as? Double,
                sortOrder: d["sortOrder"] as? Int ?? Int.max
            )
        }
        .sorted { $0.sortOrder < $1.sortOrder }
    }

    /// Saves a new shop order (same field the web editor and the live site use).
    func setProductOrder(tenantId: String, orderedIds: [String]) async throws {
        let batch = db.batch()
        for (index, id) in orderedIds.enumerated() {
            let ref = db.collection("tenants").document(tenantId).collection("products").document(id)
            batch.setData(["sortOrder": index], forDocument: ref, merge: true)
        }
        try await batch.commit()
    }

    func createTenantProduct(
        tenantId: String,
        name: String,
        category: String,
        description: String,
        price: Double,
        salePrice: Double?,
        imageUrl: String,
        isActive: Bool,
        weightOz: Double? = nil,
        lengthIn: Double? = nil,
        widthIn: Double? = nil,
        heightIn: Double? = nil,
        sortOrder: Int? = nil
    ) async throws -> String {
        var data: [String: Any] = [
            "name": name,
            "category": category,
            "price": price,
            "imageUrl": imageUrl,
            "isActive": isActive
        ]
        if let sortOrder { data["sortOrder"] = sortOrder }
        let desc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !desc.isEmpty { data["description"] = desc }
        if let sp = salePrice { data["salePrice"] = sp }
        if let weightOz { data["weightOz"] = weightOz }
        if let lengthIn { data["lengthIn"] = lengthIn }
        if let widthIn { data["widthIn"] = widthIn }
        if let heightIn { data["heightIn"] = heightIn }
        let ref = try await db.collection("tenants").document(tenantId).collection("products").addDocument(data: data)
        return ref.documentID
    }

    func updateTenantProduct(
        tenantId: String,
        productId: String,
        name: String,
        category: String,
        description: String,
        price: Double,
        salePrice: Double?,
        imageUrl: String?,
        isActive: Bool,
        weightOz: Double? = nil,
        lengthIn: Double? = nil,
        widthIn: Double? = nil,
        heightIn: Double? = nil
    ) async throws {
        var data: [String: Any] = [
            "name": name,
            "category": category,
            "price": price,
            "isActive": isActive,
        ]
        let desc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        if desc.isEmpty {
            data["description"] = FieldValue.delete()
        } else {
            data["description"] = desc
        }
        if let sp = salePrice {
            data["salePrice"] = sp
        } else {
            data["salePrice"] = FieldValue.delete()
        }
        if let imageUrl {
            data["imageUrl"] = imageUrl
        }
        if let weightOz {
            data["weightOz"] = weightOz
        } else {
            data["weightOz"] = FieldValue.delete()
        }
        if let lengthIn {
            data["lengthIn"] = lengthIn
        } else {
            data["lengthIn"] = FieldValue.delete()
        }
        if let widthIn {
            data["widthIn"] = widthIn
        } else {
            data["widthIn"] = FieldValue.delete()
        }
        if let heightIn {
            data["heightIn"] = heightIn
        } else {
            data["heightIn"] = FieldValue.delete()
        }
        try await db.collection("tenants").document(tenantId).collection("products").document(productId).updateData(data)
    }

    func deleteTenantProduct(tenantId: String, productId: String) async throws {
        try await db.collection("tenants").document(tenantId).collection("products").document(productId).delete()
    }

    // MARK: - Tenant Shop Orders

    /// Notices about the owner's account (e.g. domain renewals), written by Cloud Functions.
    func fetchAccountNotices(tenantId: String, limit: Int = 20) async throws -> [AccountNotice] {
        let snapshot = try await db.collection("tenants").document(tenantId)
            .collection("accountNotices")
            .order(by: "createdAt", descending: true)
            .limit(to: limit)
            .getDocuments()
        return snapshot.documents.map { doc in
            let d = doc.data()
            return AccountNotice(
                id: doc.documentID,
                kind: d["kind"] as? String ?? "",
                title: d["title"] as? String ?? "",
                body: d["body"] as? String ?? "",
                createdAt: (d["createdAt"] as? Timestamp)?.dateValue()
            )
        }
    }

    func fetchTenantShopOrders(tenantId: String, limit: Int = 200) async throws -> [ShopOrder] {
        let snapshot = try await db.collection("tenants").document(tenantId)
            .collection("shopOrders")
            .order(by: "createdAt", descending: true)
            .limit(to: limit)
            .getDocuments()
        return snapshot.documents.compactMap { doc -> ShopOrder? in
            let d = doc.data()
            let lineItemsRaw = d["lineItems"] as? [[String: Any]]
            return ShopOrder(
                id: doc.documentID,
                status: d["status"] as? String ?? ShopOrderStatus.pending,
                source: d["source"] as? String,
                lineItems: ShopOrder.parseLineItems(lineItemsRaw),
                subtotalCents: d["subtotalCents"] as? Int ?? Int(d["subtotalCents"] as? Double ?? 0),
                taxCents: d["taxCents"] as? Int ?? (d["taxCents"] as? Double).map { Int($0) },
                surchargeCents: d["surchargeCents"] as? Int ?? (d["surchargeCents"] as? Double).map { Int($0) },
                totalCents: d["totalCents"] as? Int ?? (d["totalCents"] as? Double).map { Int($0) },
                customerName: d["customerName"] as? String,
                customerEmail: d["customerEmail"] as? String,
                customerPhone: d["customerPhone"] as? String,
                notes: d["notes"] as? String,
                bookingRequestId: d["bookingRequestId"] as? String,
                stripePaymentIntentId: d["stripePaymentIntentId"] as? String,
                createdAt: (d["createdAt"] as? Timestamp)?.dateValue(),
                paidAt: (d["paidAt"] as? Timestamp)?.dateValue(),
                readAt: (d["readAt"] as? Timestamp)?.dateValue()
            )
        }
    }

    func updateTenantShopOrder(tenantId: String, orderId: String, updates: [String: Any]) async throws {
        var firestoreUpdates = updates
        if let readAt = firestoreUpdates["readAt"] as? Date {
            firestoreUpdates["readAt"] = Timestamp(date: readAt)
        }
        try await db.collection("tenants").document(tenantId)
            .collection("shopOrders").document(orderId)
            .setData(firestoreUpdates, merge: true)
    }

    func uploadProductImage(tenantId: String, imageData: Data) async throws -> String {
        let storage = Storage.storage()
        let name = UUID().uuidString + ".jpg"
        let ref = storage.reference().child("tenants/\(tenantId)/products/\(name)")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let payload = ImageUploadPreprocessor.prepareJPEGForUpload(imageData, maxLongEdge: 1680, compressionQuality: 0.82)
        _ = try await ref.putDataAsync(payload, metadata: metadata)
        let url = try await ref.downloadURL()
        return url.absoluteString
    }

    /// MMS attachment for Messages (public read under tenants/… per Storage rules).
    func uploadSmsMediaImage(imageData: Data) async throws -> String {
        let tenantId = try await currentTenantId()
        let storage = Storage.storage()
        let name = UUID().uuidString + ".jpg"
        let ref = storage.reference().child("tenants/\(tenantId)/smsMedia/\(name)")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let payload = ImageUploadPreprocessor.prepareJPEGForUpload(imageData, maxLongEdge: 1600, compressionQuality: 0.8)
        _ = try await ref.putDataAsync(payload, metadata: metadata)
        let url = try await ref.downloadURL()
        return url.absoluteString
    }

    func uploadTenantHeroImage(tenantId: String, imageData: Data) async throws -> String {
        let storage = Storage.storage()
        let ref = storage.reference().child("tenants/\(tenantId)/hero.jpg")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let payload = ImageUploadPreprocessor.prepareJPEGForUpload(imageData, maxLongEdge: 2400, compressionQuality: 0.84)
        _ = try await ref.putDataAsync(payload, metadata: metadata)
        let url = try await ref.downloadURL()
        return url.absoluteString
    }

    func uploadTenantGalleryImage(tenantId: String, imageData: Data) async throws -> String {
        let storage = Storage.storage()
        let name = UUID().uuidString + ".jpg"
        let ref = storage.reference().child("tenants/\(tenantId)/gallery/\(name)")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let payload = ImageUploadPreprocessor.prepareJPEGForUpload(imageData, maxLongEdge: 1680, compressionQuality: 0.82)
        _ = try await ref.putDataAsync(payload, metadata: metadata)
        let url = try await ref.downloadURL()
        return url.absoluteString
    }

    func uploadCharterBoatImage(tenantId: String, imageData: Data) async throws -> String {
        let storage = Storage.storage()
        let name = UUID().uuidString + ".jpg"
        let ref = storage.reference().child("tenants/\(tenantId)/boats/\(name)")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let payload = ImageUploadPreprocessor.prepareJPEGForUpload(imageData, maxLongEdge: 1680, compressionQuality: 0.82)
        _ = try await ref.putDataAsync(payload, metadata: metadata)
        let url = try await ref.downloadURL()
        return url.absoluteString
    }

    func uploadTenantServiceImage(tenantId: String, serviceId: String, imageData: Data) async throws -> String {
        let storage = Storage.storage()
        let name = UUID().uuidString + ".jpg"
        let ref = storage.reference().child("tenants/\(tenantId)/services/\(serviceId)/\(name)")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let payload = ImageUploadPreprocessor.prepareJPEGForUpload(imageData, maxLongEdge: 1680, compressionQuality: 0.82)
        _ = try await ref.putDataAsync(payload, metadata: metadata)
        let url = try await ref.downloadURL()
        return url.absoluteString
    }

    func uploadProviderGalleryImage(tenantId: String, providerUid: String, imageData: Data) async throws -> String {
        let storage = Storage.storage()
        let name = UUID().uuidString + ".jpg"
        let ref = storage.reference().child("tenants/\(tenantId)/providers/\(providerUid)/gallery/\(name)")
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let payload = ImageUploadPreprocessor.prepareJPEGForUpload(imageData, maxLongEdge: 1680, compressionQuality: 0.82)
        _ = try await ref.putDataAsync(payload, metadata: metadata)
        let url = try await ref.downloadURL()
        return url.absoluteString
    }

    func updateProviderGallery(memberUid: String?, imageURLs: [String]) async throws -> [String] {
        var payload: [String: Any] = ["providerGalleryImages": imageURLs]
        if let memberUid, !memberUid.isEmpty {
            payload["memberUid"] = memberUid
        }
        let result = try await functions.httpsCallable("updateProviderGallery").call(payload)
        let data = result.data as? [String: Any]
        return data?["providerGalleryImages"] as? [String] ?? imageURLs
    }

    /// Project `tenants/{id}` website fields onto `publicSites/{slug}` (hero photo, gallery, etc.).
    func syncMyPublicSite() async throws {
        _ = try await functions.httpsCallable("syncMyPublicSite").call([:])
    }

    private func createTenant(
        displayName: String,
        slug: String,
        industry: String,
        ownerUid: String,
        subscriptionPlan: String
    ) async throws -> String {
        let ref = db.collection("tenants").document()
        let plan = SubscriptionPlan.normalized(fromFirestore: subscriptionPlan)
        var data: [String: Any] = [
            "slug": slug,
            "displayName": displayName,
            "industry": plan.isCharterPlan ? BookingTemplate.charters.rawValue : industry,
            "ownerUid": ownerUid,
            "subscriptionPlan": plan.rawValue,
            "subscriptionStatus": "trialing",
            "isActive": true,
            "bookingModeDefault": plan.isCharterPlan ? "calendar_slots" : "request",
            "bookingMode": plan.isCharterPlan ? "calendar_slots" : "form",
            "requireApprovalForSlotBookings": true,
            "maxBookingWindowDays": 30,
            "bufferMinutes": 15,
            "workflow": [
                "confirmationType": ProviderWorkflow.default.confirmationType.rawValue,
                "responseTimeHours": ProviderWorkflow.default.responseTimeHours,
                "bookingMode": plan.isCharterPlan ? "calendar_slots" : "form"
            ]
        ]
        if plan.isCharterPlan {
            data["shopEnabled"] = true
            data["charterBoats"] = []
            data["charterBoatSetupPending"] = true
            data["charterOnboardingVersion"] = 1
        }
        try await ref.setData(data)
        return ref.documentID
    }

    /// Convert Firestore Timestamp values to seconds since 1970 for JSON decoding
    private func firestoreDictToJSONCompatible(_ dict: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in dict {
            if let ts = value as? Timestamp {
                result[key] = ts.dateValue().timeIntervalSince1970
            } else if let arr = value as? [Any] {
                result[key] = arr.map { item -> Any in
                    if let ts = item as? Timestamp { return ts.dateValue().timeIntervalSince1970 }
                    return item
                }
            } else if let sub = value as? [String: Any] {
                result[key] = firestoreDictToJSONCompatible(sub)
            } else {
                result[key] = value
            }
        }
        return result
    }

    private func parseProviderProfile(data: [String: Any]) -> ProviderProfile? {
        guard let business = data["business"] as? String,
              let email = data["email"] as? String,
              let subscriptionPlan = data["subscriptionPlan"] as? String else { return nil }
        let firstName = (data["firstName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lastName = (data["lastName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallbackName = (data["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let composedName = "\(firstName) \(lastName)".trimmingCharacters(in: .whitespacesAndNewlines)
        let name = composedName.isEmpty ? fallbackName : composedName
        let industry = (data["industry"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "custom"
        let profilePhotoUrl = (data["profilePhotoUrl"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let subscriptionStatus = data["subscriptionStatus"] as? String ?? "active"
        let createdAt = (data["createdAt"] as? Timestamp)?.dateValue()

        var availability = ProviderAvailability.default
        if let avail = data["availability"] as? [String: Any] {
            if let slots = avail["timeSlots"] as? [[String: Any]], !slots.isEmpty {
                availability.timeSlots = slots.enumerated().map { i, s in
                    TimeSlot(
                        id: "\(i)",
                        open: s["open"] as? Int ?? 9,
                        close: s["close"] as? Int ?? 18
                    )
                }
            } else if let open = avail["openHour"] as? Int, let close = avail["closeHour"] as? Int {
                availability.timeSlots = [TimeSlot(open: open, close: close)]
            }
            availability.daysOpen = avail["daysOpen"] as? [Int] ?? availability.daysOpen
            availability.timeZone = avail["timeZone"] as? String ?? availability.timeZone
            availability.blockedDates = avail["blockedDates"] as? [String] ?? []
            availability.availableDates = avail["availableDates"] as? [String] ?? []
            if let onlineWeekly = BusinessHoursWeekly.fromFirestore(avail["onlineBookableWeekly"]) {
                availability.onlineBookableWeekly = onlineWeekly
            }
            availability.onlineSlotsConfigured = avail["onlineSlotsConfigured"] as? Bool == true
                || availability.onlineBookableWeekly != nil
            if let step = avail["onlineSlotStepMinutes"] as? Int, step >= 5, step <= 180 {
                availability.onlineSlotStepMinutes = step
            }
            availability.onlineSlotPatterns = OnlineBookableSlotPattern.parseList(avail["onlineSlotPatterns"])
            availability.blockedTimeRanges = BlockedTimeRange.parseList(avail["blockedTimeRanges"])
        }

        var workflow = ProviderWorkflow.default
        if let wf = data["workflow"] as? [String: Any] {
            if let typeRaw = wf["confirmationType"] as? String, let type = BookingConfirmationType(rawValue: typeRaw) {
                workflow.confirmationType = type
            } else if let modeRaw = wf["mode"] as? String {
                workflow.confirmationType = (modeRaw == "fixed_slots") ? .instantBook : .requestApprove
            }
            workflow.responseTimeHours = wf["responseTimeHours"] as? Int ?? workflow.responseTimeHours
            workflow.depositAmount = wf["depositAmount"] as? Double
        }

        let tenantId = data["tenantId"] as? String
        let tenantSlug = data["tenantSlug"] as? String
        let appTourPending = AppTourStore.isAppTourPending(from: data)

        return ProviderProfile(
            tenantId: tenantId,
            tenantSlug: tenantSlug,
            name: name,
            firstName: firstName,
            lastName: lastName,
            profilePhotoUrl: profilePhotoUrl,
            business: business,
            industry: industry,
            email: email,
            subscriptionPlan: subscriptionPlan,
            subscriptionStatus: subscriptionStatus,
            availability: availability,
            workflow: workflow,
            createdAt: createdAt,
            appTourPending: appTourPending
        )
    }
}
