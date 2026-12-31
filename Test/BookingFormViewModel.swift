//
//  BookingFormViewModel.swift
//
//  Loads tenant data and submits to tenant bookingRequests when available.
//

import Foundation
import Combine
import FirebaseAuth

class BookingFormViewModel: ObservableObject {
    @Published var tenantId: String?
    @Published var tenantServices: [TenantService] = []
    @Published var legacyServices: [Service] = []
    @Published var availableTimeSlots: [String] = []
    @Published var isLoading = false
    @Published var isLoadingSlots = false
    @Published var isCharterPlan = false

    private var providerAvailability: ProviderAvailability = .default
    private let firebaseService = FirebaseService()

    var servicesForPicker: [(id: String, name: String, slug: String)] {
        if !tenantServices.isEmpty {
            return tenantServices.filter { $0.isActive }.map { (id: $0.id, name: $0.name, slug: $0.slug) }
        }
        return legacyServices.map { (id: $0.id, name: $0.name, slug: $0.name.lowercased().replacingOccurrences(of: " ", with: "")) }
    }

    var useTenantData: Bool { tenantId != nil }

    func loadData(isDemoMode: Bool) async {
        guard !isDemoMode, let uid = Auth.auth().currentUser?.uid else {
            await MainActor.run {
                tenantId = nil
                tenantServices = []
                isLoading = false
            }
            await firebaseService.fetchServices()
            await MainActor.run {
                legacyServices = firebaseService.services
                isLoading = false
            }
            return
        }
        await MainActor.run { isLoading = true }
        do {
            let profile = try await firebaseService.fetchProviderProfile(uid: uid)
            providerAvailability = profile?.availability ?? .default
            if let tid = profile?.tenantId {
                let services = try await firebaseService.fetchTenantServices(tenantId: tid)
                let tenant = try await firebaseService.fetchTenant(tenantId: tid)
                await MainActor.run {
                    tenantId = tid
                    tenantServices = services
                    legacyServices = []
                    isCharterPlan = SubscriptionPlan.normalized(
                        fromFirestore: tenant?["subscriptionPlan"] as? String
                    ).isCharterPlan
                    isLoading = false
                }
            } else {
                await firebaseService.fetchServices()
                await MainActor.run {
                    tenantId = nil
                    tenantServices = []
                    legacyServices = firebaseService.services
                    isLoading = false
                }
            }
        } catch {
            await firebaseService.fetchServices()
            await MainActor.run {
                tenantId = nil
                tenantServices = []
                legacyServices = firebaseService.services
                isLoading = false
            }
        }
    }

    func loadAvailableTimeSlots(for date: Date) async {
        await MainActor.run { isLoadingSlots = true; availableTimeSlots = [] }
        do {
            let slots = try await firebaseService.fetchAvailableTimeSlots(
                for: date,
                availability: providerAvailability
            )
            await MainActor.run {
                availableTimeSlots = slots
                isLoadingSlots = false
            }
        } catch {
            await MainActor.run {
                availableTimeSlots = []
                isLoadingSlots = false
            }
        }
    }

    func submitTenantBooking(
        customerName: String,
        customerEmail: String,
        customerPhone: String?,
        serviceId: String,
        serviceSlug: String,
        serviceName: String,
        preferredTime: String,
        requestedStartTime: Date?,
        notes: String?,
        addToClients: Bool = false
    ) async throws -> String {
        guard let tid = tenantId else { throw NSError(domain: "BookingForm", code: -1, userInfo: [NSLocalizedDescriptionKey: "No tenant configured"]) }
        var customerId: String?
        if addToClients {
            customerId = try await firebaseService.saveClientIfNew(
                tenantId: tid, name: customerName, email: customerEmail, phone: customerPhone
            )
        }
        if isCharterPlan, let start = requestedStartTime {
            var payload: [String: Any] = [
                "scheduledDate": BookingRequest.isoDateString(from: start),
                "scheduledStartMin": BookingRequest.minutesSinceMidnight(from: start),
                "preferredTime": preferredTime,
                "customerName": customerName,
                "customerEmail": customerEmail,
                "serviceId": serviceId,
                "serviceSlug": serviceSlug,
                "serviceName": serviceName,
                "status": "NEW",
            ]
            if let customerPhone { payload["customerPhone"] = customerPhone }
            if let notes { payload["notes"] = notes }
            if let svc = tenantServices.first(where: { $0.id == serviceId }),
               let dur = svc.durationMinutes, dur > 0 {
                payload["durationMinutes"] = dur
            }
            do {
                let requestId = try await firebaseService.syncCharterBookingSlot(payload)
                if let customerId {
                    try? await firebaseService.setBookingCustomer(tenantId: tid, requestId: requestId, customerId: customerId)
                }
                return requestId
            } catch {
                throw NSError(
                    domain: "BookingForm",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: FirebaseFunctionsErrorHelper.message(from: error)]
                )
            }
        }
        return try await firebaseService.createTenantBookingRequest(
            tenantId: tid,
            customerName: customerName,
            customerEmail: customerEmail,
            customerPhone: customerPhone,
            serviceId: serviceId,
            serviceSlug: serviceSlug,
            serviceName: serviceName,
            preferredTime: preferredTime,
            requestedStartTime: requestedStartTime,
            notes: notes,
            formResponses: nil,
            customerId: customerId
        )
    }

    func submitLegacyBooking(_ booking: Booking) async throws -> String {
        try await firebaseService.createBooking(booking)
    }
}
