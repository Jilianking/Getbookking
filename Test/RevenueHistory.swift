//
//  RevenueHistory.swift
//
//  Card payment history shared by Home and Insights.
//

import Foundation
import FirebaseFunctions

enum RevenueHistory {
    /// Card payments for the last two years (so 12 months can compare with last year), 100 at a time.
    static func cardCharges(functions: Functions) async -> [(Date, Double)] {
        let start = Int((Calendar.current.date(byAdding: .day, value: -731, to: Date()) ?? Date()).timeIntervalSince1970)
        var charges: [(Date, Double)] = []
        var seen = Set<String>()
        var endTs: Int?
        for _ in 0..<15 {
            var payload: [String: Any] = ["startTimestampSeconds": start, "limit": 100]
            if let endTs { payload["endTimestampSeconds"] = endTs }
            guard let tx = try? await functions.httpsCallable("getConnectBalanceTransactions").call(payload) else { break }
            let list = (tx.data as? [String: Any])?["transactions"] as? [[String: Any]] ?? []
            // Page through Stripe's own rows (txn_…); studio-share rows from the ledger ride along.
            var oldest: Int?
            var stripeRows = 0
            for t in list {
                let created = (t["created"] as? NSNumber)?.intValue ?? 0
                guard created > 0 else { continue }
                let id = t["id"] as? String ?? ""
                if id.hasPrefix("txn_") {
                    stripeRows += 1
                    oldest = min(oldest ?? created, created)
                }
                let key = id.isEmpty ? "\(created):\((t["amount"] as? NSNumber)?.intValue ?? 0)" : id
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                guard (t["type"] as? String ?? "").lowercased() == "charge" else { continue }
                let amountCents = (t["net"] as? NSNumber)?.intValue ?? (t["amount"] as? NSNumber)?.intValue ?? 0
                charges.append((Date(timeIntervalSince1970: TimeInterval(created)), Double(abs(amountCents)) / 100))
            }
            guard stripeRows >= 100, let oldest, oldest > start else { break }
            endTs = oldest - 1
        }
        return charges
    }
}
