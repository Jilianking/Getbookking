//
//  ShopManagerView.swift
//
//  Drawer shop manager: stats, catalog / orders / analytics tabs (shop manager mockup).
//

import SwiftUI
import PhotosUI
import UIKit
import MapKit
import CoreLocation

// MARK: - Hub

private enum ShopManagerTab: String, CaseIterable, Identifiable {
    case catalog
    case orders
    case analytics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .catalog: return "Catalog"
        case .orders: return "Orders"
        case .analytics: return "Analytics"
        }
    }
}

struct ShopManagerView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var sessionStore: TenantSessionStore
    @StateObject private var viewModel = DesignViewModel()
    var drawerState: DrawerState
    let sectionTitle: String

    @State private var selectedTab: ShopManagerTab = .catalog
    @State private var ordersFilter: ShopOrderFilter = .all
    @State private var showSettings = false
    @State private var selectedOrder: ShopOrder?
    @State private var pendingOpenOrderId: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    shopHeader

                    if let msg = viewModel.errorMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundColor(.red)
                    }

                    statsRow
                    tabPicker
                    tabContent
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .appScreenBackground()
            .appNavigationChrome()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: { drawerState.isOpen = true }) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(AppDesign.textPrimary)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .foregroundStyle(AppDesign.textPrimary)
                    }
                }
            }
            .refreshable {
                await viewModel.loadData(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
            }
            .task {
                await viewModel.loadData(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                applyShopOpenOrderIdIfNeeded()
            }
            .onReceive(NotificationCenter.default.publisher(for: .tenantLogoDidChange)) { note in
                if let url = note.userInfo?["logoUrl"] as? String {
                    viewModel.syncLogoUrlFromExternal(url)
                }
            }
            .onChange(of: drawerState.shopOpenOrderId) { _, orderId in
                if orderId != nil {
                    applyShopOpenOrderIdIfNeeded()
                }
            }
            .onChange(of: viewModel.shopOrders.count) { _, _ in
                applyShopOpenOrderIdIfNeeded()
            }
            .sheet(item: $selectedOrder) { order in
                ShopOrderDetailSheet(
                    viewModel: viewModel,
                    order: order,
                    drawerState: drawerState
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showSettings) {
                ShopSettingsSheet(viewModel: viewModel, drawerState: drawerState)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    /// Activity bell deep link — switch to Orders and open the matching sheet.
    private func applyShopOpenOrderIdIfNeeded() {
        if let incoming = drawerState.shopOpenOrderId {
            drawerState.shopOpenOrderId = nil
            pendingOpenOrderId = incoming
            ordersFilter = .all
            withAnimation(.easeInOut(duration: 0.15)) { selectedTab = .orders }
        }
        guard let target = pendingOpenOrderId,
              let match = viewModel.shopOrders.first(where: { $0.id == target })
        else { return }
        pendingOpenOrderId = nil
        selectedOrder = match
    }

    private var shopHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("MY SHOP")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .tracking(0.8)
            Text("My shop")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(AppDesign.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    private var statsRow: some View {
        HStack(spacing: 10) {
            ShopStatTile(
                value: viewModel.shopOrders.isEmpty ? "—" : String(format: "$%.0f", Double(viewModel.shopOrdersRevenueCents) / 100.0),
                caption: "Revenue",
                valueColor: AppDesign.accentBlue
            ) {
                showOrders()
            }
            ShopStatTile(
                value: viewModel.shopOrders.isEmpty ? "—" : "\(viewModel.shopOrders.count)",
                caption: "Orders",
                valueColor: AppDesign.accentRed
            ) {
                showOrders()
            }
            ShopStatTile(
                value: "\(viewModel.products.count)",
                caption: "Products",
                valueColor: AppDesign.textPrimary
            ) {
                withAnimation(.easeInOut(duration: 0.15)) { selectedTab = .catalog }
            }
        }
    }

    private var tabPicker: some View {
        HStack(spacing: 0) {
            ForEach(ShopManagerTab.allCases) { tab in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(tab.title)
                        if tab == .orders, viewModel.shopUnreadOrderCount > 0 {
                            Text("\(viewModel.shopUnreadOrderCount)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AppDesign.accentRed)
                                .clipShape(Capsule())
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(selectedTab == tab ? AppDesign.textPrimary : AppDesign.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(selectedTab == tab ? AppDesign.cardBackground : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(AppDesign.searchBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .catalog:
            ShopProductCatalogContent(viewModel: viewModel, style: .hub)
        case .orders:
            ShopOrdersTabContent(
                viewModel: viewModel,
                drawerState: drawerState,
                filter: $ordersFilter,
                selectedOrder: $selectedOrder
            )
        case .analytics:
            ShopAnalyticsTabContent(viewModel: viewModel, onShowOrders: showOrders)
        }
    }

    private func showOrders(_ filter: ShopOrderFilter = .all) {
        ordersFilter = filter
        withAnimation(.easeInOut(duration: 0.15)) { selectedTab = .orders }
    }
}

// MARK: - Analytics tab

private struct ShopAnalyticsTabContent: View {
    @ObservedObject var viewModel: DesignViewModel
    var onShowOrders: (ShopOrderFilter) -> Void = { _ in }
    @State private var selectedRange: ShopAnalyticsRange = .days30

    private var snapshot: ShopAnalyticsSnapshot {
        ShopAnalyticsSnapshot.build(orders: viewModel.shopOrders, range: selectedRange)
    }

    private var maxDailyRevenue: Int {
        snapshot.dailyRevenue.map(\.revenueCents).max() ?? 0
    }

    private var maxProductRevenue: Int {
        snapshot.topProducts.map(\.revenueCents).max() ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ShopAnalyticsRange.allCases) { range in
                        let selected = selectedRange == range
                        Button {
                            selectedRange = range
                        } label: {
                            Text(range.chipLabel)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? AppDesign.chipSelectedForeground : AppDesign.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(selected ? AppDesign.chipSelectedBackground : AppDesign.cardBackground)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule()
                                        .stroke(selected ? Color.clear : AppDesign.chipBorder, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if viewModel.shopOrders.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("No shop data yet")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Analytics appear after your first shop order.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ShopAnalyticsMetricTile(title: "Revenue", value: snapshot.formattedTotalRevenue, tint: AppDesign.accentBlue) {
                        onShowOrders(.all)
                    }
                    ShopAnalyticsMetricTile(title: "Orders", value: "\(snapshot.orderCount)", tint: AppDesign.accentRed) {
                        onShowOrders(.all)
                    }
                    ShopAnalyticsMetricTile(title: "Avg order", value: snapshot.orderCount > 0 ? snapshot.formattedAverageOrder : "—", tint: AppDesign.textPrimary) {
                        onShowOrders(.all)
                    }
                    ShopAnalyticsMetricTile(title: "Fulfilled", value: snapshot.formattedFulfillmentRate, tint: AppDesign.accentGreen) {
                        onShowOrders(.fulfilled)
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Revenue")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.textPrimary)
                    if snapshot.dailyRevenue.isEmpty {
                        Text("No revenue in this period.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(snapshot.dailyRevenue) { row in
                            Button { onShowOrders(.all) } label: {
                                ShopAnalyticsBarRow(
                                    label: row.label,
                                    valueLabel: row.revenueCents > 0 ? row.formattedRevenue : "—",
                                    value: row.revenueCents,
                                    maxValue: max(maxDailyRevenue, 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .appCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text("Top products")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.textPrimary)
                    if snapshot.topProducts.isEmpty {
                        Text("No product sales in this period.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(snapshot.topProducts) { product in
                            Button { onShowOrders(.all) } label: {
                                ShopAnalyticsBarRow(
                                    label: product.name,
                                    valueLabel: product.formattedRevenue,
                                    value: product.revenueCents,
                                    maxValue: max(maxProductRevenue, 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .appCard()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Order status")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                    HStack(spacing: 8) {
                        ShopAnalyticsStatusChip(label: "Pending", count: snapshot.pendingCount, color: AppDesign.brandWarm) {
                            onShowOrders(.pending)
                        }
                        ShopAnalyticsStatusChip(label: "Fulfilled", count: snapshot.fulfilledCount, color: AppDesign.accentGreen) {
                            onShowOrders(.fulfilled)
                        }
                        ShopAnalyticsStatusChip(label: "Cancelled", count: snapshot.cancelledCount, color: AppDesign.textSecondary) {
                            onShowOrders(.cancelled)
                        }
                    }
                }
                .padding(14)
                .appCard()

                ShareLink(item: snapshot.exportCSV(orders: viewModel.shopOrders)) {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .appCard()

                Text("Revenue is estimated from order totals. Paid checkout and site traffic tracking coming in a later update.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct ShopAnalyticsMetricTile: View {
    let title: String
    let value: String
    var tint: Color = AppDesign.textPrimary
    var action: (() -> Void)? = nil

    var body: some View {
        Group {
            if let action {
                Button(action: action) { tileContent }
                    .buttonStyle(.plain)
            } else {
                tileContent
            }
        }
    }

    private var tileContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .appCard()
    }
}

private struct ShopAnalyticsBarRow: View {
    let label: String
    let valueLabel: String
    let value: Int
    let maxValue: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(AppDesign.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text(valueLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppDesign.textSecondary)
            }
            GeometryReader { geo in
                let width = maxValue > 0 ? geo.size.width * CGFloat(value) / CGFloat(maxValue) : 0
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(AppDesign.searchBackground)
                        .frame(height: 8)
                    Capsule()
                        .fill(AppDesign.chartBarFill)
                        .frame(width: max(value > 0 ? 8 : 0, width), height: 8)
                }
            }
            .frame(height: 8)
        }
    }
}

private struct ShopAnalyticsStatusChip: View {
    let label: String
    let count: Int
    let color: Color
    var action: (() -> Void)? = nil

    var body: some View {
        Group {
            if let action {
                Button(action: action) { chipContent }
                    .buttonStyle(.plain)
            } else {
                chipContent
            }
        }
    }

    private var chipContent: some View {
        VStack(spacing: 4) {
            Text("\(count)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(color)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(AppDesign.searchBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Orders tab

private enum ShopOrderFilter: String, CaseIterable, Identifiable {
    case all
    case new
    case pending
    case fulfilled
    case cancelled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .new: return "New"
        case .pending: return "Pending"
        case .fulfilled: return "Fulfilled"
        case .cancelled: return "Cancelled"
        }
    }

    func matches(_ order: ShopOrder) -> Bool {
        switch self {
        case .all: return true
        case .new:
            let s = order.statusLower
            return (s == ShopOrderStatus.pending || s == ShopOrderStatus.paid) && order.readAt == nil
        case .pending:
            let s = order.statusLower
            return s == ShopOrderStatus.pending || s == ShopOrderStatus.paid
        case .fulfilled: return order.statusLower == ShopOrderStatus.fulfilled
        case .cancelled: return order.statusLower == ShopOrderStatus.cancelled
        }
    }
}

private struct ShopOrdersTabContent: View {
    @ObservedObject var viewModel: DesignViewModel
    var drawerState: DrawerState
    @Binding var filter: ShopOrderFilter
    @Binding var selectedOrder: ShopOrder?
    @State private var searchText = ""

    private var filteredOrders: [ShopOrder] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return viewModel.shopOrders.filter { order in
            guard filter.matches(order) else { return false }
            guard !q.isEmpty else { return true }
            if order.displayCustomerName.lowercased().contains(q) { return true }
            if (order.notes ?? "").lowercased().contains(q) { return true }
            return order.lineItems.contains {
                $0.name.lowercased().contains(q)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            AppSearchField(placeholder: "Search orders", text: $searchText)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ShopOrderFilter.allCases) { item in
                        let selected = filter == item
                        Button {
                            filter = item
                        } label: {
                            Text(item.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? AppDesign.chipSelectedForeground : AppDesign.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(selected ? AppDesign.chipSelectedBackground : AppDesign.cardBackground)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule()
                                        .stroke(selected ? Color.clear : AppDesign.chipBorder, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if viewModel.shopOrders.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("No orders yet")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Orders appear when customers checkout from your shop.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else if filteredOrders.isEmpty {
                Text("No orders match your search.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else {
                ForEach(filteredOrders) { order in
                    ShopHubOrderRow(order: order) {
                        selectedOrder = order
                    }
                }
            }

            if !viewModel.shopOrders.isEmpty {
                Text("\(filteredOrders.count) of \(viewModel.shopOrders.count) orders")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 4)
            }
        }
    }
}

private struct ShopHubOrderRow: View {
    let order: ShopOrder
    let onTap: () -> Void

    private var createdLabel: String {
        guard let created = order.createdAt else { return "" }
        let interval = Date().timeIntervalSince(created)
        if interval < 3600 { return "\(max(1, Int(interval / 60)))m ago" }
        if interval < 86400 { return "\(Int(interval / 3600))h ago" }
        return created.formatted(.dateTime.month(.abbreviated).day())
    }

    private var statusColors: (foreground: Color, background: Color) {
        switch order.statusLower {
        case ShopOrderStatus.pending:
            return (AppDesign.brandWarm, AppDesign.brandCream)
        case ShopOrderStatus.paid:
            return (AppDesign.accentGreen, AppDesign.accentGreen.opacity(0.14))
        case ShopOrderStatus.fulfilled:
            return (AppDesign.accentGreen, AppDesign.accentGreen.opacity(0.14))
        case ShopOrderStatus.cancelled:
            return (AppDesign.textSecondary, AppDesign.searchBackground)
        case ShopOrderStatus.refunded, ShopOrderStatus.partiallyRefunded:
            return (AppDesign.brandWarm, AppDesign.brandCream)
        default:
            return (AppDesign.textSecondary, AppDesign.searchBackground)
        }
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                if order.isUnread && (order.statusLower == ShopOrderStatus.pending || order.statusLower == ShopOrderStatus.paid) {
                    Circle()
                        .fill(AppDesign.accentBlue)
                        .frame(width: 8, height: 8)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(order.displayCustomerName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.textPrimary)
                        .lineLimit(1)
                    Text(order.itemSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if !createdLabel.isEmpty {
                        Text(createdLabel)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 8) {
                    Text(order.formattedTotal)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.textPrimary)
                    Text(ShopOrderStatus.displayLabel(for: order.status))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(statusColors.foreground)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(statusColors.background)
                        .clipShape(Capsule())
                }
            }
            .padding(12)
            .appCard()
        }
        .buttonStyle(.plain)
    }
}

private struct ShopOrderDetailSheet: View {
    @ObservedObject var viewModel: DesignViewModel
    let order: ShopOrder
    var drawerState: DrawerState
    @EnvironmentObject var sessionStore: TenantSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var contactInAddressBook = false
    @State private var contactCheckDone = false
    @State private var contactSaved = false
    @State private var copiedField: CopiedContactField?

    private enum CopiedContactField: Equatable {
        case email
        case phone
    }

    private var currentOrder: ShopOrder {
        viewModel.shopOrders.first(where: { $0.id == order.id }) ?? order
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(currentOrder.formattedTotal)
                                .font(.title2.weight(.bold))
                            Spacer()
                            AppStatusPill(
                                text: ShopOrderStatus.displayLabel(for: currentOrder.status),
                                soft: true
                            )
                        }
                        if let created = currentOrder.createdAt {
                            Text(created.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if currentOrder.hasCustomerContact {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("CONTACT")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            if let name = currentOrder.customerName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                                Label(name, systemImage: "person.fill")
                                    .font(.subheadline)
                            }
                            contactEmailRow
                            contactPhoneRow
                            let canSaveContact = currentOrder.realCustomerEmail != nil
                                || !(currentOrder.customerPhone?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
                            if canSaveContact {
                                if contactCheckDone && !contactInAddressBook {
                                    Button {
                                        Task {
                                            contactSaved = await viewModel.addShopOrderCustomerToContacts(currentOrder)
                                            if contactSaved { contactInAddressBook = true }
                                        }
                                    } label: {
                                        Label("Add to contacts", systemImage: "person.crop.circle.badge.plus")
                                            .font(.subheadline.weight(.medium))
                                    }
                                } else if contactInAddressBook || contactSaved {
                                    Label("Saved to contacts", systemImage: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(AppDesign.accentGreen)
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .appCard()
                    }

                    if !currentOrder.lineItems.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("ITEMS")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(currentOrder.lineItems) { item in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name)
                                            .font(.subheadline.weight(.medium))
                                        Text("\(item.qty) × \(item.formattedUnitPrice)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(item.formattedLineTotal)
                                        .font(.subheadline.weight(.semibold))
                                }
                            }
                        }
                        .padding(14)
                        .appCard()
                    }

                    if let notes = currentOrder.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("NOTES")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(notes)
                                .font(.subheadline)
                                .foregroundStyle(AppDesign.textPrimary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .appCard()
                    }

                    if currentOrder.statusLower == ShopOrderStatus.pending || currentOrder.statusLower == ShopOrderStatus.paid {
                        VStack(spacing: 10) {
                            Button {
                                Task {
                                    await viewModel.updateShopOrderStatus(currentOrder, status: ShopOrderStatus.fulfilled)
                                }
                            } label: {
                                Text("Mark fulfilled")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(AppPrimaryButtonStyle())

                            Button(role: .destructive) {
                                Task {
                                    await viewModel.updateShopOrderStatus(currentOrder, status: ShopOrderStatus.cancelled)
                                }
                            } label: {
                                Text("Cancel order")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .appScreenBackground()
            .navigationTitle("Order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await viewModel.markShopOrderRead(currentOrder, sessionStore: sessionStore)
                if currentOrder.hasCustomerContact {
                    contactInAddressBook = await viewModel.isShopOrderCustomerInContacts(currentOrder)
                    contactCheckDone = true
                }
            }
        }
    }

    @ViewBuilder
    private var contactEmailRow: some View {
        if let email = currentOrder.realCustomerEmail {
            Button {
                copyContactValue(email, field: .email)
            } label: {
                HStack(spacing: 8) {
                    Label(email, systemImage: "envelope.fill")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.textPrimary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: copiedField == .email ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(copiedField == .email ? AppDesign.accentGreen : AppDesign.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copiedField == .email ? "Email copied" : "Copy email")
            .contextMenu {
                Button {
                    copyContactValue(email, field: .email)
                } label: {
                    Label("Copy Email", systemImage: "doc.on.doc")
                }
                if let mailURL = URL(string: "mailto:\(email)") {
                    Link(destination: mailURL) {
                        Label("Send Email", systemImage: "envelope")
                    }
                }
            }
        } else if currentOrder.isPlaceholderCustomerEmail {
            Label("Email pending", systemImage: "envelope")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var contactPhoneRow: some View {
        if let phone = currentOrder.customerPhone?.trimmingCharacters(in: .whitespacesAndNewlines), !phone.isEmpty {
            Button {
                copyContactValue(phone, field: .phone)
            } label: {
                HStack(spacing: 8) {
                    Label(phone, systemImage: "phone.fill")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.textPrimary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: copiedField == .phone ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(copiedField == .phone ? AppDesign.accentGreen : AppDesign.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copiedField == .phone ? "Phone copied" : "Copy phone")
            .contextMenu {
                Button {
                    copyContactValue(phone, field: .phone)
                } label: {
                    Label("Copy Phone", systemImage: "doc.on.doc")
                }
                let digits = phone.filter(\.isNumber)
                if !digits.isEmpty, let telURL = URL(string: "tel:\(digits)") {
                    Link(destination: telURL) {
                        Label("Call", systemImage: "phone")
                    }
                }
            }
        }
    }

    private func copyContactValue(_ value: String, field: CopiedContactField) {
        UIPasteboard.general.string = value
        copiedField = field
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await MainActor.run {
                if copiedField == field { copiedField = nil }
            }
        }
    }
}

// MARK: - Settings sheet

private struct ShopSettingsSheet: View {
    @ObservedObject var viewModel: DesignViewModel
    var drawerState: DrawerState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 0) {
                        Toggle(isOn: $viewModel.shopEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Shop page enabled")
                                    .font(.body.weight(.medium))
                                Text("Visible at /shop on your site")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(AppDesign.accentGreen)
                        .disabled(!viewModel.hasTenant || viewModel.isLoading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .onChange(of: viewModel.shopEnabled) { _, _ in
                            Task { await viewModel.savePublicPageVisibility() }
                        }

                        Divider().padding(.leading, 14)

                        NavigationLink {
                            ShopShippingSettingsView(viewModel: viewModel)
                        } label: {
                            HStack(alignment: .center, spacing: 12) {
                                Image(systemName: "shippingbox.fill")
                                    .font(.body)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, alignment: .center)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Shipping & pickup")
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(Color.primary)
                                    Text(
                                        viewModel.shopShippingEnabled
                                            ? "Shippo live rates on"
                                            : "Pickup and Shippo rates"
                                    )
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Divider().padding(.leading, 14)

                        Button {
                            dismiss()
                            drawerState.selectedSection = .payments
                            drawerState.isOpen = false
                        } label: {
                            HStack(alignment: .center, spacing: 12) {
                                Image(systemName: "creditcard.fill")
                                    .font(.body)
                                    .foregroundStyle(AppDesign.brandWarm)
                                    .frame(width: 28, alignment: .center)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Payment settings")
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(Color.primary)
                                    Text("Tax, Stripe dashboard — in Settings")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .appCard()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .appScreenBackground()
            .navigationTitle("Shop settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Stat tile

private struct ShopStatTile: View {
    let value: String
    let caption: String
    var valueColor: Color = AppDesign.textPrimary
    var action: (() -> Void)? = nil

    var body: some View {
        Group {
            if let action {
                Button(action: action) { tileContent }
                    .buttonStyle(.plain)
            } else {
                tileContent
            }
        }
    }

    private var tileContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(value)
                .font(.title3.weight(.bold))
                .foregroundStyle(valueColor)
            Text(caption)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .appCard()
    }
}

// MARK: - Inline coming soon (tab content)

private struct ShopInlineComingSoon: View {
    let title: String
    let tint: Color
    let bullets: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "clock.badge.checkmark")
                    .font(.title3)
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(title) coming soon")
                        .font(.headline)
                    Text("We're building this next.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                ForEach(bullets, id: \.self) { line in
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(tint.opacity(0.35))
                            .frame(width: 6, height: 6)
                            .padding(.top, 6)
                        Text(line)
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.textPrimary)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }
}

// MARK: - Shipping settings

/// Nearby carrier drop-off (saved for studio convenience; not used for rate quotes).
struct ShopDropOffSpot: Identifiable, Hashable {
    let id: String
    let name: String
    let street: String
    let city: String
    let state: String
    let zip: String
    let distanceMeters: CLLocationDistance?

    var subtitle: String {
        let cityLine = [city, [state, zip].filter { !$0.isEmpty }.joined(separator: " ")]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        var parts: [String] = []
        if !street.isEmpty { parts.append(street) }
        if !cityLine.isEmpty { parts.append(cityLine) }
        if let meters = distanceMeters, meters.isFinite {
            let miles = meters / 1609.344
            if miles < 10 {
                parts.append(String(format: "%.1f mi", miles))
            } else {
                parts.append(String(format: "%.0f mi", miles))
            }
        }
        return parts.joined(separator: " · ")
    }
}

struct ShopShippingSettingsView: View {
    @ObservedObject var viewModel: DesignViewModel

    @State private var dropOffResults: [ShopDropOffSpot] = []
    @State private var isSearchingDropOff = false
    @State private var dropOffSearchError: String?

    private var controlsDisabled: Bool {
        !viewModel.hasTenant || viewModel.isLoading || viewModel.isDemoReadOnly
    }

    var body: some View {
        Form {
            Section {
                Toggle("Local pickup", isOn: $viewModel.shopPickupEnabled)
                    .disabled(controlsDisabled)
                Toggle("Shipping (live carrier quotes)", isOn: $viewModel.shopShippingEnabled)
                    .disabled(controlsDisabled)
                Toggle("Show pickup address on checkout", isOn: $viewModel.shopShowPickupAddressOnCheckout)
                    .disabled(controlsDisabled)
            } header: {
                Text("How shipping works")
            } footer: {
                Text(
                    """
                    Checkout shows live carrier quotes from your business address/ZIP. The customer pays that shipping amount to you.

                    Bookking does not buy postage. After an order, pack the item, buy a label yourself (post office, UPS, Pirate Ship, etc.), and use the shipping money you collected.

                    Tip: set Weight (oz) and L×W×H on each product for the most accurate quotes. The default package below is only a fallback.
                    """
                )
            }

            Section {
                Text(viewModel.shopShippingQuoteOriginSummary)
                    .font(.subheadline)
                    .foregroundStyle(viewModel.shopShippingSearchAddressLine.isEmpty ? .secondary : .primary)
            } header: {
                Text("Quote from (business address)")
            } footer: {
                Text("Rates always use this address. Edit it under Design → Contact / location — not here.")
            }

            Section {
                shippingMeasureRow(
                    title: "Weight",
                    unit: "oz",
                    text: $viewModel.shopDefaultWeightOz
                )
                shippingMeasureRow(
                    title: "Length",
                    unit: "in",
                    text: $viewModel.shopDefaultLengthIn
                )
                shippingMeasureRow(
                    title: "Width",
                    unit: "in",
                    text: $viewModel.shopDefaultWidthIn
                )
                shippingMeasureRow(
                    title: "Height",
                    unit: "in",
                    text: $viewModel.shopDefaultHeightIn
                )
            } header: {
                Text("Default package (oz · L×W×H)")
            } footer: {
                Text(
                    """
                    Weight is in ounces (oz). Dimensions are length × width × height in inches.

                    Weigh a typical packed box (product + packing). Measure the outside of the box. These values are used only when a product has no shipping size set.
                    """
                )
            }

            Section {
                if viewModel.hasShopDropOffSelected {
                    Text(viewModel.shopDropOffSummary)
                        .font(.subheadline)
                    Button("Clear saved drop-off", role: .destructive) {
                        viewModel.clearShopDropOff()
                        dropOffResults = []
                    }
                    .disabled(controlsDisabled)
                }

                Button {
                    Task { await searchNearbyDropOffs() }
                } label: {
                    if isSearchingDropOff {
                        HStack {
                            ProgressView()
                            Text("Finding nearby spots…")
                        }
                    } else {
                        Label(
                            viewModel.hasShopDropOffSelected ? "Find a different drop-off" : "Find nearby drop-off",
                            systemImage: "mappin.and.ellipse"
                        )
                    }
                }
                .disabled(controlsDisabled || isSearchingDropOff || viewModel.shopShippingSearchAddressLine.isEmpty)

                if let dropOffSearchError, !dropOffSearchError.isEmpty {
                    Text(dropOffSearchError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                ForEach(dropOffResults) { spot in
                    Button {
                        viewModel.applyShopDropOff(spot)
                        dropOffResults = []
                        dropOffSearchError = nil
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(spot.name)
                                .foregroundStyle(.primary)
                            Text(spot.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(controlsDisabled)
                }
            } header: {
                Text("Where to drop off (optional)")
            } footer: {
                Text(
                    """
                    Look up the closest post office, UPS, or similar spot near your business. This is only a reminder for you — it does not change customer shipping quotes.

                    Add a business street address under Design → Contact first so we know where to search.
                    """
                )
            }
        }
        .navigationTitle("Shipping & pickup")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    Task { await viewModel.saveShopShippingSettings() }
                }
                .disabled(controlsDisabled)
            }
        }
        .onDisappear {
            Task { await viewModel.saveShopShippingSettings() }
        }
    }

    private func shippingMeasureRow(title: String, unit: String, text: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 96)
                .disabled(controlsDisabled)
            Text(unit)
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .leading)
        }
    }

    @MainActor
    private func searchNearbyDropOffs() async {
        dropOffSearchError = nil
        dropOffResults = []
        let query = viewModel.shopShippingSearchAddressLine
        guard !query.isEmpty else {
            dropOffSearchError = "Add your business address under Design → Contact first."
            return
        }

        isSearchingDropOff = true
        defer { isSearchingDropOff = false }

        do {
            let placemarks = try await CLGeocoder().geocodeAddressString(query)
            guard let center = placemarks.first?.location else {
                dropOffSearchError = "Couldn’t locate your business address. Check Design → Contact."
                return
            }

            let region = MKCoordinateRegion(
                center: center.coordinate,
                latitudinalMeters: 20_000,
                longitudinalMeters: 20_000
            )
            let queries = ["USPS", "post office", "UPS Store", "FedEx Office"]
            var byId: [String: ShopDropOffSpot] = [:]

            for q in queries {
                let request = MKLocalSearch.Request()
                request.naturalLanguageQuery = q
                request.region = region
                request.resultTypes = .pointOfInterest
                let response = try await MKLocalSearch(request: request).start()
                for item in response.mapItems {
                    guard let spot = ShopDropOffSpot(mapItem: item, from: center) else { continue }
                    if let existing = byId[spot.id] {
                        let old = existing.distanceMeters ?? .greatestFiniteMagnitude
                        let neu = spot.distanceMeters ?? .greatestFiniteMagnitude
                        if neu < old { byId[spot.id] = spot }
                    } else {
                        byId[spot.id] = spot
                    }
                }
            }

            let sorted = byId.values.sorted {
                ($0.distanceMeters ?? .greatestFiniteMagnitude) < ($1.distanceMeters ?? .greatestFiniteMagnitude)
            }
            dropOffResults = Array(sorted.prefix(8))
            if dropOffResults.isEmpty {
                dropOffSearchError = "No drop-off spots found nearby. Try refining your business address."
            }
        } catch {
            dropOffSearchError = error.localizedDescription
        }
    }
}

private extension ShopDropOffSpot {
    init?(mapItem: MKMapItem, from origin: CLLocation) {
        let placemark = mapItem.placemark
        let rawName = mapItem.name ?? placemark.name ?? "Drop-off"
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let streetNumber = placemark.subThoroughfare ?? ""
        let streetName = placemark.thoroughfare ?? ""
        let street = [streetNumber, streetName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let city = (placemark.locality ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let state = (placemark.administrativeArea ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let zip = (placemark.postalCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, (!street.isEmpty || !zip.isEmpty) else { return nil }

        let coord = placemark.coordinate
        let id = [
            name.lowercased(),
            street.lowercased(),
            city.lowercased(),
            String(format: "%.4f,%.4f", coord.latitude, coord.longitude),
        ].joined(separator: "|")

        var distance: CLLocationDistance?
        if let loc = placemark.location {
            distance = origin.distance(from: loc)
        } else if CLLocationCoordinate2DIsValid(coord) {
            distance = origin.distance(from: CLLocation(latitude: coord.latitude, longitude: coord.longitude))
        }

        self.init(
            id: id,
            name: name,
            street: street,
            city: city,
            state: state,
            zip: zip,
            distanceMeters: distance
        )
    }
}

// MARK: - Coming soon detail (pushed)

struct ShopComingSoonView: View {
    let title: String
    let tint: Color
    let bullets: [String]

    var body: some View {
        List {
            Section {
                Text("We're building this next. Planned capabilities:")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
            Section("Planned") {
                ForEach(bullets, id: \.self) { line in
                    Label {
                        Text(line)
                    } icon: {
                        Image(systemName: "circle.fill")
                            .font(.caption2)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.primary)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .tint(tint)
    }
}

// MARK: - Catalog presentation

private enum ShopCatalogStyle {
    case hub
    case embeddedManage
    case standalone
}

private enum ShopProductFormMode: Identifiable {
    case new
    case edit(Product)

    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let product): return product.id
        }
    }

    var editingProduct: Product? {
        if case .edit(let product) = self { return product }
        return nil
    }
}

private struct ShopProductCatalogContent: View {
    @ObservedObject var viewModel: DesignViewModel
    var style: ShopCatalogStyle

    @State private var searchText = ""
    @State private var productFormMode: ShopProductFormMode?

    private var filteredProducts: [Product] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return viewModel.products }
        return viewModel.products.filter {
            $0.name.lowercased().contains(query)
                || $0.category.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if style == .hub {
                catalogToolbar
            } else if !viewModel.shopEnabled && style == .standalone {
                ContentUnavailableView {
                    Label("Shop page is off", systemImage: "bag")
                } description: {
                    Text("Turn on Shop page enabled in Shop settings or Web Page Design → Shop.")
                }
            } else {
                if style == .embeddedManage {
                    embeddedIntro
                } else {
                    Text("Products on your site: name, photo, price, categories, and visibility.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if style != .standalone || viewModel.shopEnabled {
                productList
            }

            if style == .hub {
                Text("\(filteredProducts.count) of \(viewModel.products.count) products")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 4)
            }
        }
        .sheet(item: $productFormMode) { mode in
            ShopProductFormSheet(
                viewModel: viewModel,
                editingProduct: mode.editingProduct,
                onDismiss: { productFormMode = nil }
            )
            .presentationDetents([.large, .medium])
            .presentationDragIndicator(.visible)
        }
    }

    private var catalogToolbar: some View {
        HStack(spacing: 10) {
            AppSearchField(placeholder: "Search products", text: $searchText)
            Button {
                productFormMode = .new
            } label: {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(AppDesign.brandWarm)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add product")
        }
    }

    @ViewBuilder
    private var embeddedIntro: some View {
        EmptyView()
    }

    @ViewBuilder
    private var productList: some View {
        if viewModel.products.isEmpty && !viewModel.isUploadingProduct {
            VStack(spacing: 12) {
                Image(systemName: "bag")
                    .font(.system(size: style == .embeddedManage ? 28 : 36))
                    .foregroundStyle(.secondary)
                Text("No products yet")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if style == .hub {
                    Button("Add your first product") {
                        productFormMode = .new
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppDesign.brandWarm)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, style == .embeddedManage ? 16 : 28)
        }

        // Reordering is off while searching, because the list shows only some products.
        let canReorder = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && viewModel.products.count > 1
        ForEach(Array(filteredProducts.enumerated()), id: \.element.id) { index, product in
            let up: (() -> Void)? = canReorder && index > 0 ? { Task { await viewModel.moveProduct(product, by: -1) } } : nil
            let down: (() -> Void)? = canReorder && index < filteredProducts.count - 1 ? { Task { await viewModel.moveProduct(product, by: 1) } } : nil
            if style == .hub {
                ShopHubProductRow(product: product, showMove: canReorder, onMoveUp: up, onMoveDown: down) {
                    productFormMode = .edit(product)
                }
            } else {
                ShopManageProductRow(
                    product: product,
                    showMove: canReorder,
                    onMoveUp: up,
                    onMoveDown: down,
                    onEdit: { productFormMode = .edit(product) },
                    onDelete: { Task { await viewModel.deleteProduct(product) } }
                )
            }
        }

        if viewModel.isUploadingProduct {
            HStack {
                ProgressView()
                Text("Saving product…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        if style != .hub {
            Button {
                productFormMode = .new
            } label: {
                Label("Add Product", systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.medium))
            }
        }
    }
}

private let shopAccentPurple = Color(red: 0.52, green: 0.34, blue: 0.84)

/// Up / down arrows on a product row. An arrow that can't go further is dimmed.
@ViewBuilder
private func productMoveButtons(up: (() -> Void)?, down: (() -> Void)?) -> some View {
    VStack(spacing: 6) {
        Button { up?() } label: {
            Image(systemName: "chevron.up").font(.caption.weight(.bold)).frame(width: 28, height: 24)
        }
        .disabled(up == nil)
        .accessibilityLabel("Move up")
        Button { down?() } label: {
            Image(systemName: "chevron.down").font(.caption.weight(.bold)).frame(width: 28, height: 24)
        }
        .disabled(down == nil)
        .accessibilityLabel("Move down")
    }
    .buttonStyle(.plain)
    .foregroundStyle(.secondary)
    .opacity(up == nil && down == nil ? 0.3 : 1)
}

// MARK: - Hub product row

private struct ShopHubProductRow: View {
    let product: Product
    var showMove: Bool = false
    var onMoveUp: (() -> Void)? = nil
    var onMoveDown: (() -> Void)? = nil
    let onEdit: () -> Void

    private var statusLabel: String {
        product.isActive ? "Active" : "Hidden"
    }

    private var statusColors: (foreground: Color, background: Color) {
        product.isActive
            ? (AppDesign.accentGreen, AppDesign.accentGreen.opacity(0.14))
            : (AppDesign.textSecondary, AppDesign.searchBackground)
    }

    var body: some View {
        HStack(spacing: 12) {
            if showMove { productMoveButtons(up: onMoveUp, down: onMoveDown) }
            productThumb
            VStack(alignment: .leading, spacing: 4) {
                Text(product.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppDesign.textPrimary)
                    .lineLimit(1)
                Text(productSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(formattedPrice)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppDesign.textPrimary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 8) {
                Text(statusLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(statusColors.foreground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(statusColors.background)
                    .clipShape(Capsule())
                Button("Edit", action: onEdit)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(shopAccentPurple)
            }
        }
        .padding(12)
        .appCard()
    }

    private var productSubtitle: String {
        if !product.category.isEmpty {
            return product.category
        }
        return product.isActive ? "Listed on your site" : "Not visible on site"
    }

    private var formattedPrice: String {
        if let sale = product.salePrice {
            return "$\(String(format: "%.2f", sale))"
        }
        return "$\(String(format: "%.2f", product.price))"
    }

    @ViewBuilder
    private var productThumb: some View {
        if !product.imageUrl.isEmpty, let url = URL(string: product.imageUrl) {
            AsyncImage(url: url) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                Color(.systemGray5)
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(.systemGray5))
                .frame(width: 52, height: 52)
                .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
        }
    }
}

// MARK: - Manage / legacy product row

private struct ShopManageProductRow: View {
    let product: Product
    var showMove: Bool = false
    var onMoveUp: (() -> Void)? = nil
    var onMoveDown: (() -> Void)? = nil
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if showMove { productMoveButtons(up: onMoveUp, down: onMoveDown) }
            if !product.imageUrl.isEmpty, let url = URL(string: product.imageUrl) {
                AsyncImage(url: url) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    Color(.systemGray5)
                }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(.systemGray5))
                    .frame(width: 56, height: 56)
                    .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(product.name).font(.subheadline.weight(.medium))
                    if !product.isActive {
                        Text("Hidden")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(.systemGray5))
                            .clipShape(Capsule())
                    }
                }
                if !product.category.isEmpty {
                    Text(product.category).font(.caption).foregroundStyle(.secondary)
                }
                if let sale = product.salePrice, sale > 0, sale < product.price {
                    HStack(spacing: 6) {
                        Text("$\(String(format: "%.2f", product.price))")
                            .strikethrough()
                            .foregroundStyle(.secondary)
                        Text("$\(String(format: "%.2f", sale))")
                    }
                    .font(.caption.weight(.semibold))
                } else {
                    Text("$\(String(format: "%.2f", product.price))")
                        .font(.caption.weight(.semibold))
                }
            }
            Spacer()
            Button("Edit", action: onEdit)
                .font(.caption.weight(.semibold))
                .foregroundStyle(shopAccentPurple)
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash").font(.caption).foregroundStyle(.red)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Catalog (navigation wrapper)

struct ShopCatalogView: View {
    @ObservedObject var viewModel: DesignViewModel
    var embeddedInDesignManage: Bool = false

    var body: some View {
        Group {
            if embeddedInDesignManage {
                ShopProductCatalogContent(viewModel: viewModel, style: .embeddedManage)
                    .padding(14)
                    .appCard()
            } else if !viewModel.shopEnabled {
                ScrollView {
                    ShopProductCatalogContent(viewModel: viewModel, style: .standalone)
                        .padding(16)
                }
                .appScreenBackground()
            } else {
                ScrollView {
                    ShopProductCatalogContent(viewModel: viewModel, style: .standalone)
                        .padding(16)
                }
                .appScreenBackground()
            }
        }
        .navigationTitle(embeddedInDesignManage ? "" : "Catalog")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Add / edit product sheet

private struct ShopProductFormSheet: View {
    @ObservedObject var viewModel: DesignViewModel
    let editingProduct: Product?
    let onDismiss: () -> Void

    @State private var name: String
    @State private var category: String
    @State private var description: String
    @State private var price: String
    @State private var salePrice: String
    @State private var weightOz: String
    @State private var lengthIn: String
    @State private var widthIn: String
    @State private var heightIn: String
    @State private var isVisible: Bool
    @State private var imageItem: PhotosPickerItem? = nil
    @State private var imageData: Data? = nil
    @State private var cropItem: SingleImageCropSheetItem?
    @State private var showPhotoLoadError = false
    @State private var showDeleteConfirm = false

    private var isEditing: Bool { editingProduct != nil }

    private var parsedSalePrice: Double? {
        guard let value = Double(salePrice.trimmingCharacters(in: .whitespaces)), value > 0 else { return nil }
        return value
    }

    /// Same rule as the web editor: a sale price has to be lower than the price.
    private var saleProblem: String? {
        guard let sale = parsedSalePrice else { return nil }
        let regular = Double(price.trimmingCharacters(in: .whitespaces)) ?? 0
        return sale >= regular ? "The sale price needs to be lower than the price." : nil
    }

    init(viewModel: DesignViewModel, editingProduct: Product?, onDismiss: @escaping () -> Void) {
        self.viewModel = viewModel
        self.editingProduct = editingProduct
        self.onDismiss = onDismiss
        _name = State(initialValue: editingProduct?.name ?? "")
        _category = State(initialValue: editingProduct?.category ?? "")
        _description = State(initialValue: editingProduct?.description ?? "")
        _price = State(initialValue: editingProduct.map { String(format: "%.2f", $0.price) } ?? "")
        _salePrice = State(initialValue: editingProduct?.salePrice.map { String(format: "%.2f", $0) } ?? "")
        _weightOz = State(initialValue: editingProduct?.weightOz.map { String(format: "%g", $0) } ?? "")
        _lengthIn = State(initialValue: editingProduct?.lengthIn.map { String(format: "%g", $0) } ?? "")
        _widthIn = State(initialValue: editingProduct?.widthIn.map { String(format: "%g", $0) } ?? "")
        _heightIn = State(initialValue: editingProduct?.heightIn.map { String(format: "%g", $0) } ?? "")
        _isVisible = State(initialValue: editingProduct?.isActive ?? true)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(UploadImageAdvice.product)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    PhotosPicker(selection: $imageItem, matching: .images) {
                        productPhotoPicker
                    }
                    .buttonStyle(.plain)
                    .onChange(of: imageItem) { _, item in
                        Task { await loadPhoto(from: item) }
                    }
                    if imageData == nil,
                       let existingUrl = editingProduct?.imageUrl,
                       !existingUrl.isEmpty {
                        Button("Adjust framing") {
                            Task {
                                guard let image = await UploadRemoteImageLoader.image(from: existingUrl) else {
                                    showPhotoLoadError = true
                                    return
                                }
                                cropItem = SingleImageCropSheetItem(image: image)
                            }
                        }
                        .font(.subheadline)
                    }

                    shopSheetSectionHeader("Product info")
                    VStack(spacing: 0) {
                        shopSheetLabeledField(title: "Name") {
                            TextField("Product name", text: $name)
                                .textInputAutocapitalization(.words)
                        }
                        Divider().padding(.leading, 16)
                        shopSheetLabeledField(title: "Category") {
                            TextField("e.g. Shampoo", text: $category)
                                .textInputAutocapitalization(.words)
                        }
                        Divider().padding(.leading, 16)
                        shopSheetLabeledField(title: "Description") {
                            TextField("Optional", text: $description, axis: .vertical)
                                .lineLimit(2...4)
                                .textInputAutocapitalization(.sentences)
                        }
                    }
                    .appCard()

                    shopSheetSectionHeader("Pricing")
                    VStack(alignment: .leading, spacing: 8) {
                        Text("PRICE")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text("$")
                                .font(.title3.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("0.00", text: $price)
                                .keyboardType(.decimalPad)
                                .font(.title3.weight(.medium))
                        }
                        Divider()
                        Text("SALE PRICE (OPTIONAL)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text("$")
                                .font(.title3.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("None", text: $salePrice)
                                .keyboardType(.decimalPad)
                                .font(.title3.weight(.medium))
                        }
                        if let problem = saleProblem {
                            Text(problem)
                                .font(.caption)
                                .foregroundStyle(.red)
                        } else {
                            Text("Shown next to the regular price, which gets crossed out. Leave empty for no sale.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appCard()

                    shopSheetSectionHeader("Shipping")
                    VStack(spacing: 0) {
                        shopSheetLabeledField(title: "Weight (oz)") {
                            TextField("e.g. 16", text: $weightOz)
                                .keyboardType(.decimalPad)
                        }
                        Divider().padding(.leading, 16)
                        shopSheetLabeledField(title: "L × W × H (in)") {
                            HStack(spacing: 8) {
                                TextField("L", text: $lengthIn)
                                    .keyboardType(.decimalPad)
                                TextField("W", text: $widthIn)
                                    .keyboardType(.decimalPad)
                                TextField("H", text: $heightIn)
                                    .keyboardType(.decimalPad)
                            }
                        }
                    }
                    .appCard()
                    Text("Needed for accurate USPS/UPS rates at checkout. You’re responsible for shipping and the shipping cost — weigh and measure the packed item carefully so the quote matches what you’ll pay when you buy the label.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle(isOn: $isVisible) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Visible on site")
                                .font(.body)
                            Text("Show in your shop section.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(AppDesign.accentGreen)

                    if isEditing {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Text("Delete product")
                                .frame(maxWidth: .infinity)
                        }
                        .padding(.top, 8)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .appScreenBackground()
            .navigationTitle(isEditing ? "Edit product" : "New product")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onDismiss)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "Save" : "Add") {
                        Task { await save() }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .sheet(item: $cropItem, onDismiss: { cropItem = nil }) { item in
                UploadImagePreparationSheet(
                    images: [item.image],
                    advice: UploadImageAdvice.product,
                    navigationTitle: "Product photo",
                    allowedChoices: viewModel.subscriptionPlan.isCharterPlan
                        ? [.square]
                        : UploadCropPresetMenu.product,
                    defaultChoice: .square,
                    onUseJPEGData: { dataList in
                        imageData = dataList.first
                        cropItem = nil
                    }
                )
            }
            .alert("Couldn't load photo", isPresented: $showPhotoLoadError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Try again or choose a different image from your library.")
            }
            .confirmationDialog(
                "Delete this product?",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    guard let product = editingProduct else { return }
                    Task {
                        await viewModel.deleteProduct(product)
                        onDismiss()
                    }
                }
            }
        }
    }

    private var productPhotoPicker: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
            if let data = imageData, let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1, contentMode: .fill)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(8)
            } else if let urlString = editingProduct?.imageUrl,
                      !urlString.isEmpty,
                      imageData == nil,
                      let url = URL(string: urlString) {
                AsyncImage(url: url) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    ProgressView()
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fill)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(8)
            } else {
                dashedPhotoPlaceholder
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private var dashedPhotoPlaceholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(.systemGray3), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
            VStack(spacing: 10) {
                Image(systemName: "photo")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text("Add photo")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func loadPhoto(from item: PhotosPickerItem?) async {
        guard let item else { return }
        guard let data = try? await item.loadTransferable(type: Data.self),
              !data.isEmpty,
              let uiImage = UIImage(data: data) else {
            await MainActor.run {
                imageItem = nil
                showPhotoLoadError = true
            }
            return
        }
        await MainActor.run {
            cropItem = SingleImageCropSheetItem(image: uiImage)
            imageItem = nil
        }
    }

    private func save() async {
        guard saleProblem == nil else { return }
        let parsedPrice = Double(price.trimmingCharacters(in: .whitespaces)) ?? 0
        let wOz = Double(weightOz.trimmingCharacters(in: .whitespaces))
        let lIn = Double(lengthIn.trimmingCharacters(in: .whitespaces))
        let wIn = Double(widthIn.trimmingCharacters(in: .whitespaces))
        let hIn = Double(heightIn.trimmingCharacters(in: .whitespaces))
        if let product = editingProduct {
            await viewModel.updateProduct(
                product,
                name: name,
                category: category,
                description: description,
                price: parsedPrice,
                salePrice: parsedSalePrice,
                imageData: imageData,
                isActive: isVisible,
                weightOz: wOz,
                lengthIn: lIn,
                widthIn: wIn,
                heightIn: hIn
            )
        } else {
            await viewModel.addProduct(
                name: name,
                category: category,
                description: description,
                price: parsedPrice,
                salePrice: parsedSalePrice,
                imageData: imageData,
                isActive: isVisible,
                weightOz: wOz,
                lengthIn: lIn,
                widthIn: wIn,
                heightIn: hIn
            )
        }
        onDismiss()
    }

    private func shopSheetSectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func shopSheetLabeledField<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color(.secondaryLabel))
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
