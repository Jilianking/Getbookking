//
//  DesignViewModel.swift
//
//  Web page design: branding, form fields, services, contact.
//

import Foundation
import Combine
import SwiftUI
import UIKit
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions

enum DesignTab: String, CaseIterable {
    case template
    case home
    case gallery
    case book
    case about
    case team
    case shop
    /// Boat / Fishing charter plan manage tabs.
    case charters
    case howItWorks
    /// Site-wide settings (search and sharing).
    case site

    static let manageTabs: [DesignTab] = [.gallery, .book, .about, .team, .shop, .site]

    /// Manage segment tabs; omit `.team` when the tenant is Solo (no public team pages).
    static func manageTabs(showTeam: Bool) -> [DesignTab] {
        manageTabs(showTeam: showTeam, isCharterPlan: false)
    }

    /// Charter plan uses fishing-site tabs; other plans keep Gallery / Book / About / Team / Shop.
    static func manageTabs(showTeam: Bool, isCharterPlan: Bool) -> [DesignTab] {
        if isCharterPlan {
            return [.home, .charters, .howItWorks, .shop, .about, .book, .site]
        }
        var tabs: [DesignTab] = [.gallery, .book, .about]
        if showTeam { tabs.append(.team) }
        tabs.append(.shop)
        tabs.append(.site)
        return tabs
    }

    var manageSegmentTitle: String {
        switch self {
        case .gallery: return "Gallery"
        case .book: return "Book"
        case .about: return "About"
        case .team: return "Team"
        case .shop: return "Shop"
        case .charters: return "Charters"
        case .howItWorks: return "How it works"
        case .site: return "Site"
        default: return rawValue.capitalized
        }
    }

    /// Segment label; charter plan uses “Book now” to match the fishing site nav.
    func manageSegmentTitle(isCharterPlan: Bool) -> String {
        if isCharterPlan, self == .book { return "Book now" }
        return manageSegmentTitle
    }
}

/// Editable “Your experience” steps on Studio 12 home (`studio12ProcessSteps` in Firestore).
struct Studio12ProcessStep: Identifiable, Equatable {
    var id: Int
    var title: String
    var body: String
}

/// FAQ rows on Boat / Fishing charter How it works (`charterFaqs` in Firestore).
struct CharterFaq: Identifiable, Equatable {
    var id: Int
    var question: String
    var answer: String
}

/// Client testimonials on Blade / Studio 12 home (`reviews` in Firestore).
struct SiteReview: Identifiable, Equatable {
    var id: Int
    var quote: String
    var name: String
    /// Optional service label shown after the name (e.g. "Personal training").
    var service: String
}

class DesignViewModel: ObservableObject, BusinessHoursEditing {
    @Published var tenantId: String?
    @Published var tenantSlug: String?
    /// In-app Design WebView always loads the Bookking-hosted subdomain so edits show the app template
    /// (custom domains may still point at old DNS until cutover).
    @Published var bookingUrl: String = ""
    /// Customer-facing URL when a custom domain is connected (active).
    @Published var publicSiteUrl: String = ""
    @Published var customDomain: String? = nil
    @Published var customDomainStatus: String = "none"
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var saveSuccess = false
    /// True while browsing Design in a live demo (read-only; no Storage/Firestore writes).
    @Published private(set) var isDemoReadOnly = false
    /// Drives a friendly alert when the user tries to upload or save in demo mode.
    @Published var showDemoBlockedAlert = false
    @Published private(set) var isApplyingBladeStarters = false
    @Published private(set) var isSavingBladeServices = false
    /// True while a site template switch is writing + reloading the in-app preview.
    @Published private(set) var isApplyingWebTheme = false
    /// Set with `invalidateWebPreview()` on template switch; Design consumes it to hold the color patch until load.
    private(set) var holdPreviewColorPatchOnReload = false
    /// Initial fetch or template switch — disable Design pickers so overlapping applies cannot race.
    var isDesignChromeBusy: Bool { isLoading || isApplyingWebTheme }

    func consumeHoldPreviewColorPatchOnReload() -> Bool {
        guard holdPreviewColorPatchOnReload else { return false }
        holdPreviewColorPatchOnReload = false
        return true
    }
    /// Bumped when Firestore content affecting the public site changes so the in-app WKWebView reloads (same path would otherwise stay stale).
    @Published private(set) var webPreviewReloadToken: UInt64 = 0
    /// Bumped when site colors change in-app — Design patches WKWebView instead of full reload.
    @Published private(set) var webPreviewColorPatchToken: UInt64 = 0
    /// Set while Quick edit is active; flushed when the session ends (toggle off or leave Design).
    private(set) var pendingWebPreviewReload = false

    // Home: appearance + hero + featured work
    @Published var displayName: String = ""
    /// Google title and description (`seoTitle` / `seoDescription`). Empty means the site uses the business name.
    @Published var seoTitle: String = ""
    @Published var seoDescription: String = ""
    /// App business name from signup/settings (`businessName` / `users.business`); used as website fallback prompt.
    @Published var appBusinessName: String = ""
    @Published var logoUrl: String = ""
    /// Website header shows the shop name, the logo, or both (`webHeaderBrand`: name / logo / both). Same as the web editor.
    @Published var webHeaderBrand: String = "name"
    /// Website header cart icon; off keeps it hidden until a visitor has something in their cart.
    @Published var webHeaderCart: Bool = true
    /// Logo height in the website header, 24–64 px (bigger saved sizes show as 64) (`webLogoHeight`; 0 = template default).
    @Published var webLogoHeight: Int = 0
    /// Browser tab icon: the logo or the shop's first letter (`webTabIcon`: logo / letter).
    @Published var webTabIcon: String = "logo"
    @Published var isUploadingLogo = false
    /// Section layouts by slot ("about": "stack", "aboutAlign": "center"…), same map as the web editor.
    @Published var webSectionLayouts: [String: String] = [:]
    /// Photo beside a section's content, by section id: { url, side } or { own: true, side } for template photos.
    @Published var webSectionPhotos: [String: [String: Any]] = [:]
    /// Button looks by CTA key: outline / pill / link (solid is the default and isn't stored).
    @Published var webButtonStyles: [String: String] = [:]
    /// Section order and hidden sections per page: { home: { order: [...], sections: { id: { hidden } } } }.
    @Published var webPage: [String: Any] = [:]
    /// Sections the owner added (Text box, FAQ, Policies, Hours and map): `{ "blk-xxxx": { type, page, count } }`.
    @Published var webBlocks: [String: Any] = [:]
    @Published var isUploadingSectionPhoto = false
    @Published var heroImageUrl: String = ""
    /// Pixel size of the last uploaded hero JPEG; public site (all templates) matches this aspect so the live hero matches the in-app crop.
    @Published var heroImagePixelWidth: Int = 16
    @Published var heroImagePixelHeight: Int = 9
    @Published var isUploadingHero = false
    /// Shown only on `/gallery` (not on home featured strip).
    @Published var galleryImages: [String] = []
    @Published var isUploadingGallery = false
    /// Home featured strip only; order matters. Independent from `galleryImages`.
    @Published var featuredWorkImages: [String] = []
    @Published var isUploadingFeaturedWork = false
    @Published var galleryGridLayout: String = "3x1"
    /// Full-page `/gallery` layout; independent of template (Classic, Luxe, Blade, Stonecut, Studio 12).
    @Published var galleryLayoutStyle: GalleryLayoutStyle = .classicGrid
    @Published var backgroundColorHex: String = "#FFFFFF"
    @Published var cardSurfaceColorHex: String = "#F5F5F5"
    @Published var textColorHex: String = "#333333"
    @Published var primaryColorHex: String = "#000000"
    @Published var primaryColorHoverHex: String = "#333333"
    /// Accent text (eyebrows / labels). Independent from CTA fill (`primaryColorHex`).
    @Published var accentTextColorHex: String = "#000000"
    /// Per-CTA fill overrides keyed by `data-cta-key` / label `data-edit-key` (Classic first).
    @Published var webButtonColors: [String: String] = [:]
    /// Per-band fill overrides keyed by `data-bk-surface-key` (Classic first). Empty → palette role token.
    @Published var webSurfaceColors: [String: String] = [:]
    /// Gradient and fade-out backgrounds by surface key (same field as the web editor).
    @Published var webSurfaceGradients: [String: [String: String]] = [:]
    /// Per-field text color overrides (`data-edit-key`). Empty → inherit.
    @Published var webTextColors: [String: String] = [:]
    /// Per-field font sizes in px (`data-edit-key`).
    @Published var webTextFontSizes: [String: String] = [:]
    static let bookSubmitCopyKey = "wc.book.submit"
    static let bookSubmitDefaultLabel = "Request booking"
    static let charterQuoteCopyKey = "wc.charter.quote"
    static let charterQuoteByCopyKey = "wc.charter.quoteBy"
    /// Label on `/book` Request booking (non-Charter). Empty → template default.
    @Published var bookSubmitLabel: String = DesignViewModel.bookSubmitDefaultLabel
    /// Coalesces style-map Firestore writes so rapid paints cannot overwrite each other.
    private var styleMapPersistGeneration: Int = 0
    /// Menu drawer fill. Defaults to `primaryColor` when unset in Firestore.
    @Published var sidebarBackgroundColorHex: String = "#000000"
    /// Drawer link / title color. Empty → auto contrast from sidebar background.
    @Published var sidebarTextColorHex: String = ""
    /// Close (×) icon inside the drawer. Empty → auto contrast from sidebar background (not text color).
    @Published var sidebarCloseIconColorHex: String = ""
    @Published var successColorHex: String = "#22C55E"
    @Published var cardBorderRadius: Double = 12
    @Published var tagline: String = ""
    /// Luxe home hero line under the business name only (not booking / promo tagline).
    @Published var luxeHeroTagline: String = ""
    /// Luxe cream promo strip headline (above tagline + Book Now).
    @Published var luxePromoHeadline: String = ""
    /// Luxe home featured card strip (under hero): eyebrow + heading; empty uses “Gallery” / “Featured work” on the web.
    @Published var luxeFeaturedWorkEyebrow: String = ""
    @Published var luxeFeaturedWorkHeading: String = ""
    /// When false, the featured card strip is hidden on Luxe home (Gallery page must still be on to show it when true).
    @Published var luxeShowFeaturedWorkStrip: Bool = true
    /// Optional list under the featured strip on Luxe home; empty labels use “Services” / “What we offer”.
    @Published var luxeHomeServicesEyebrow: String = ""
    @Published var luxeHomeServicesHeading: String = ""
    /// When true, the home service list appears under the featured strip on the live Luxe site.
    @Published var luxeShowHomeServicesSection: Bool = false
    /// When true, the Luxe home service list is wrapped in `<details>` (starts collapsed on the web).
    @Published var luxeHomeServicesExpandableCard: Bool = false
    /// Blade hero italic line before the business name.
    @Published var bladeHeroTagline: String = ""
    /// Blade hero paragraph under the name (optional; falls back to About text on web).
    @Published var bladeHeroDescription: String = ""

    // MARK: - Studio 12 home only (`studio-12-v1`)
    /// Italic phrase in “Hair that reflects …” on Studio 12 hero (`heroTagline` in Firestore; web falls back to `heroSubtitle`).
    /// Boat / Fishing charter: primary hero headline.
    @Published var heroTagline: String = ""
    /// Boat / Fishing charter hero lead; also legacy Studio 12 fallback for `heroTagline`.
    @Published var heroSubtitle: String = ""
    /// Optional overrides; empty uses industry defaults on the site (`studio12HeroEyebrow` / headline).
    @Published var studio12HeroEyebrow: String = ""
    /// One line; the public site splits into two display lines (`… that …` or balanced at a space).
    @Published var studio12HeroHeadline: String = ""
    @Published var studio12PhilosophyImageUrl: String = ""
    @Published var studio12PhilosophyImagePixelWidth: Int = 16
    @Published var studio12PhilosophyImagePixelHeight: Int = 9
    @Published var isUploadingStudio12Philosophy = false
    /// Three parts separated by ` · ` (space–middle dot–space); site renders as three lines with the last in italics.
    @Published var studio12PhilosophyHeadline: String = ""
    @Published var studio12ProcessSteps: [Studio12ProcessStep] = Studio12IndustryCopy.processSteps(for: .custom)
    /// Boat / Fishing charter How it works FAQs (`charterFaqs` in Firestore).
    @Published var charterFaqs: [CharterFaq] = DesignViewModel.defaultCharterFaqs
    /// Home testimonials for Blade / Studio 12 (`reviews` in Firestore). Max 3 on the public site.
    @Published var reviews: [SiteReview] = []
    /// Meeting point shown on charter confirmation (`webCopyOverrides.wc.charter.meetingPoint`).
    @Published var charterMeetingPoint: String = "Garrison Bight Marina"
    /// Home quote card copy (`webCopyOverrides.wc.charter.quote` / `.quoteBy`; photo uses `galleryImages[0]`).
    @Published var charterHomeQuote: String = ""
    @Published var charterHomeQuoteBy: String = ""
    /// Two parts separated by ` · `; site renders first line + italic second line.
    @Published var studio12BookCtaHeadline: String = ""
    @Published var studio12BookCtaBody: String = ""
    @Published var studio12BookCtaImageUrl: String = ""
    @Published var studio12BookCtaImagePixelWidth: Int = 16
    @Published var studio12BookCtaImagePixelHeight: Int = 9
    @Published var isUploadingStudio12BookCta = false
    /// When false, the “What we offer” grid is hidden on the public home page (default on).
    @Published var studio12ShowServicesSection: Bool = true
    /// When false, the “How it works / Your experience” block is hidden (default on).
    @Published var studio12ShowProcessSection: Bool = true

    /// Classic home “What I offer”: when false, duration lines are hidden on the live site (`classicShowServiceDuration` in Firestore).
    @Published var classicShowServiceDuration: Bool = true
    /// Classic featured strip copy; empty strings use industry defaults on the web.
    @Published var classicFeaturedWorkEyebrow: String = ""
    @Published var classicFeaturedWorkHeading: String = ""
    @Published var classicFeaturedWorkSub: String = ""
    @Published var classicFeaturedWorkEmpty: String = ""
    /// Classic “What I offer” block labels; empty uses “Services” / “What I offer”.
    @Published var classicServicesEyebrow: String = ""
    @Published var classicServicesHeading: String = ""
    /// When true, the live Classic home wraps the service list in `<details>` (tap to expand).
    @Published var classicServicesExpandableCard: Bool = false

    /// Classic dark About band: three headline stats row (`classicShowAboutStats` in Firestore).
    @Published var classicShowAboutStats: Bool = true
    @Published var classicStatYearsValue: String = "8+"
    @Published var classicStatYearsLabel: String = "Years exp."
    @Published var classicStatClientsValue: String = "500+"
    @Published var classicStatClientsLabel: String = "Clients"
    @Published var classicStatRatedValue: String = "5★"
    @Published var classicStatRatedLabel: String = "Rated"
    /// Classic dark About band: small eyebrow above the headline (empty uses “About” on the web).
    @Published var classicAboutEyebrow: String = ""
    /// Classic About headline (plain text). Empty uses the industry default HTML on the web.
    @Published var classicAboutHeading: String = ""
    @Published var classicAboutImageUrl: String = ""
    @Published var classicAboutImagePixelWidth: Int = 16
    @Published var classicAboutImagePixelHeight: Int = 9
    @Published var isUploadingClassicAboutImage = false
    /// Charter About: show “Contact the captain” text-only block (explicit opt-in).
    @Published var showCharterContactCaptain: Bool = false

    // Section surfaces (Design tabs: Home / Gallery / About)
    /// Tattoo template default: warm paper — Featured, Gallery, and Book share this theme on the web.
    @Published var featuredWorkBackgroundColorHex: String = "#FAF8F5"
    @Published var featuredWorkTextColorHex: String = "#1C1917"
    @Published var bookingFormCardBackgroundColorHex: String = "#FFFFFF"
    @Published var galleryPageBackgroundColorHex: String = "#FAF8F5"
    @Published var galleryPageTextColorHex: String = "#1C1917"
    @Published var aboutSectionBackgroundColorHex: String = "#111111"
    @Published var aboutSectionTextColorHex: String = "#FFFFFF"
    /// Live quick-edit hero slot color (may differ from page bg when user paints the hero band).
    @Published var previewHeroSlotColorHex: String = "#FFFDF9"

    // Form fields
    @Published var formFields: [FormField] = []
    /// `/book` layout: `standard` (dropdowns) or `guided` (service grid + pills). Independent of `webThemeId`.
    @Published var bookingFormStyleId: String = BookingFormStyle.standard.rawValue
    @Published var guidedStepTitles: [String: String] = [:]
    @Published var guidedStepOrder: [GuidedFormStep] = GuidedFormStep.allCases

    // Services
    @Published var services: [TenantService] = []

    // Products (shop section)
    @Published var shopEnabled: Bool = false
    /// Offer local pickup at checkout (default on).
    @Published var shopPickupEnabled: Bool = true
    /// Show the pickup address line on the checkout website (default on).
    @Published var shopShowPickupAddressOnCheckout: Bool = true
    /// Offer Shippo live rates at checkout (requires SHIPPO_API_TOKEN on Functions).
    @Published var shopShippingEnabled: Bool = false
    /// Optional preferred drop-off (USPS/UPS/etc.) near the business — not used for Shippo rates.
    @Published var shopDropOffName: String = ""
    @Published var shopDropOffStreet: String = ""
    @Published var shopDropOffCity: String = ""
    @Published var shopDropOffState: String = ""
    @Published var shopDropOffZip: String = ""
    /// Default parcel when a product has no weight (ounces).
    @Published var shopDefaultWeightOz: String = "16"
    @Published var shopDefaultLengthIn: String = "8"
    @Published var shopDefaultWidthIn: String = "6"
    @Published var shopDefaultHeightIn: String = "4"
    /// Public `/gallery` route and gallery nav links (default on).
    @Published var showGalleryPage: Bool = true
    /// Public `/book` route and booking nav / primary CTAs (default on).
    @Published var showBookPage: Bool = true
    /// Public `/about` route and About nav link to that URL (default on).
    @Published var showAboutPage: Bool = true
    /// Public Charter `/charters` browse and trip-detail routes (default on).
    @Published var showChartersPage: Bool = true
    /// Public Charter `/how-it-works` route (default on).
    @Published var showHowItWorksPage: Bool = true
    /// Public `/team` roster page for Studio/Shop (default on).
    @Published var showTeamPage: Bool = true
    /// “Meet the team” strip on home before the footer (default on).
    @Published var showMeetTheTeamOnHome: Bool = true
    @Published var teamMemberVisibility: [TeamMemberVisibilityDraft] = []
    @Published var uploadingTeamMemberPhotoUid: String?
    @Published var products: [Product] = []
    @Published var shopOrders: [ShopOrder] = []
    @Published var isUploadingProduct = false

    // Template / industry (business type — set in Settings)
    @Published var industry: String?
    @Published var industryCustomLabel: String = ""
    /// From tenant `subscriptionPlan` (Harbor Charters → `charter`).
    @Published var subscriptionPlan: SubscriptionPlan = .solo
    /// Fleet from Settings → Boats (`tenants.charterBoats`).
    @Published var charterBoats: [CharterBoat] = []
    /// Public site layout variant; see `WebTheme`. Scoped to current `industry`.
    @Published var webThemeId: String = ""
    /// Curated color preset for the active template family (`webColorPaletteId` on tenant).
    @Published var webColorPaletteId: String = "original"

    /// Portfolio-style web templates (featured strip, gallery, booking chrome, sidebar).
    var usesPortfolioStyleWebChrome: Bool {
        (WebTheme(rawValue: webThemeId)?.family ?? .classic) == .classic
    }

    // Sidebar appearance (empty = auto-detect: black on white bg, white on colored bg)
    @Published var sidebarIconColorHome: String = ""
    @Published var sidebarIconColorBooking: String = ""

    // About: about text + contact
    @Published var aboutText: String = ""
    @Published var contactPhone: String = ""
    @Published var contactEmail: String = ""
    @Published var contactAddress: String = ""
    @Published var contactAddressSuite: String = ""
    /// Short line for marketing (e.g. city, state) — Blade hero eyebrow; full street stays in `contactAddress`.
    @Published var serviceArea: String = ""
    /// Parsed/edited with US state picker; composed into `serviceArea` on save.
    @Published var serviceCity: String = ""
    @Published var serviceStateAbbr: String = ""
    @Published var businessHours: String = ""
    @Published var businessHoursWeekly: BusinessHoursWeekly = .defaultOfficeHours
    @Published var businessHoursExceptions: [BusinessHoursException] = []
    @Published var instagramHandle: String = ""
    /// Shared footer settings (same `webFooter` field as the web editor).
    @Published var webFooter: [String: Any] = [:]
    @Published var showContactOnPage: Bool = true
    @Published var showBusinessHoursOnPage: Bool = true

    private let firebaseService = FirebaseService()
    private let functions = Functions.functions()

    var hasTenant: Bool { tenantId != nil }

    @discardableResult
    func blockIfDemoReadOnly(showAlert: Bool = true) -> Bool {
        guard isDemoReadOnly else { return false }
        if showAlert {
            showDemoBlockedAlert = true
        }
        return true
    }

    var serviceStateMenuLabel: String {
        let abbr = serviceStateAbbr.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if abbr.isEmpty { return "State" }
        return USStateServiceAreaFormatting.displayName(forAbbr: abbr) ?? abbr
    }

    func normalizeServiceCityTitleCase() {
        serviceCity = USStateServiceAreaFormatting.titleCaseWords(serviceCity)
    }

    func composeServiceAreaForPersistence() {
        serviceArea = USStateServiceAreaFormatting.composedServiceArea(city: serviceCity, stateAbbr: serviceStateAbbr)
    }

    static func composedStreetAddress(street: String, suite: String) -> String {
        let s = street.trimmingCharacters(in: .whitespacesAndNewlines)
        let u = suite.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return u }
        guard !u.isEmpty else { return s }
        return s + "\n" + u
    }

    static func contactPhoneForEditing(_ raw: String, charterPlan: Bool) -> String {
        charterPlan ? PhoneFormatting.formatAsYouType(raw) : raw
    }

    static func parsedStreetAndSuite(from tenant: [String: Any]?) -> (street: String, suite: String) {
        let storedSuite = (tenant?["contactAddressSuite"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let contactStreet = (tenant?["contactAddress"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !contactStreet.isEmpty {
            return (contactStreet, storedSuite)
        }
        let legacy = (tenant?["address"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !legacy.isEmpty else { return ("", storedSuite) }
        if !storedSuite.isEmpty {
            return (legacy.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? legacy, storedSuite)
        }
        let parts = legacy.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
        let street = parts.first.map(String.init) ?? legacy
        let suite = parts.count > 1 ? String(parts[1]) : ""
        return (street, suite)
    }

    static func normalizedInstagramHandle(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
    }

    private func contactAddressFirestoreUpdates() -> [String: Any] {
        let street = contactAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let suite = contactAddressSuite.trimmingCharacters(in: .whitespacesAndNewlines)
        let composed = Self.composedStreetAddress(street: street, suite: suite)
        return [
            "contactAddress": street,
            "contactAddressSuite": suite,
            "address": composed,
        ]
    }

    func invalidateWebPreview() {
        webPreviewReloadToken &+= 1
    }

    func bumpWebPreviewColorPatch() {
        webPreviewColorPatchToken &+= 1
    }

    func deferWebPreviewReload() {
        pendingWebPreviewReload = true
    }

    @MainActor
    func flushDeferredWebPreviewReloadIfNeeded() {
        guard pendingWebPreviewReload else { return }
        pendingWebPreviewReload = false
        invalidateWebPreview()
    }

    /// Matches `studio12SplitHeroHeadline` in `web/index.html`.
    private static func splitStudio12HeroHeadline(_ raw: String) -> (line1: String, line2: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return ("", "") }
        let ns = s as NSString
        let length = ns.length
        if let regex = try? NSRegularExpression(pattern: "^(.+?)\\s+that\\s+(.+)$", options: [.caseInsensitive]),
           let r = regex.firstMatch(in: s, range: NSRange(location: 0, length: length)),
           r.numberOfRanges == 3 {
            let l1 = ns.substring(with: r.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines) + " that"
            let l2 = ns.substring(with: r.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            return (l1, l2)
        }
        let mid = length / 2
        let leftRange = NSRange(location: 0, length: max(0, mid))
        let leftMatch = ns.range(of: " ", options: .backwards, range: leftRange)
        let leftIdx = leftMatch.location != NSNotFound ? leftMatch.location : -1
        let rightSearchLen = max(0, length - mid)
        let rightMatch = ns.range(of: " ", options: [], range: NSRange(location: mid, length: rightSearchLen))
        let rightIdx = rightMatch.location != NSNotFound ? rightMatch.location : -1
        let breakAt: Int
        if leftIdx < 0 {
            breakAt = rightIdx
        } else if rightIdx < 0 {
            breakAt = leftIdx
        } else {
            breakAt = (mid - leftIdx <= rightIdx - mid) ? leftIdx : rightIdx
        }
        if breakAt <= 0 || breakAt >= length - 1 {
            return (s, "")
        }
        let line1 = ns.substring(with: NSRange(location: 0, length: breakAt)).trimmingCharacters(in: .whitespacesAndNewlines)
        let line2 = ns.substring(with: NSRange(location: breakAt + 1, length: length - breakAt - 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        return (line1, line2)
    }

    /// Matches `studio12SplitMiddleDot` in `web/index.html`.
    private static func studio12SplitMiddleDotParts(_ raw: String, count: Int) -> [String] {
        let sep = " · "
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return Array(repeating: "", count: count) }
        var parts = s.components(separatedBy: sep).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        while parts.count < count { parts.append("") }
        if parts.count > count {
            let tail = parts[(count - 1)...].joined(separator: sep)
            parts = Array(parts.prefix(count - 1)) + [tail]
        }
        return parts
    }

    private static func trimmedFirestoreString(_ doc: [String: Any], key: String) -> String {
        (doc[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Firestore `webCopyOverrides` map values coerced to strings (preserves unrelated keys when merging).
    private static func coercedStringMap(_ value: Any?) -> [String: String] {
        guard let dict = value as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in dict {
            if let s = v as? String {
                out[k] = s
            } else if v is NSNull {
                continue
            } else if let n = v as? NSNumber {
                out[k] = n.stringValue
            }
        }
        return out
    }

    /// Legacy `svc:<id>:name|description` from older previews; website labels use `wc.svc.<id>.*` overrides only.
    private func persistQuickEditServiceField(fieldKey: String, trimmed: String) async throws {
        guard let tid = tenantId else { return }
        let parts = fieldKey.split(separator: ":").map(String.init)
        guard parts.count == 3, parts[0] == "svc" else { return }
        let serviceId = parts[1]
        let field = parts[2]
        guard !serviceId.isEmpty, ["name", "description"].contains(field) else { return }
        if field == "name", trimmed.isEmpty {
            await MainActor.run { errorMessage = "Service name can’t be empty." }
            return
        }
        let wcKey = "wc.svc.\(serviceId).\(field)"
        try await persistWebCopyOverride(tenantId: tid, key: wcKey, value: trimmed)
        await MainActor.run { errorMessage = nil }
    }

    private func studio12ProcessStepsFirestorePayload() -> [[String: String]] {
        studio12ProcessSteps
            .sorted { $0.id < $1.id }
            .map { ["title": $0.title, "body": $0.body] }
    }

    /// Boat / Fishing charter site (`charter-v1`).
    var usesCharterWebTheme: Bool {
        subscriptionPlan.isCharterPlan
            || industry == BookingTemplate.charters.rawValue
            || webThemeId == WebTheme.charterV1.rawValue
    }

    /// Updates one Studio 12 / charter “How it works” step from preview `data-edit-key` (`s12Process:<index>:title|body`).
    private func persistQuickEditStudio12ProcessField(fieldKey: String, trimmed: String) async throws {
        guard let tid = tenantId else { return }
        let fam = WebTheme(rawValue: webThemeId)?.family ?? .classic
        guard fam == .studio12 || usesCharterWebTheme else { return }
        let parts = fieldKey.split(separator: ":").map(String.init)
        guard parts.count == 3, parts[0] == "s12Process", let index = Int(parts[1]) else { return }
        let field = parts[2]
        guard field == "title" || field == "body" else { return }

        var steps = await MainActor.run { studio12ProcessSteps }
        guard steps.indices.contains(index) else {
            await MainActor.run { errorMessage = "That step was not found. Refresh and try again." }
            return
        }
        if field == "title", trimmed.isEmpty {
            await MainActor.run { errorMessage = "Step title can't be empty." }
            return
        }
        if field == "title" {
            steps[index].title = trimmed
        } else {
            steps[index].body = trimmed
        }
        await MainActor.run { studio12ProcessSteps = steps }
        try await firebaseService.updateTenant(
            tenantId: tid,
            updates: ["studio12ProcessSteps": await MainActor.run { studio12ProcessStepsFirestorePayload() }]
        )
        await MainActor.run { errorMessage = nil }
    }

    private func charterFaqsFirestorePayload() -> [[String: String]] {
        charterFaqs
            .sorted { $0.id < $1.id }
            .map { ["question": $0.question, "answer": $0.answer] }
    }

    /// Updates one FAQ from preview `data-edit-key` (`charterFaq:<index>:question|answer`).
    private func persistQuickEditCharterFaqField(fieldKey: String, trimmed: String) async throws {
        guard let tid = tenantId else { return }
        guard usesCharterWebTheme else { return }
        let parts = fieldKey.split(separator: ":").map(String.init)
        guard parts.count == 3, parts[0] == "charterFaq", let index = Int(parts[1]) else { return }
        let field = parts[2]
        guard field == "question" || field == "answer" else { return }

        var faqs = await MainActor.run { charterFaqs }
        guard faqs.indices.contains(index) else {
            await MainActor.run { errorMessage = "That FAQ was not found. Refresh and try again." }
            return
        }
        if field == "question", trimmed.isEmpty {
            await MainActor.run { errorMessage = "Question can't be empty." }
            return
        }
        if field == "question" {
            faqs[index].question = trimmed
        } else {
            faqs[index].answer = trimmed
        }
        await MainActor.run { charterFaqs = faqs }
        try await firebaseService.updateTenant(
            tenantId: tid,
            updates: ["charterFaqs": await MainActor.run { charterFaqsFirestorePayload() }]
        )
        await MainActor.run { errorMessage = nil }
    }

    /// Stored when the user clears optional site copy so legacy `""` can still mean “use default”.
    /// Zero-width space: invisible even if an older web build renders the raw field.
    private static let siteTextBlankSentinel = "\u{200B}"
    /// Previous readable sentinel — still treated as intentional blank.
    private static let siteTextBlankSentinelLegacy = "__blank__"

    private static func isSiteTextBlank(_ raw: String) -> Bool {
        raw == siteTextBlankSentinel || raw == siteTextBlankSentinelLegacy
    }

    private static func encodeOptionalSiteText(_ trimmed: String) -> String {
        trimmed.isEmpty ? siteTextBlankSentinel : trimmed
    }

    private static func decodeOptionalSiteText(_ raw: Any?, missingDefault: String = "") -> String {
        guard raw != nil else { return missingDefault }
        let s = (raw as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Don't trim the ZWSP sentinel away before the blank check — compare raw string too.
        if let rawString = raw as? String, isSiteTextBlank(rawString) { return "" }
        if isSiteTextBlank(s) { return "" }
        if s.isEmpty { return missingDefault }
        return s
    }

    /// Preserve companion optional fields when updating a sibling (do not turn legacy "" into blank sentinel).
    private static func passthroughOptionalSiteText(_ raw: Any?) -> String {
        (raw as? String) ?? ""
    }

    /// Preserve quick-edit blank sentinel on bulk Design saves when the in-memory field is empty.
    private static func bulkSaveOptionalSiteText(_ published: String, existingFirestore: Any?) -> String {
        let trimmed = published.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let existing = existingFirestore as? String, isSiteTextBlank(existing) {
            return siteTextBlankSentinel
        }
        return ""
    }

    /// Button / CTA labels that must never persist as blank (empty label collapses the editable hit target).
    private static let requiredWebCopyCtaDefaults: [String: String] = [
        "wc.luxe.heroCta": "Book Appointment",
        "wc.luxe.promoCta": "Book Now",
        "wc.luxe.navBook": "Booking",
        "wc.luxe.shopViewAll": "View full shop →",
        "wc.blade.navBook": "Book now",
        "wc.blade.bookPanelPrimary": "Book now",
        "wc.blade.heroBook": "Book appointment",
        "wc.stonecut.navBook": "Book",
        "wc.stonecut.heroBook": "Book a session",
        "wc.classic.heroBook": "Book now",
        "wc.classic.navBook": "Book",
        "wc.classic.heroGallery": "View work",
        "wc.classic.galleryLink": "View full gallery →",
        "wc.s12.navBook": "Book now",
        "wc.s12.heroReserve": "Reserve your visit",
        "wc.s12.exploreCta": "Explore services",
        "wc.s12.bookSectionCta": "Request appointment",
        "wc.s12.shopViewAll": "View full shop",
        "wc.s12.galleryViewLink": "View gallery",
        "wc.book.submit": "Request booking",
    ]

    /// Persists one `wc.*` quick-edit slot into `webCopyOverrides`.
    /// Empty value keeps `""` in the map so the slot stays intentionally blank (does not restore the template default),
    /// except required CTA labels which snap back to their template default.
    /// When `clearWhenEmpty` is true, an empty value removes the key so identity / template fallbacks show again.
    private func persistWebCopyOverride(
        tenantId: String,
        key: String,
        value: String,
        clearWhenEmpty: Bool = false
    ) async throws {
        guard key.hasPrefix("wc.") else { return }
        guard let doc = try await firebaseService.fetchTenant(tenantId: tenantId) else { return }
        var map = Self.coercedStringMap(doc["webCopyOverrides"])
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, let fallback = Self.requiredWebCopyCtaDefaults[key] {
            map[key] = fallback
        } else if trimmed.isEmpty, clearWhenEmpty {
            map.removeValue(forKey: key)
        } else {
            map[key] = value
        }
        try await firebaseService.updateTenant(tenantId: tenantId, updates: ["webCopyOverrides": map])
    }

    private static let quickEditStyleKeyPattern = "^[a-zA-Z0-9_.:-]+$"

    private static func isPersistableQuickEditStyleKey(_ key: String) -> Bool {
        if key.isEmpty || key.hasPrefix("color:") { return false }
        if key == "heroImage" || key == "studio12PhilosophyImage" || key == "studio12BookCtaImage" || key == "classicAboutImage" { return false }
        if key.hasPrefix("featuredWork:") || key.hasPrefix("galleryImage:") { return false }
        if key.hasPrefix("svc:"), key.hasSuffix(":edit") { return false }
        if key.hasPrefix("s12Process:"), key.hasSuffix(":edit") { return false }
        if key.hasPrefix("charterFaq:"), key.hasSuffix(":edit") { return false }
        if key == "charterQuote:edit" { return false }
        return key.range(of: quickEditStyleKeyPattern, options: .regularExpression) != nil
    }

    private func persistQuickEditStyleMap(field: String, key: String, value: String) async {
        guard Self.isPersistableQuickEditStyleKey(key) else { return }
        await MainActor.run {
            switch field {
            case "webButtonColors": webButtonColors[key] = value
            case "webSurfaceColors": webSurfaceColors[key] = value
            case "webTextColors": webTextColors[key] = value
            case "webTextFontSizes": webTextFontSizes[key] = value
            default: break
            }
        }
        await persistAllQuickEditStyleMaps()
    }

    /// Per-field text color for Quick Edit (`webTextColors` on the tenant). Does not change site-wide `textColor`.
    func persistQuickEditTextColor(fieldKey: String, hex: String) async {
        let normalized = WebColorPalettes.normalizeHex(hex)
        guard normalized.hasPrefix("#") else { return }
        await persistQuickEditStyleMap(field: "webTextColors", key: fieldKey, value: normalized)
    }

    /// Updates in-memory text color immediately (Edit-off must not rely on a debounced Task).
    @MainActor
    func setQuickEditTextColorLocally(fieldKey: String, hex: String) {
        let normalized = WebColorPalettes.normalizeHex(hex)
        guard normalized.hasPrefix("#"), Self.isPersistableQuickEditStyleKey(fieldKey) else { return }
        webTextColors[fieldKey] = normalized
    }

    /// Manage → Book: persist Request booking label (`webCopyOverrides.wc.book.submit`).
    func persistBookSubmitLabel() async {
        let trimmed = bookSubmitLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? Self.bookSubmitDefaultLabel : trimmed
        await MainActor.run { bookSubmitLabel = value }
        await saveQuickEdit(fieldKey: Self.bookSubmitCopyKey, value: value, invalidatePreview: true)
    }

    /// Manage → Book: persist Request booking fill (`webButtonColors.wc.book.submit`).
    func persistBookSubmitColor(_ hex: String) async {
        await persistQuickEditButtonColor(fieldKey: Self.bookSubmitCopyKey, hex: hex)
        await MainActor.run { invalidateWebPreview() }
    }

    /// Per-CTA button fill for Quick Edit (`webButtonColors` on the tenant). Does not change site-wide `primaryColor`.
    func persistQuickEditButtonColor(fieldKey: String, hex: String) async {
        let normalized = WebColorPalettes.normalizeHex(hex)
        guard normalized.hasPrefix("#") else { return }
        await persistQuickEditStyleMap(field: "webButtonColors", key: fieldKey, value: normalized)
    }

    /// Per-band surface fill for Quick Edit (`webSurfaceColors`). Does not change shared role tokens.
    func persistQuickEditSurfaceColor(fieldKey: String, hex: String) async {
        let normalized = WebColorPalettes.normalizeHex(hex)
        guard normalized.hasPrefix("#") else { return }
        await persistQuickEditStyleMap(field: "webSurfaceColors", key: fieldKey, value: normalized)
    }

    func surfaceGradient(forKey key: String) -> SurfaceGradient? {
        SurfaceGradient(dictionary: webSurfaceGradients[key])
    }

    /// Sets (or clears) a section's gradient. The plain color under it is the "from" color, so text colors
    /// and the color wells stay in step. Saved a moment later, like color changes.
    @MainActor
    func setSurfaceGradientLocally(key: String, _ gradient: SurfaceGradient?) {
        guard Self.isPersistableQuickEditStyleKey(key) else { return }
        if let gradient {
            webSurfaceGradients[key] = gradient.dictionary
            webSurfaceColors[key] = gradient.from
        } else {
            webSurfaceGradients.removeValue(forKey: key)
        }
    }

    func persistSurfaceGradients(key: String) async {
        guard let tid = tenantId, !blockIfDemoReadOnly() else { return }
        let (grads, colors) = await MainActor.run { (webSurfaceGradients, webSurfaceColors) }
        do {
            var updates: [String: Any] = ["webSurfaceGradients": grads]
            if let from = colors[key] { updates["webSurfaceColors"] = colors.merging([key: from]) { _, new in new } }
            try await firebaseService.replaceTenantFields(tenantId: tid, updates: updates)
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    /// Writes full in-memory style maps (Edit off / chrome teardown safety net).
    /// Loops until a write matches the latest in-memory generation so rapid paints cannot clobber each other.
    func persistAllQuickEditStyleMaps() async {
        guard let tid = tenantId else { return }
        await MainActor.run { styleMapPersistGeneration += 1 }
        while !Task.isCancelled {
            let genAtStart = await MainActor.run { styleMapPersistGeneration }
            let snapshot = await MainActor.run { () -> (buttons: [String: String], surfaces: [String: String], texts: [String: String], fonts: [String: String]) in
                (webButtonColors, webSurfaceColors, webTextColors, webTextFontSizes)
            }
            do {
                let updates: [String: Any] = [
                    "webButtonColors": snapshot.buttons,
                    "webSurfaceColors": snapshot.surfaces,
                    "webTextColors": snapshot.texts,
                    "webTextFontSizes": snapshot.fonts,
                ]
                try await firebaseService.updateTenant(tenantId: tid, updates: updates)
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
                return
            }
            let genAfter = await MainActor.run { styleMapPersistGeneration }
            if genAfter == genAtStart { return }
        }
    }

    /// Per-field font size in px (`webTextFontSizes` on the tenant).
    func persistQuickEditFontSize(fieldKey: String, px: Int) async {
        let size = min(96, max(10, px))
        await persistQuickEditStyleMap(field: "webTextFontSizes", key: fieldKey, value: String(size))
    }

    private func persistOptionalSiteTextField(
        tenantId: String,
        field: String,
        trimmed: String,
        assign: @MainActor @escaping (String) -> Void,
        invalidatePreview: Bool
    ) async throws {
        let stored = Self.encodeOptionalSiteText(trimmed)
        try await firebaseService.updateTenant(tenantId: tenantId, updates: [field: stored])
        await MainActor.run {
            assign(trimmed)
            if invalidatePreview { invalidateWebPreview() }
        }
    }

    /// Inline quick edit from the in-app WKWebView preview (`data-edit-key` in `web/index.html`).
    /// Placement style keys (`displayName.classic.hero`, …) share one website name override (`wc.site.displayName`).
    private static func canonicalQuickEditTextKey(_ fieldKey: String) -> String {
        if fieldKey == "displayName" || fieldKey.hasPrefix("displayName.") {
            return "displayName"
        }
        return fieldKey
    }

    /// Website copy for team member profile (`tm:<slug>:…` legacy keys or `wc.tm.<slug>.*`).
    /// Name / role / bio / bookLabel / workTitle → `webCopyOverrides` only (never identity user fields).
    private func persistQuickEditTeamMemberField(fieldKey: String, trimmed: String) async throws {
        let parts = fieldKey.split(separator: ":").map(String.init)
        guard parts.count == 3, parts[0] == "tm" else { return }
        let slug = parts[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let field = parts[2]
        guard !slug.isEmpty,
              ["name", "role", "bio", "bookLabel", "workTitle"].contains(field) else { return }
        guard let tid = tenantId else { return }
        let wcKey = "wc.tm.\(slug).\(field)"
        let clearIdentityFallback = field == "name" || field == "role" || field == "bio"
        try await persistWebCopyOverride(
            tenantId: tid,
            key: wcKey,
            value: trimmed,
            clearWhenEmpty: clearIdentityFallback
        )
        await MainActor.run { errorMessage = nil }
    }

    /// Set `invalidatePreview` to `false` when applying several edits before a single `invalidateWebPreview()` (see `saveQuickEditBatch`).
    func saveQuickEdit(fieldKey: String, value: String, invalidatePreview: Bool = true) async {
        guard let tid = tenantId else { return }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let fam = WebTheme(rawValue: webThemeId)?.family ?? .classic
        let textKey = Self.canonicalQuickEditTextKey(fieldKey)
        await MainActor.run { errorMessage = nil }
        do {
            switch textKey {
            case "displayName":
                // Website public name only — never overwrite identity displayName / businessName.
                try await persistWebCopyOverride(
                    tenantId: tid,
                    key: "wc.site.displayName",
                    value: trimmed,
                    clearWhenEmpty: true
                )
                await MainActor.run {
                    if invalidatePreview { invalidateWebPreview() }
                }
            case "luxeHeroTagline":
                guard fam == .luxe else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "luxeHeroTagline", trimmed: trimmed,
                    assign: { self.luxeHeroTagline = $0 }, invalidatePreview: invalidatePreview
                )
            case "bladeHeroTagline":
                guard fam == .blade else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "bladeHeroTagline", trimmed: trimmed,
                    assign: { self.bladeHeroTagline = $0 }, invalidatePreview: invalidatePreview
                )
            case "bladeHeroDescription":
                guard fam == .blade else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "bladeHeroDescription", trimmed: trimmed,
                    assign: { self.bladeHeroDescription = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicAboutEyebrow":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicAboutEyebrow", trimmed: trimmed,
                    assign: { self.classicAboutEyebrow = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicAboutHeading":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicAboutHeading", trimmed: trimmed,
                    assign: { self.classicAboutHeading = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicStatYearsValue":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicStatYearsValue", trimmed: trimmed,
                    assign: { self.classicStatYearsValue = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicStatYearsLabel":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicStatYearsLabel", trimmed: trimmed,
                    assign: { self.classicStatYearsLabel = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicStatClientsValue":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicStatClientsValue", trimmed: trimmed,
                    assign: { self.classicStatClientsValue = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicStatClientsLabel":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicStatClientsLabel", trimmed: trimmed,
                    assign: { self.classicStatClientsLabel = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicStatRatedValue":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicStatRatedValue", trimmed: trimmed,
                    assign: { self.classicStatRatedValue = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicStatRatedLabel":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicStatRatedLabel", trimmed: trimmed,
                    assign: { self.classicStatRatedLabel = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicFeaturedWorkEyebrow":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicFeaturedWorkEyebrow", trimmed: trimmed,
                    assign: { self.classicFeaturedWorkEyebrow = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicFeaturedWorkHeading":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicFeaturedWorkHeading", trimmed: trimmed,
                    assign: { self.classicFeaturedWorkHeading = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicFeaturedWorkSub":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicFeaturedWorkSub", trimmed: trimmed,
                    assign: { self.classicFeaturedWorkSub = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicFeaturedWorkEmpty":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicFeaturedWorkEmpty", trimmed: trimmed,
                    assign: { self.classicFeaturedWorkEmpty = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicServicesEyebrow":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicServicesEyebrow", trimmed: trimmed,
                    assign: { self.classicServicesEyebrow = $0 }, invalidatePreview: invalidatePreview
                )
            case "classicServicesHeading":
                guard fam == .classic else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "classicServicesHeading", trimmed: trimmed,
                    assign: { self.classicServicesHeading = $0 }, invalidatePreview: invalidatePreview
                )
            case "luxePromoHeadline":
                guard fam == .luxe else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "luxePromoHeadline", trimmed: trimmed,
                    assign: { self.luxePromoHeadline = $0 }, invalidatePreview: invalidatePreview
                )
            case "luxeFeaturedWorkEyebrow":
                guard fam == .luxe else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "luxeFeaturedWorkEyebrow", trimmed: trimmed,
                    assign: { self.luxeFeaturedWorkEyebrow = $0 }, invalidatePreview: invalidatePreview
                )
            case "luxeFeaturedWorkHeading":
                guard fam == .luxe else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "luxeFeaturedWorkHeading", trimmed: trimmed,
                    assign: { self.luxeFeaturedWorkHeading = $0 }, invalidatePreview: invalidatePreview
                )
            case "luxeHomeServicesEyebrow":
                guard fam == .luxe else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "luxeHomeServicesEyebrow", trimmed: trimmed,
                    assign: { self.luxeHomeServicesEyebrow = $0 }, invalidatePreview: invalidatePreview
                )
            case "luxeHomeServicesHeading":
                guard fam == .luxe else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "luxeHomeServicesHeading", trimmed: trimmed,
                    assign: { self.luxeHomeServicesHeading = $0 }, invalidatePreview: invalidatePreview
                )
            case "heroTagline":
                guard fam == .studio12 || usesCharterWebTheme else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "heroTagline", trimmed: trimmed,
                    assign: { self.heroTagline = $0 }, invalidatePreview: invalidatePreview
                )
            case "heroSubtitle":
                guard usesCharterWebTheme else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "heroSubtitle", trimmed: trimmed,
                    assign: { self.heroSubtitle = $0 }, invalidatePreview: invalidatePreview
                )
            case "serviceArea":
                await MainActor.run {
                    serviceArea = trimmed
                    let parsed = USStateServiceAreaFormatting.parseStoredServiceArea(trimmed)
                    serviceCity = parsed.city
                    serviceStateAbbr = parsed.stateAbbr
                }
                try await firebaseService.updateTenant(tenantId: tid, updates: ["serviceArea": trimmed])
                await MainActor.run {
                    if invalidatePreview { invalidateWebPreview() }
                }
            case "aboutText":
                try await firebaseService.updateTenant(tenantId: tid, updates: ["aboutText": trimmed])
                await MainActor.run {
                    aboutText = trimmed
                    if invalidatePreview { invalidateWebPreview() }
                }
            case "studio12HeroEyebrow":
                guard fam == .studio12 || usesCharterWebTheme else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "studio12HeroEyebrow", trimmed: trimmed,
                    assign: { self.studio12HeroEyebrow = $0 }, invalidatePreview: invalidatePreview
                )
            case "studio12HeroLine1":
                guard fam == .studio12 || usesCharterWebTheme else { return }
                guard let doc = try await firebaseService.fetchTenant(tenantId: tid) else { return }
                let mergedHero = Self.trimmedFirestoreString(doc, key: "studio12HeroHeadline")
                let line2Stored: String
                if !mergedHero.isEmpty {
                    line2Stored = Self.encodeOptionalSiteText(Self.splitStudio12HeroHeadline(mergedHero).line2)
                } else {
                    line2Stored = Self.passthroughOptionalSiteText(doc["studio12HeroLine2"])
                }
                try await firebaseService.updateTenant(tenantId: tid, updates: [
                    "studio12HeroLine1": Self.encodeOptionalSiteText(trimmed),
                    "studio12HeroLine2": line2Stored,
                    "studio12HeroHeadline": "",
                ])
                await MainActor.run { if invalidatePreview { invalidateWebPreview() } }
            case "studio12HeroLine2":
                guard fam == .studio12 || usesCharterWebTheme else { return }
                guard let doc = try await firebaseService.fetchTenant(tenantId: tid) else { return }
                let mergedHero = Self.trimmedFirestoreString(doc, key: "studio12HeroHeadline")
                let line1Stored: String
                if !mergedHero.isEmpty {
                    line1Stored = Self.encodeOptionalSiteText(Self.splitStudio12HeroHeadline(mergedHero).line1)
                } else {
                    line1Stored = Self.passthroughOptionalSiteText(doc["studio12HeroLine1"])
                }
                try await firebaseService.updateTenant(tenantId: tid, updates: [
                    "studio12HeroLine1": line1Stored,
                    "studio12HeroLine2": Self.encodeOptionalSiteText(trimmed),
                    "studio12HeroHeadline": "",
                ])
                await MainActor.run { if invalidatePreview { invalidateWebPreview() } }
            case "studio12BookCtaLine1":
                guard fam == .studio12 || usesCharterWebTheme else { return }
                guard let doc = try await firebaseService.fetchTenant(tenantId: tid) else { return }
                let mergedBook = Self.trimmedFirestoreString(doc, key: "studio12BookCtaHeadline")
                let italicStored: String
                if !mergedBook.isEmpty {
                    let parts = Self.studio12SplitMiddleDotParts(mergedBook, count: 2)
                    italicStored = Self.encodeOptionalSiteText(parts.count > 1 ? parts[1] : "")
                } else {
                    italicStored = Self.passthroughOptionalSiteText(doc["studio12BookCtaItalic"])
                }
                try await firebaseService.updateTenant(tenantId: tid, updates: [
                    "studio12BookCtaLine1": Self.encodeOptionalSiteText(trimmed),
                    "studio12BookCtaItalic": italicStored,
                    "studio12BookCtaHeadline": "",
                ])
                await MainActor.run { if invalidatePreview { invalidateWebPreview() } }
            case "studio12BookCtaItalic":
                guard fam == .studio12 || usesCharterWebTheme else { return }
                guard let doc = try await firebaseService.fetchTenant(tenantId: tid) else { return }
                let mergedBook = Self.trimmedFirestoreString(doc, key: "studio12BookCtaHeadline")
                let bookLine1Stored: String
                if !mergedBook.isEmpty {
                    let parts = Self.studio12SplitMiddleDotParts(mergedBook, count: 2)
                    bookLine1Stored = Self.encodeOptionalSiteText(parts.first ?? "")
                } else {
                    bookLine1Stored = Self.passthroughOptionalSiteText(doc["studio12BookCtaLine1"])
                }
                try await firebaseService.updateTenant(tenantId: tid, updates: [
                    "studio12BookCtaLine1": bookLine1Stored,
                    "studio12BookCtaItalic": Self.encodeOptionalSiteText(trimmed),
                    "studio12BookCtaHeadline": "",
                ])
                await MainActor.run { if invalidatePreview { invalidateWebPreview() } }
            case "studio12BookCtaBody":
                guard fam == .studio12 || usesCharterWebTheme else { return }
                try await persistOptionalSiteTextField(
                    tenantId: tid, field: "studio12BookCtaBody", trimmed: trimmed,
                    assign: { self.studio12BookCtaBody = $0 }, invalidatePreview: invalidatePreview
                )
            case "studio12PhilosophyHeadLine1":
                guard fam == .studio12 || usesCharterWebTheme else { return }
                try await firebaseService.updateTenant(tenantId: tid, updates: [
                    "studio12PhilosophyHeadLine1": Self.encodeOptionalSiteText(trimmed),
                    "studio12PhilosophyHeadline": "",
                ])
                await MainActor.run {
                    studio12PhilosophyHeadline = ""
                    if invalidatePreview { invalidateWebPreview() }
                }
            case "studio12PhilosophyHeadLine2":
                guard fam == .studio12 || usesCharterWebTheme else { return }
                try await firebaseService.updateTenant(tenantId: tid, updates: [
                    "studio12PhilosophyHeadLine2": Self.encodeOptionalSiteText(trimmed),
                    "studio12PhilosophyHeadline": "",
                ])
                await MainActor.run {
                    studio12PhilosophyHeadline = ""
                    if invalidatePreview { invalidateWebPreview() }
                }
            case "studio12PhilosophyHeadItalic":
                guard fam == .studio12 || usesCharterWebTheme else { return }
                try await firebaseService.updateTenant(tenantId: tid, updates: [
                    "studio12PhilosophyHeadItalic": Self.encodeOptionalSiteText(trimmed),
                    "studio12PhilosophyHeadline": "",
                ])
                await MainActor.run {
                    studio12PhilosophyHeadline = ""
                    if invalidatePreview { invalidateWebPreview() }
                }
            default:
                if textKey.hasPrefix("svc:") {
                    try await persistQuickEditServiceField(fieldKey: textKey, trimmed: trimmed)
                    await MainActor.run { if invalidatePreview { invalidateWebPreview() } }
                } else if textKey.hasPrefix("s12Process:") {
                    try await persistQuickEditStudio12ProcessField(fieldKey: textKey, trimmed: trimmed)
                    await MainActor.run { if invalidatePreview { invalidateWebPreview() } }
                } else if textKey.hasPrefix("charterFaq:") {
                    try await persistQuickEditCharterFaqField(fieldKey: textKey, trimmed: trimmed)
                    await MainActor.run { if invalidatePreview { invalidateWebPreview() } }
                } else if textKey.hasPrefix("tm:") {
                    try await persistQuickEditTeamMemberField(fieldKey: textKey, trimmed: trimmed)
                    await MainActor.run { if invalidatePreview { invalidateWebPreview() } }
                } else if textKey.hasPrefix("wc.") {
                    let rest = String(textKey.dropFirst(3))
                    guard !rest.isEmpty,
                          rest.range(of: "^[a-zA-Z0-9_.-]+$", options: .regularExpression) != nil else { break }
                    let clearWhenEmpty = textKey == "wc.site.displayName"
                        || (textKey.hasPrefix("wc.tm.") && (
                            textKey.hasSuffix(".name")
                                || textKey.hasSuffix(".role")
                                || textKey.hasSuffix(".bio")
                        ))
                    try await persistWebCopyOverride(
                        tenantId: tid,
                        key: textKey,
                        value: trimmed,
                        clearWhenEmpty: clearWhenEmpty
                    )
                    if textKey == "wc.charter.meetingPoint" {
                        await MainActor.run { charterMeetingPoint = trimmed.isEmpty ? "Garrison Bight Marina" : trimmed }
                    }
                    if textKey == Self.bookSubmitCopyKey {
                        await MainActor.run {
                            bookSubmitLabel = trimmed.isEmpty ? Self.bookSubmitDefaultLabel : trimmed
                        }
                    }
                    if textKey == Self.charterQuoteCopyKey {
                        await MainActor.run { charterHomeQuote = trimmed }
                    }
                    if textKey == Self.charterQuoteByCopyKey {
                        await MainActor.run { charterHomeQuoteBy = trimmed }
                    }
                    await MainActor.run { if invalidatePreview { invalidateWebPreview() } }
                }
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    /// Applies many WKWebView preview edits. Pass `reloadPreview: false` during Quick edit (reload is deferred until the session ends).
    func saveQuickEditBatch(_ pairs: [(fieldKey: String, value: String)], reloadPreview: Bool = true) async {
        guard !pairs.isEmpty else { return }
        for pair in pairs {
            await saveQuickEdit(fieldKey: pair.fieldKey, value: pair.value, invalidatePreview: false)
        }
        await MainActor.run {
            if reloadPreview {
                pendingWebPreviewReload = false
                invalidateWebPreview()
            } else {
                deferWebPreviewReload()
            }
        }
    }

    func applyFeaturedWorkPreset(_ preset: FeaturedWorkColorPreset) {
        featuredWorkBackgroundColorHex = preset.backgroundHex
        featuredWorkTextColorHex = preset.textHex
        if usesPortfolioStyleWebChrome {
            galleryPageBackgroundColorHex = preset.backgroundHex
            galleryPageTextColorHex = preset.textHex
        }
    }

    /// Maps legacy custom colors to the nearest curated preset (background drives the match; text follows).
    func snapFeaturedWorkColorsToNearestPreset() {
        guard let preset = FeaturedWorkColorPresets.nearest(toBackgroundHex: featuredWorkBackgroundColorHex) else { return }
        applyFeaturedWorkPreset(preset)
    }

    /// Layout slot count for the home featured strip (web uses first this many URLs from `featuredWorkImages`).
    var featuredWorkImageSlotCount: Int {
        if usesPortfolioStyleWebChrome { return 3 }
        /// Luxe home featured card row is always up to 4 cells (`web/index.html` `luxeHomePage`); must match Quick edit `featuredWork:0…3`.
        if (WebTheme(rawValue: webThemeId)?.family ?? .classic) == .luxe { return 4 }
        let normalized = galleryGridLayout
            .lowercased()
            .replacingOccurrences(of: "×", with: "x")
        let parts = normalized.split(separator: "x").map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard parts.count == 2,
              let cols = Int(parts[0]),
              let rows = Int(parts[1]),
              cols > 0, rows > 0 else {
            return 3
        }
        return cols * rows
    }

    /// Maps stored layouts onto horizontal strips `2x1` / `3x1` (columns × one row). Legacy `4x1` maps to `3x1`.
    func normalizeFeaturedGridLayoutPresets() {
        if usesPortfolioStyleWebChrome {
            galleryGridLayout = "3x1"
            return
        }
        let presets: Set<String> = ["2x1", "3x1"]
        let key = galleryGridLayout.lowercased().replacingOccurrences(of: "×", with: "x")
        if key == "4x1" {
            galleryGridLayout = "3x1"
            return
        }
        if presets.contains(key) { return }
        let slots = featuredWorkImageSlotCount
        if slots <= 2 {
            galleryGridLayout = "2x1"
        } else {
            galleryGridLayout = "3x1"
        }
    }

    /// Public URL for Safari / share: custom domain when active, else Bookking subdomain.
    var safariSiteUrl: String {
        let custom = (customDomain ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty, customDomainStatus.lowercased() == "active" {
            return publicSiteUrl.isEmpty ? "https://\(custom)" : publicSiteUrl
        }
        return bookingUrl
    }

    private func applyPublicDomain(fromTenant tenant: [String: Any]?, slug: String) {
        let status = (tenant?["customDomainStatus"] as? String ?? "none")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        customDomainStatus = status.isEmpty ? "none" : status
        let domain = (tenant?["customDomain"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if !domain.isEmpty, status != "none" {
            customDomain = domain
            publicSiteUrl = "https://\(domain)"
        } else if let active = PublicBookingSite.activeCustomDomain(fromTenant: tenant) {
            customDomain = active
            publicSiteUrl = PublicBookingSite.urlString(forSlug: slug, customDomain: active)
        } else {
            customDomain = nil
            publicSiteUrl = slug.isEmpty
                ? ""
                : PublicBookingSite.urlString(forSlug: slug, customDomain: nil)
        }
    }

    func loadData(isDemoMode: Bool = false, sessionStore: TenantSessionStore? = nil) async {
        await MainActor.run { isLoading = true; errorMessage = nil }
        if isDemoMode {
            if let sessionStore, sessionStore.isDemoSession {
                let tenant = sessionStore.tenant ?? [:]
                let slug = sessionStore.profile?.tenantSlug ?? sessionStore.demoPersona?.slug ?? ""
                await MainActor.run {
                    tenantId = sessionStore.tenantId
                    tenantSlug = slug.isEmpty ? nil : slug
                    bookingUrl = slug.isEmpty
                        ? ""
                        : PublicBookingSite.urlString(forSlug: slug, customDomain: nil)
                    applyPublicDomain(fromTenant: tenant, slug: slug)
                    industry = tenant["industry"] as? String
                    subscriptionPlan = SubscriptionPlan.normalized(
                        fromFirestore: tenant["subscriptionPlan"] as? String
                    )
                    webThemeId = WebTheme.resolvedThemeId(
                        stored: tenant["webThemeId"] as? String,
                        industry: tenant["industry"] as? String,
                        subscriptionPlan: subscriptionPlan
                    )
                    serviceArea = tenant["serviceArea"] as? String ?? ""
                    serviceCity = tenant["serviceCity"] as? String ?? ""
                    serviceStateAbbr = tenant["serviceStateAbbr"] as? String ?? ""
                    formFields = FormField.defaultFields
                    services = []
                    charterBoats = CharterBoat.parseList(tenant["charterBoats"])
                    galleryImages = TenantService.parseImageURLList(tenant["galleryImages"])
                    featuredWorkImages = TenantService.parseImageURLList(tenant["featuredWorkImages"])
                    showGalleryPage = tenant["showGalleryPage"] as? Bool ?? true
                    galleryLayoutStyle = GalleryLayoutStyle.fromStored(tenant["galleryLayoutStyle"] as? String)
                    let parsedAddress = Self.parsedStreetAndSuite(from: tenant)
                    contactAddress = parsedAddress.street
                    contactAddressSuite = parsedAddress.suite
                    contactPhone = Self.contactPhoneForEditing(
                        tenant["contactPhone"] as? String ?? "",
                        charterPlan: subscriptionPlan.isCharterPlan
                    )
                    contactEmail = tenant["contactEmail"] as? String ?? ""
                    instagramHandle = tenant["instagramHandle"] as? String ?? ""
                    isDemoReadOnly = true
                    isLoading = false
                }
                return
            }
            await MainActor.run {
                tenantId = nil
                tenantSlug = nil
                bookingUrl = ""
                publicSiteUrl = ""
                customDomain = nil
                customDomainStatus = "none"
                formFields = FormField.defaultFields
                services = []
                charterBoats = []
                industry = nil
                subscriptionPlan = .solo
                webThemeId = ""
                serviceArea = ""
                serviceCity = ""
                serviceStateAbbr = ""
                isDemoReadOnly = false
                isLoading = false
            }
            return
        }
        do {
            guard let uid = Auth.auth().currentUser?.uid else {
                await MainActor.run { isLoading = false }
                return
            }
            let profile = try await firebaseService.fetchProviderProfile(uid: uid)
            guard let tid = profile?.tenantId, let slug = profile?.tenantSlug ?? profile?.tenantId else {
                await MainActor.run {
                    tenantId = nil
                    tenantSlug = nil
                    bookingUrl = ""
                    publicSiteUrl = ""
                    customDomain = nil
                    customDomainStatus = "none"
                    formFields = FormField.defaultFields
                    services = []
                    charterBoats = []
                    industry = nil
                    subscriptionPlan = .solo
                    webThemeId = ""
                    serviceArea = ""
                    serviceCity = ""
                    serviceStateAbbr = ""
                    isLoading = false
                }
                return
            }
            let tenant = try await firebaseService.fetchTenant(tenantId: tid)
            let heroOnTenant = (tenant?["heroImageUrl"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !heroOnTenant.isEmpty {
                try? await firebaseService.syncMyPublicSite()
            }
            let svc = try await firebaseService.fetchTenantServices(tenantId: tid)
            var persistSplit: (featured: [String], gallery: [String])?
            await MainActor.run {
                isDemoReadOnly = false
                tenantId = tid
                tenantSlug = slug
                bookingUrl = PublicBookingSite.urlString(forSlug: slug, customDomain: nil)
                applyPublicDomain(fromTenant: tenant, slug: slug)
                appBusinessName = (tenant?["businessName"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if appBusinessName.isEmpty {
                    appBusinessName = (profile?.business ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                displayName = (tenant?["displayName"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                logoUrl = tenant?["logoUrl"] as? String ?? ""
                let brand = (tenant?["webHeaderBrand"] as? String ?? "").lowercased()
                webHeaderBrand = (brand == "logo" || brand == "both") ? brand : "name"
                webHeaderCart = tenant?["webHeaderCart"] as? Bool ?? true
                webLogoHeight = Self.intFromFirestore(tenant?["webLogoHeight"]) ?? 0
                webTabIcon = (tenant?["webTabIcon"] as? String ?? "") == "letter" ? "letter" : "logo"
                webSectionLayouts = Self.coercedStringMap(tenant?["webSectionLayouts"])
                webSectionPhotos = (tenant?["webSectionPhotos"] as? [String: Any] ?? [:]).compactMapValues { $0 as? [String: Any] }
                webButtonStyles = Self.coercedStringMap(tenant?["webButtonStyles"])
                webPage = tenant?["webPage"] as? [String: Any] ?? [:]
                webBlocks = tenant?["webBlocks"] as? [String: Any] ?? [:]
                heroImageUrl = tenant?["heroImageUrl"] as? String ?? ""
                seoTitle = tenant?["seoTitle"] as? String ?? ""
                seoDescription = tenant?["seoDescription"] as? String ?? ""
                if let w = Self.intFromFirestore(tenant?["heroImagePixelWidth"]),
                   let h = Self.intFromFirestore(tenant?["heroImagePixelHeight"]),
                   w > 0, h > 0 {
                    heroImagePixelWidth = w
                    heroImagePixelHeight = h
                } else {
                    heroImagePixelWidth = 16
                    heroImagePixelHeight = 9
                }
                galleryGridLayout = tenant?["galleryGridLayout"] as? String ?? "3x1"
                galleryLayoutStyle = GalleryLayoutStyle.fromStored(tenant?["galleryLayoutStyle"] as? String)
                let rawGallery = TenantService.parseImageURLList(tenant?["galleryImages"])
                if tenant?["featuredWorkImages"] == nil {
                    /// Legacy: one list served home (prefix) + full gallery page; split into two fields.
                    let maxSlots = featuredWorkImageSlotCount
                    featuredWorkImages = Array(rawGallery.prefix(maxSlots))
                    galleryImages = Array(rawGallery.dropFirst(maxSlots))
                    if !rawGallery.isEmpty {
                        persistSplit = (featured: featuredWorkImages, gallery: galleryImages)
                    }
                } else {
                    featuredWorkImages = TenantService.parseImageURLList(tenant?["featuredWorkImages"])
                    galleryImages = rawGallery
                }
                backgroundColorHex = tenant?["backgroundColor"] as? String ?? "#FFFFFF"
                cardSurfaceColorHex = tenant?["cardSurfaceColor"] as? String ?? "#F5F5F5"
                textColorHex = tenant?["textColor"] as? String ?? "#333333"
                primaryColorHex = tenant?["primaryColor"] as? String ?? "#000000"
                primaryColorHoverHex = tenant?["primaryColorHover"] as? String ?? "#333333"
                let storedAccentText = (tenant?["accentTextColor"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                accentTextColorHex = storedAccentText.isEmpty ? primaryColorHex : storedAccentText
                webButtonColors = Self.coercedStringMap(tenant?["webButtonColors"])
                webSurfaceColors = Self.coercedStringMap(tenant?["webSurfaceColors"])
                webTextColors = Self.coercedStringMap(tenant?["webTextColors"])
                webTextFontSizes = Self.coercedStringMap(tenant?["webTextFontSizes"])
                let storedSidebarBg = (tenant?["sidebarBackgroundColor"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                sidebarBackgroundColorHex = storedSidebarBg.isEmpty ? primaryColorHex : storedSidebarBg
                sidebarTextColorHex = (tenant?["sidebarTextColor"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                sidebarCloseIconColorHex = (tenant?["sidebarCloseIconColor"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                syncPreviewHeroSlotColorFromTokens()
                successColorHex = tenant?["successColor"] as? String ?? "#22C55E"
                cardBorderRadius = (tenant?["cardBorderRadius"] as? Double) ?? 12
                tagline = tenant?["tagline"] as? String ?? ""
                luxeHeroTagline = Self.decodeOptionalSiteText(tenant?["luxeHeroTagline"])
                luxePromoHeadline = Self.decodeOptionalSiteText(tenant?["luxePromoHeadline"])
                luxeFeaturedWorkEyebrow = Self.decodeOptionalSiteText(tenant?["luxeFeaturedWorkEyebrow"])
                luxeFeaturedWorkHeading = Self.decodeOptionalSiteText(tenant?["luxeFeaturedWorkHeading"])
                luxeShowFeaturedWorkStrip = tenant?["luxeShowFeaturedWorkStrip"] as? Bool ?? true
                luxeHomeServicesEyebrow = Self.decodeOptionalSiteText(tenant?["luxeHomeServicesEyebrow"])
                luxeHomeServicesHeading = Self.decodeOptionalSiteText(tenant?["luxeHomeServicesHeading"])
                luxeShowHomeServicesSection = tenant?["luxeShowHomeServicesSection"] as? Bool ?? false
                luxeHomeServicesExpandableCard = tenant?["luxeHomeServicesExpandableCard"] as? Bool ?? false
                bladeHeroTagline = Self.decodeOptionalSiteText(tenant?["bladeHeroTagline"])
                bladeHeroDescription = Self.decodeOptionalSiteText(tenant?["bladeHeroDescription"])
                let ht = Self.decodeOptionalSiteText(tenant?["heroTagline"])
                let hs = Self.decodeOptionalSiteText(tenant?["heroSubtitle"])
                heroTagline = ht.isEmpty ? hs : ht
                heroSubtitle = hs
                studio12HeroEyebrow = Self.decodeOptionalSiteText(tenant?["studio12HeroEyebrow"])
                let heroHeadNew = (tenant?["studio12HeroHeadline"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !heroHeadNew.isEmpty {
                    studio12HeroHeadline = tenant?["studio12HeroHeadline"] as? String ?? ""
                } else {
                    let l1 = Self.decodeOptionalSiteText(tenant?["studio12HeroLine1"])
                    let l2 = Self.decodeOptionalSiteText(tenant?["studio12HeroLine2"])
                    studio12HeroHeadline = [l1, l2].filter { !$0.isEmpty }.joined(separator: " ")
                }
                studio12PhilosophyImageUrl = tenant?["studio12PhilosophyImageUrl"] as? String ?? ""
                if let w = Self.intFromFirestore(tenant?["studio12PhilosophyImagePixelWidth"]),
                   let h = Self.intFromFirestore(tenant?["studio12PhilosophyImagePixelHeight"]),
                   w > 0, h > 0 {
                    studio12PhilosophyImagePixelWidth = w
                    studio12PhilosophyImagePixelHeight = h
                } else {
                    studio12PhilosophyImagePixelWidth = 16
                    studio12PhilosophyImagePixelHeight = 9
                }
                let philHeadNew = (tenant?["studio12PhilosophyHeadline"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !philHeadNew.isEmpty {
                    studio12PhilosophyHeadline = tenant?["studio12PhilosophyHeadline"] as? String ?? ""
                } else {
                    studio12PhilosophyHeadline = Studio12IndustryCopy.joinPhilosophyHeadline(
                        line1: Self.decodeOptionalSiteText(tenant?["studio12PhilosophyHeadLine1"]),
                        line2: Self.decodeOptionalSiteText(tenant?["studio12PhilosophyHeadLine2"]),
                        italic: Self.decodeOptionalSiteText(tenant?["studio12PhilosophyHeadItalic"])
                    )
                }
                let bookHeadNew = (tenant?["studio12BookCtaHeadline"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !bookHeadNew.isEmpty {
                    studio12BookCtaHeadline = tenant?["studio12BookCtaHeadline"] as? String ?? ""
                } else {
                    studio12BookCtaHeadline = Studio12IndustryCopy.joinBookCtaHeadline(
                        line1: Self.decodeOptionalSiteText(tenant?["studio12BookCtaLine1"]),
                        italic: Self.decodeOptionalSiteText(tenant?["studio12BookCtaItalic"])
                    )
                }
                studio12BookCtaBody = Self.decodeOptionalSiteText(tenant?["studio12BookCtaBody"])
                studio12BookCtaImageUrl = tenant?["studio12BookCtaImageUrl"] as? String ?? ""
                if let w = Self.intFromFirestore(tenant?["studio12BookCtaImagePixelWidth"]),
                   let h = Self.intFromFirestore(tenant?["studio12BookCtaImagePixelHeight"]),
                   w > 0, h > 0 {
                    studio12BookCtaImagePixelWidth = w
                    studio12BookCtaImagePixelHeight = h
                } else {
                    studio12BookCtaImagePixelWidth = 16
                    studio12BookCtaImagePixelHeight = 9
                }
                studio12ShowServicesSection = tenant?["studio12ShowServicesSection"] as? Bool ?? true
                studio12ShowProcessSection = tenant?["studio12ShowProcessSection"] as? Bool ?? true
                classicShowServiceDuration = tenant?["classicShowServiceDuration"] as? Bool ?? true
                classicFeaturedWorkEyebrow = Self.decodeOptionalSiteText(tenant?["classicFeaturedWorkEyebrow"])
                classicFeaturedWorkHeading = Self.decodeOptionalSiteText(tenant?["classicFeaturedWorkHeading"])
                classicFeaturedWorkSub = Self.decodeOptionalSiteText(tenant?["classicFeaturedWorkSub"])
                classicFeaturedWorkEmpty = Self.decodeOptionalSiteText(tenant?["classicFeaturedWorkEmpty"])
                classicServicesEyebrow = Self.decodeOptionalSiteText(tenant?["classicServicesEyebrow"])
                classicServicesHeading = Self.decodeOptionalSiteText(tenant?["classicServicesHeading"])
                classicServicesExpandableCard = tenant?["classicServicesExpandableCard"] as? Bool ?? false
                classicShowAboutStats = tenant?["classicShowAboutStats"] as? Bool ?? true
                classicStatYearsValue = Self.decodeOptionalSiteText(tenant?["classicStatYearsValue"], missingDefault: "8+")
                classicStatYearsLabel = Self.decodeOptionalSiteText(tenant?["classicStatYearsLabel"], missingDefault: "Years exp.")
                classicStatClientsValue = Self.decodeOptionalSiteText(tenant?["classicStatClientsValue"], missingDefault: "500+")
                classicStatClientsLabel = Self.decodeOptionalSiteText(tenant?["classicStatClientsLabel"], missingDefault: "Clients")
                classicStatRatedValue = Self.decodeOptionalSiteText(tenant?["classicStatRatedValue"], missingDefault: "5★")
                classicStatRatedLabel = Self.decodeOptionalSiteText(tenant?["classicStatRatedLabel"], missingDefault: "Rated")
                classicAboutEyebrow = Self.decodeOptionalSiteText(tenant?["classicAboutEyebrow"])
                classicAboutHeading = Self.decodeOptionalSiteText(tenant?["classicAboutHeading"])
                classicAboutImageUrl = tenant?["classicAboutImageUrl"] as? String ?? ""
                if let w = Self.intFromFirestore(tenant?["classicAboutImagePixelWidth"]),
                   let h = Self.intFromFirestore(tenant?["classicAboutImagePixelHeight"]),
                   w > 0, h > 0 {
                    classicAboutImagePixelWidth = w
                    classicAboutImagePixelHeight = h
                } else {
                    classicAboutImagePixelWidth = 16
                    classicAboutImagePixelHeight = 9
                }
                showCharterContactCaptain = tenant?["showCharterContactCaptain"] as? Bool ?? false
                featuredWorkBackgroundColorHex = tenant?["featuredWorkBackgroundColor"] as? String ?? "#FAF8F5"
                featuredWorkTextColorHex = tenant?["featuredWorkTextColor"] as? String ?? "#1C1917"
                bookingFormCardBackgroundColorHex = tenant?["bookingFormCardBackgroundColor"] as? String ?? "#FFFFFF"
                galleryPageBackgroundColorHex = tenant?["galleryPageBackgroundColor"] as? String ?? "#FAF8F5"
                galleryPageTextColorHex = tenant?["galleryPageTextColor"] as? String ?? "#1C1917"
                aboutSectionBackgroundColorHex = tenant?["aboutSectionBackgroundColor"] as? String ?? "#111111"
                aboutSectionTextColorHex = tenant?["aboutSectionTextColor"] as? String ?? "#FFFFFF"
                bookingFormStyleId = BookingFormStyle.resolved(stored: tenant?["bookingFormStyleId"] as? String).rawValue
                guidedStepTitles = Self.parseGuidedStepTitles(tenant?["guidedStepTitles"] as? [String: Any])
                guidedStepOrder = GuidedFormStep.parseOrder(from: tenant?["guidedStepOrder"] as? [String])
                if let schema = tenant?["formSchema"] as? [[String: Any]] {
                    formFields = schema.compactMap { FormField.fromFirestore($0) }
                    if formFields.isEmpty { formFields = FormField.defaultFields }
                } else {
                    formFields = FormField.defaultFields
                }
                services = svc
                charterBoats = CharterBoat.parseList(tenant?["charterBoats"])
                aboutText = tenant?["aboutText"] as? String ?? ""
                let charterPlan = SubscriptionPlan.normalized(fromFirestore: tenant?["subscriptionPlan"] as? String).isCharterPlan
                contactPhone = Self.contactPhoneForEditing(
                    tenant?["contactPhone"] as? String ?? "",
                    charterPlan: charterPlan
                )
                contactEmail = tenant?["contactEmail"] as? String ?? ""
                let parsedAddress = Self.parsedStreetAndSuite(from: tenant)
                contactAddress = parsedAddress.street
                contactAddressSuite = parsedAddress.suite
                serviceArea = (tenant?["serviceArea"] as? String) ?? ""
                let parsedServiceArea = USStateServiceAreaFormatting.parseStoredServiceArea(serviceArea)
                serviceCity = parsedServiceArea.city
                serviceStateAbbr = parsedServiceArea.stateAbbr
                businessHours = tenant?["businessHours"] as? String ?? ""
                businessHoursExceptions = BusinessHoursException.parseList(tenant?["businessHoursExceptions"])
                let weeklyRaw = tenant?["businessHoursWeekly"] as? [String: Any]
                let hasWeekly = weeklyRaw.map { !$0.isEmpty } ?? false
                if hasWeekly, let parsed = BusinessHoursWeekly.fromFirestore(weeklyRaw) {
                    businessHoursWeekly = parsed
                    businessHours = Self.businessHoursDisplayString(weekly: parsed, exceptions: businessHoursExceptions)
                } else {
                    businessHoursWeekly = .defaultOfficeHours
                    businessHours = Self.businessHoursDisplayString(
                        weekly: businessHoursWeekly,
                        exceptions: businessHoursExceptions
                    )
                }
                instagramHandle = tenant?["instagramHandle"] as? String ?? ""
                webFooter = tenant?["webFooter"] as? [String: Any] ?? [:]
                webSurfaceGradients = (tenant?["webSurfaceGradients"] as? [String: Any] ?? [:]).reduce(into: [:]) { out, pair in
                    if let g = SurfaceGradient(dictionary: pair.value) { out[pair.key] = g.dictionary }
                }
                showContactOnPage = tenant?["showContactOnPage"] as? Bool ?? true
                showBusinessHoursOnPage = tenant?["showBusinessHoursOnPage"] as? Bool ?? true
                shopEnabled = tenant?["shopEnabled"] as? Bool ?? false
                shopPickupEnabled = tenant?["shopPickupEnabled"] as? Bool ?? true
                shopShowPickupAddressOnCheckout = tenant?["shopShowPickupAddressOnCheckout"] as? Bool ?? true
                shopShippingEnabled = tenant?["shopShippingEnabled"] as? Bool ?? false
                let dropOff =
                    (tenant?["shopDropOffLocation"] as? [String: Any])
                    ?? (tenant?["shopShipFrom"] as? [String: Any])
                if let dropOff {
                    shopDropOffName = dropOff["name"] as? String ?? ""
                    shopDropOffStreet = dropOff["street1"] as? String ?? dropOff["line1"] as? String ?? ""
                    shopDropOffCity = dropOff["city"] as? String ?? ""
                    shopDropOffState = dropOff["state"] as? String ?? ""
                    shopDropOffZip = dropOff["zip"] as? String ?? dropOff["postal_code"] as? String ?? ""
                } else {
                    shopDropOffName = ""
                    shopDropOffStreet = ""
                    shopDropOffCity = ""
                    shopDropOffState = ""
                    shopDropOffZip = ""
                }
                if let parcel = tenant?["shopDefaultParcel"] as? [String: Any] {
                    if let w = parcel["weightOz"] as? Double { shopDefaultWeightOz = String(format: "%g", w) }
                    if let l = parcel["lengthIn"] as? Double { shopDefaultLengthIn = String(format: "%g", l) }
                    if let w = parcel["widthIn"] as? Double { shopDefaultWidthIn = String(format: "%g", w) }
                    if let h = parcel["heightIn"] as? Double { shopDefaultHeightIn = String(format: "%g", h) }
                }
                showGalleryPage = tenant?["showGalleryPage"] as? Bool ?? true
                showBookPage = tenant?["showBookPage"] as? Bool ?? true
                showAboutPage = tenant?["showAboutPage"] as? Bool ?? true
                showChartersPage = tenant?["showChartersPage"] as? Bool ?? true
                showHowItWorksPage = tenant?["showHowItWorksPage"] as? Bool ?? true
                showTeamPage = tenant?["showTeamPage"] as? Bool ?? true
                showMeetTheTeamOnHome = tenant?["showMeetTheTeamOnHome"] as? Bool ?? true
                industry = tenant?["industry"] as? String
                industryCustomLabel = (tenant?["industryCustomLabel"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                subscriptionPlan = SubscriptionPlan.normalized(
                    fromFirestore: tenant?["subscriptionPlan"] as? String
                )
                studio12ProcessSteps = Self.mergedStudio12ProcessSteps(
                    from: tenant?["studio12ProcessSteps"],
                    industry: tenant?["industry"] as? String
                )
                charterFaqs = Self.mergedCharterFaqs(from: tenant?["charterFaqs"])
                reviews = Self.mergedSiteReviews(from: tenant?["reviews"])
                let copyMap = Self.coercedStringMap(tenant?["webCopyOverrides"])
                let meet = (copyMap["wc.charter.meetingPoint"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                charterMeetingPoint = meet.isEmpty ? "Garrison Bight Marina" : meet
                let submitLbl = (copyMap[Self.bookSubmitCopyKey] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                bookSubmitLabel = submitLbl.isEmpty ? Self.bookSubmitDefaultLabel : submitLbl
                syncCharterHomeQuoteFromCopyMap(copyMap)
                let plan = SubscriptionPlan.normalized(fromFirestore: tenant?["subscriptionPlan"] as? String)
                let resolvedTheme = WebTheme.resolvedThemeId(
                    stored: tenant?["webThemeId"] as? String,
                    industry: tenant?["industry"] as? String,
                    subscriptionPlan: plan
                )
                webThemeId = resolvedTheme
                let paletteFamily = WebTheme(rawValue: resolvedTheme)?.family ?? .classic
                let storedPaletteId = tenant?["webColorPaletteId"] as? String
                webColorPaletteId = WebColorPalettes.resolvedPaletteId(stored: storedPaletteId, family: paletteFamily)
                if (storedPaletteId ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    snapFeaturedWorkColorsToNearestPreset()
                }
                sidebarIconColorHome = tenant?["sidebarIconColorHome"] as? String ?? ""
                sidebarIconColorBooking = tenant?["sidebarIconColorBooking"] as? String ?? ""
                normalizeFeaturedGridLayoutPresets()
                syncTattooSectionThemeFromFeaturedIfNeeded()
                isLoading = false
            }
            let fetchedProducts = try await firebaseService.fetchTenantProducts(tenantId: tid)
            await MainActor.run { products = fetchedProducts }
            do {
                let fetchedShopOrders = try await firebaseService.fetchTenantShopOrders(tenantId: tid)
                await MainActor.run {
                    shopOrders = fetchedShopOrders
                    sessionStore?.replaceShopOrders(fetchedShopOrders)
                }
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
            }
            if tenant?["webThemeId"] == nil {
                let plan = SubscriptionPlan.normalized(fromFirestore: tenant?["subscriptionPlan"] as? String)
                let def = WebTheme.resolvedThemeId(
                    stored: nil,
                    industry: tenant?["industry"] as? String,
                    subscriptionPlan: plan
                )
                try? await firebaseService.updateTenant(tenantId: tid, updates: ["webThemeId": def])
            }
            if let split = persistSplit {
                do {
                    try await firebaseService.updateTenant(tenantId: tid, updates: [
                        "featuredWorkImages": split.featured,
                        "galleryImages": split.gallery
                    ])
                    await MainActor.run { invalidateWebPreview() }
                } catch {
                    await MainActor.run { errorMessage = error.localizedDescription }
                }
            }
            let plan = SubscriptionPlan.normalized(fromFirestore: tenant?["subscriptionPlan"] as? String)
            if plan.allowsTeamInvites {
                await loadTeamMemberVisibility(ownerUid: tenant?["ownerUid"] as? String)
            } else {
                await MainActor.run { teamMemberVisibility = [] }
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                isLoading = false
            }
        }
    }

    func saveHome() async {
        guard let tid = tenantId else { return }
        if usesPortfolioStyleWebChrome {
            galleryPageBackgroundColorHex = featuredWorkBackgroundColorHex
            galleryPageTextColorHex = featuredWorkTextColorHex
        }
        let fam = WebTheme(rawValue: webThemeId)?.family ?? .classic
        let isClassicOrStudio12 = fam == .classic || fam == .studio12
        let existingDoc = try? await firebaseService.fetchTenant(tenantId: tid)
        var updates: [String: Any] = [
            "displayName": displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            "logoUrl": logoUrl,
            "heroImageUrl": heroImageUrl,
            "heroImagePixelWidth": heroImagePixelWidth,
            "heroImagePixelHeight": heroImagePixelHeight,
            "featuredWorkImages": featuredWorkImages,
            "galleryImages": galleryImages,
            "galleryGridLayout": galleryGridLayout,
            "galleryLayoutStyle": galleryLayoutStyle.rawValue,
            "backgroundColor": backgroundColorHex,
            "cardSurfaceColor": cardSurfaceColorHex,
            "textColor": textColorHex,
            "primaryColor": primaryColorHex,
            "primaryColorHover": primaryColorHoverHex,
            "accentTextColor": accentTextColorHex,
            "sidebarBackgroundColor": sidebarBackgroundColorHex,
            "sidebarTextColor": sidebarTextColorHex,
            "sidebarCloseIconColor": sidebarCloseIconColorHex,
            "successColor": successColorHex,
            "cardBorderRadius": cardBorderRadius,
            "tagline": tagline,
            "luxeHeroTagline": Self.bulkSaveOptionalSiteText(luxeHeroTagline, existingFirestore: existingDoc?["luxeHeroTagline"]),
            "luxePromoHeadline": Self.bulkSaveOptionalSiteText(luxePromoHeadline, existingFirestore: existingDoc?["luxePromoHeadline"]),
            "sidebarIconColorHome": sidebarIconColorHome,
            "sidebarIconColorBooking": sidebarIconColorBooking,
            "featuredWorkBackgroundColor": featuredWorkBackgroundColorHex,
            "featuredWorkTextColor": featuredWorkTextColorHex
        ]
        if !isClassicOrStudio12 {
            updates["bookingFormCardBackgroundColor"] = bookingFormCardBackgroundColorHex
        }
        if usesPortfolioStyleWebChrome {
            updates["galleryPageBackgroundColor"] = featuredWorkBackgroundColorHex
            updates["galleryPageTextColor"] = featuredWorkTextColorHex
        }
        if fam == .blade || fam == .stonecut {
            updates["bladeHeroTagline"] = Self.bulkSaveOptionalSiteText(bladeHeroTagline, existingFirestore: existingDoc?["bladeHeroTagline"])
            updates["bladeHeroDescription"] = Self.bulkSaveOptionalSiteText(bladeHeroDescription, existingFirestore: existingDoc?["bladeHeroDescription"])
        }
        if fam == .classic {
            updates["classicShowServiceDuration"] = classicShowServiceDuration
            updates["classicFeaturedWorkEyebrow"] = Self.bulkSaveOptionalSiteText(classicFeaturedWorkEyebrow, existingFirestore: existingDoc?["classicFeaturedWorkEyebrow"])
            updates["classicFeaturedWorkHeading"] = Self.bulkSaveOptionalSiteText(classicFeaturedWorkHeading, existingFirestore: existingDoc?["classicFeaturedWorkHeading"])
            updates["classicFeaturedWorkSub"] = Self.bulkSaveOptionalSiteText(classicFeaturedWorkSub, existingFirestore: existingDoc?["classicFeaturedWorkSub"])
            updates["classicFeaturedWorkEmpty"] = Self.bulkSaveOptionalSiteText(classicFeaturedWorkEmpty, existingFirestore: existingDoc?["classicFeaturedWorkEmpty"])
            updates["classicServicesEyebrow"] = Self.bulkSaveOptionalSiteText(classicServicesEyebrow, existingFirestore: existingDoc?["classicServicesEyebrow"])
            updates["classicServicesHeading"] = Self.bulkSaveOptionalSiteText(classicServicesHeading, existingFirestore: existingDoc?["classicServicesHeading"])
            updates["classicServicesExpandableCard"] = classicServicesExpandableCard
            updates["classicAboutEyebrow"] = Self.bulkSaveOptionalSiteText(classicAboutEyebrow, existingFirestore: existingDoc?["classicAboutEyebrow"])
            updates["classicAboutHeading"] = Self.bulkSaveOptionalSiteText(classicAboutHeading, existingFirestore: existingDoc?["classicAboutHeading"])
            updates["classicAboutImageUrl"] = classicAboutImageUrl
            updates["classicAboutImagePixelWidth"] = classicAboutImagePixelWidth
            updates["classicAboutImagePixelHeight"] = classicAboutImagePixelHeight
        }
        if fam == .luxe {
            updates["luxeFeaturedWorkEyebrow"] = Self.bulkSaveOptionalSiteText(luxeFeaturedWorkEyebrow, existingFirestore: existingDoc?["luxeFeaturedWorkEyebrow"])
            updates["luxeFeaturedWorkHeading"] = Self.bulkSaveOptionalSiteText(luxeFeaturedWorkHeading, existingFirestore: existingDoc?["luxeFeaturedWorkHeading"])
            updates["luxeShowFeaturedWorkStrip"] = luxeShowFeaturedWorkStrip
            updates["luxeHomeServicesEyebrow"] = Self.bulkSaveOptionalSiteText(luxeHomeServicesEyebrow, existingFirestore: existingDoc?["luxeHomeServicesEyebrow"])
            updates["luxeHomeServicesHeading"] = Self.bulkSaveOptionalSiteText(luxeHomeServicesHeading, existingFirestore: existingDoc?["luxeHomeServicesHeading"])
            updates["luxeShowHomeServicesSection"] = luxeShowHomeServicesSection
            updates["luxeHomeServicesExpandableCard"] = luxeHomeServicesExpandableCard
        }
        if fam == .studio12 {
            updates["heroTagline"] = Self.bulkSaveOptionalSiteText(heroTagline, existingFirestore: existingDoc?["heroTagline"])
            updates["studio12HeroEyebrow"] = Self.bulkSaveOptionalSiteText(studio12HeroEyebrow, existingFirestore: existingDoc?["studio12HeroEyebrow"])
            updates["studio12HeroHeadline"] = studio12HeroHeadline
            updates["studio12HeroLine1"] = ""
            updates["studio12HeroLine2"] = ""
            updates["aboutText"] = aboutText
            updates["studio12PhilosophyImageUrl"] = studio12PhilosophyImageUrl
            updates["studio12PhilosophyImagePixelWidth"] = studio12PhilosophyImagePixelWidth
            updates["studio12PhilosophyImagePixelHeight"] = studio12PhilosophyImagePixelHeight
            updates["studio12PhilosophyHeadline"] = studio12PhilosophyHeadline
            updates["studio12PhilosophyHeadLine1"] = ""
            updates["studio12PhilosophyHeadLine2"] = ""
            updates["studio12PhilosophyHeadItalic"] = ""
            updates["studio12BookCtaHeadline"] = studio12BookCtaHeadline
            updates["studio12BookCtaLine1"] = ""
            updates["studio12BookCtaItalic"] = ""
            updates["studio12BookCtaBody"] = Self.bulkSaveOptionalSiteText(studio12BookCtaBody, existingFirestore: existingDoc?["studio12BookCtaBody"])
            updates["studio12BookCtaImageUrl"] = studio12BookCtaImageUrl
            updates["studio12BookCtaImagePixelWidth"] = studio12BookCtaImagePixelWidth
            updates["studio12BookCtaImagePixelHeight"] = studio12BookCtaImagePixelHeight
            updates["studio12ShowServicesSection"] = studio12ShowServicesSection
            updates["studio12ShowProcessSection"] = studio12ShowProcessSection
            updates["studio12ProcessSteps"] = studio12ProcessSteps
                .sorted { $0.id < $1.id }
                .map { ["title": $0.title, "body": $0.body] }
        }
        if usesCharterWebTheme {
            updates["heroTagline"] = Self.bulkSaveOptionalSiteText(heroTagline, existingFirestore: existingDoc?["heroTagline"])
            updates["heroSubtitle"] = Self.bulkSaveOptionalSiteText(heroSubtitle, existingFirestore: existingDoc?["heroSubtitle"])
            updates["aboutText"] = aboutText
            updates["studio12ProcessSteps"] = studio12ProcessStepsFirestorePayload()
            updates["charterFaqs"] = charterFaqsFirestorePayload()
            var copyMap = Self.coercedStringMap(existingDoc?["webCopyOverrides"])
            copyMap[Self.charterQuoteCopyKey] = charterHomeQuote.trimmingCharacters(in: .whitespacesAndNewlines)
            copyMap[Self.charterQuoteByCopyKey] = charterHomeQuoteBy.trimmingCharacters(in: .whitespacesAndNewlines)
            updates["webCopyOverrides"] = copyMap
        }
        if showsSiteReviewsEditor {
            updates["reviews"] = reviewsFirestorePayload()
        }
        await saveTenantUpdates(tid, updates)
    }

    /// Keeps Gallery page colors in sync with Featured work for portfolio-style web themes.
    private func syncTattooSectionThemeFromFeaturedIfNeeded() {
        guard usesPortfolioStyleWebChrome else { return }
        galleryPageBackgroundColorHex = featuredWorkBackgroundColorHex
        galleryPageTextColorHex = featuredWorkTextColorHex
    }

    func saveGalleryPageColors() async {
        guard let tid = tenantId else { return }
        if usesPortfolioStyleWebChrome {
            syncTattooSectionThemeFromFeaturedIfNeeded()
        }
        await saveTenantUpdates(tid, [
            "galleryPageBackgroundColor": galleryPageBackgroundColorHex,
            "galleryPageTextColor": galleryPageTextColorHex
        ])
    }

    /// Persists `/gallery` layout choice (any template).
    func saveGalleryLayoutStyle() async {
        guard let tid = tenantId else { return }
        await saveTenantUpdates(tid, ["galleryLayoutStyle": galleryLayoutStyle.rawValue])
        await MainActor.run { invalidateWebPreview() }
    }

    /// Removes stale Quick-edit hours copy so the live site uses `businessHours` from the weekly editor.
    private static func webCopyOverridesWithoutContactHours(_ doc: [String: Any]?) -> [String: String]? {
        var map = coercedStringMap(doc?["webCopyOverrides"])
        guard map.removeValue(forKey: "wc.contact.hours") != nil else { return nil }
        return map
    }

    func saveBusinessHours() async {
        guard let tid = tenantId else { return }
        let hoursString = Self.businessHoursDisplayString(weekly: businessHoursWeekly, exceptions: businessHoursExceptions)
        var updates: [String: Any] = [
            "businessHours": hoursString,
            "showBusinessHoursOnPage": showBusinessHoursOnPage,
            "businessHoursWeekly": businessHoursWeekly.firestoreDayMap(),
            "businessHoursExceptions": businessHoursExceptions.map { $0.toFirestore() },
        ]
        if let doc = try? await firebaseService.fetchTenant(tenantId: tid),
           let clearedOverrides = Self.webCopyOverridesWithoutContactHours(doc) {
            updates["webCopyOverrides"] = clearedOverrides
        }
        await saveTenantUpdates(tid, updates)
        await MainActor.run {
            businessHours = hoursString
        }
    }

    func saveAbout() async {
        guard let tid = tenantId else { return }
        normalizeServiceCityTitleCase()
        composeServiceAreaForPersistence()
        let hoursString = Self.businessHoursDisplayString(weekly: businessHoursWeekly, exceptions: businessHoursExceptions)
        var updates: [String: Any] = [
            "aboutText": aboutText,
            "contactPhone": contactPhone,
            "contactEmail": contactEmail,
            "serviceArea": serviceArea,
            "businessHours": hoursString,
            "instagramHandle": Self.normalizedInstagramHandle(instagramHandle),
            "showContactOnPage": showContactOnPage,
            "showBusinessHoursOnPage": showBusinessHoursOnPage,
            "aboutSectionBackgroundColor": aboutSectionBackgroundColorHex,
            "aboutSectionTextColor": aboutSectionTextColorHex,
            "businessHoursWeekly": businessHoursWeekly.firestoreDayMap(),
            "businessHoursExceptions": businessHoursExceptions.map { $0.toFirestore() }
        ]
        updates.merge(contactAddressFirestoreUpdates()) { _, new in new }
        let existingDoc = try? await firebaseService.fetchTenant(tenantId: tid)
        if (WebTheme(rawValue: webThemeId)?.family ?? .classic) == .classic {
            updates["classicShowAboutStats"] = classicShowAboutStats
            updates["classicStatYearsValue"] = Self.bulkSaveOptionalSiteText(classicStatYearsValue, existingFirestore: existingDoc?["classicStatYearsValue"])
            updates["classicStatYearsLabel"] = Self.bulkSaveOptionalSiteText(classicStatYearsLabel, existingFirestore: existingDoc?["classicStatYearsLabel"])
            updates["classicStatClientsValue"] = Self.bulkSaveOptionalSiteText(classicStatClientsValue, existingFirestore: existingDoc?["classicStatClientsValue"])
            updates["classicStatClientsLabel"] = Self.bulkSaveOptionalSiteText(classicStatClientsLabel, existingFirestore: existingDoc?["classicStatClientsLabel"])
            updates["classicStatRatedValue"] = Self.bulkSaveOptionalSiteText(classicStatRatedValue, existingFirestore: existingDoc?["classicStatRatedValue"])
            updates["classicStatRatedLabel"] = Self.bulkSaveOptionalSiteText(classicStatRatedLabel, existingFirestore: existingDoc?["classicStatRatedLabel"])
            updates["classicAboutEyebrow"] = Self.bulkSaveOptionalSiteText(classicAboutEyebrow, existingFirestore: existingDoc?["classicAboutEyebrow"])
            updates["classicAboutHeading"] = Self.bulkSaveOptionalSiteText(classicAboutHeading, existingFirestore: existingDoc?["classicAboutHeading"])
        }
        if subscriptionPlan.isCharterPlan {
            updates["showCharterContactCaptain"] = showCharterContactCaptain
        }
        if let existingDoc,
           let clearedOverrides = Self.webCopyOverridesWithoutContactHours(existingDoc) {
            updates["webCopyOverrides"] = clearedOverrides
        }
        await saveTenantUpdates(tid, updates)
        await MainActor.run {
            businessHours = hoursString
        }
    }

    /// Weekly summary plus optional special dates for the public site.
    static func businessHoursDisplayString(weekly: BusinessHoursWeekly, exceptions: [BusinessHoursException]) -> String {
        var parts: [String] = [weekly.formattedDisplayString()]
        let exLines = exceptions.sorted { $0.dateYmd < $1.dateYmd }.map { $0.formattedDisplayLine() }
        if !exLines.isEmpty {
            parts.append("— Special dates —")
            parts.append(contentsOf: exLines)
        }
        return parts.joined(separator: "\n")
    }

    func syncBusinessHoursStringFromWeekly() {
        businessHours = Self.businessHoursDisplayString(weekly: businessHoursWeekly, exceptions: businessHoursExceptions)
    }

    func replaceBusinessHoursDay(index: Int, schedule: DaySchedule) {
        guard businessHoursWeekly.days.indices.contains(index) else { return }
        var w = businessHoursWeekly
        w.days[index] = schedule
        w.normalizeDay(at: index)
        businessHoursWeekly = w
        syncBusinessHoursStringFromWeekly()
    }

    func setBusinessHoursExceptions(_ items: [BusinessHoursException]) {
        businessHoursExceptions = items
        syncBusinessHoursStringFromWeekly()
    }

    func upsertBusinessHoursException(_ item: BusinessHoursException) {
        var list = businessHoursExceptions
        if let i = list.firstIndex(where: { $0.id == item.id }) {
            list[i] = item
        } else {
            list.append(item)
        }
        businessHoursExceptions = list.sorted { $0.dateYmd < $1.dateYmd }
        syncBusinessHoursStringFromWeekly()
    }

    func removeBusinessHoursException(id: String) {
        businessHoursExceptions.removeAll { $0.id == id }
        syncBusinessHoursStringFromWeekly()
    }

    /// Copies `schedule` to each index in `indices` (0 = Mon … 6 = Sun).
    func applySchedule(_ schedule: DaySchedule, toIndices indices: Set<Int>) {
        var w = businessHoursWeekly
        for i in indices where w.days.indices.contains(i) {
            w.days[i] = schedule
            w.normalizeDay(at: i)
        }
        businessHoursWeekly = w
        syncBusinessHoursStringFromWeekly()
    }

    /// Keeps builder in sync when logo is changed in Settings.
    func syncLogoUrlFromExternal(_ url: String) {
        logoUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Logo tools (Edit toolbar → Logo), same settings as the web editor's Photos → Logo

    /// What the header-brand preview message needs (`design-bridge.js` `applyHeaderBrand`).
    /// `bustCache` forces the header `<img>` to reload (same Storage URL, or a WKWebView that kept the old file).
    var headerBrandPreviewPayload: [String: Any] { headerBrandPreviewPayload(bustCache: false) }

    func headerBrandPreviewPayload(bustCache: Bool) -> [String: Any] {
        var payload: [String: Any] = ["mode": webHeaderBrand, "logoUrl": logoUrl, "height": webLogoHeight]
        if bustCache { payload["bust"] = true }
        return payload
    }

    /// Effective slider value: the saved height, or 40 (the web editor's default) when unset.
    var webLogoHeightForSlider: Int { webLogoHeight >= 24 ? min(webLogoHeight, 64) : 40 }

    // MARK: Footer content

    private var footerSaveTask: Task<Void, Never>?

    static let footerMaxLinks = 6

    func footerFlag(_ key: String, defaultOn: Bool) -> Bool {
        webFooter[key] as? Bool ?? defaultOn
    }

    func footerText(_ key: String) -> String { webFooter[key] as? String ?? "" }

    var footerLinks: [[String: String]] {
        (webFooter["links"] as? [[String: Any]] ?? []).map {
            ["label": $0["label"] as? String ?? "", "url": $0["url"] as? String ?? ""]
        }
    }

    func setFooterFlag(_ key: String, _ value: Bool) { webFooter[key] = value; scheduleFooterSave() }
    func setFooterText(_ key: String, _ value: String) { webFooter[key] = value; scheduleFooterSave() }
    func setFooterLinks(_ links: [[String: String]]) { webFooter["links"] = links; scheduleFooterSave() }

    /// What the live preview needs to redraw the footer.
    var footerPreviewPayload: [String: Any] {
        ["webFooter": webFooter, "instagramHandle": Self.normalizedInstagramHandle(instagramHandle), "keepSelected": true]
    }

    /// Saves footer settings a moment after the last change (typing sends many).
    func scheduleFooterSave() {
        footerSaveTask?.cancel()
        footerSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.saveFooterSettings()
        }
    }

    func saveFooterSettings() async {
        guard let tid = tenantId, !blockIfDemoReadOnly() else { return }
        let updates: [String: Any] = [
            "webFooter": webFooter,
            "instagramHandle": Self.normalizedInstagramHandle(instagramHandle)
        ]
        do {
            try await firebaseService.replaceTenantFields(tenantId: tid, updates: updates)
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    private var logoToolSaveTask: Task<Void, Never>?

    /// Saves header / size / tab icon a moment after the last change (slider drags send many).
    func scheduleLogoToolSave() {
        logoToolSaveTask?.cancel()
        logoToolSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.saveLogoToolSettings()
        }
    }

    func saveLogoToolSettings() async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        var updates: [String: Any] = ["webHeaderBrand": webHeaderBrand, "webTabIcon": webTabIcon]
        if (24...96).contains(webLogoHeight) { updates["webLogoHeight"] = webLogoHeight }
        do {
            try await firebaseService.updateTenant(tenantId: tid, updates: updates)
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    /// Uploads a new logo. Header set to Name is switched to name + logo so the image is actually visible.
    func uploadLogo(imageData: Data) async -> Bool {
        guard let tid = tenantId else { return false }
        if blockIfDemoReadOnly() { return false }
        await MainActor.run { isUploadingLogo = true; errorMessage = nil }
        defer { Task { @MainActor in isUploadingLogo = false } }
        do {
            let url = try await firebaseService.uploadTenantWebLogo(tenantId: tid, imageData: imageData)
            var updates: [String: Any] = ["logoUrl": url]
            let revealLogo = webHeaderBrand == "name"
            if revealLogo { updates["webHeaderBrand"] = "both" }
            try await firebaseService.updateTenant(tenantId: tid, updates: updates)
            await MainActor.run {
                logoUrl = url
                if revealLogo { webHeaderBrand = "both" }
            }
            NotificationCenter.default.post(name: .tenantLogoDidChange, object: nil, userInfo: ["logoUrl": url])
            return true
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
            return false
        }
    }

    // MARK: - Section tools (Edit toolbar → tap a section), same fields as the web editor's section panel

    /// Reads the latest copy of one map field, changes it, saves it, and returns the saved map, so a change
    /// made on the web since this screen loaded isn't overwritten.
    private func updateTenantMap(_ field: String, _ change: (inout [String: Any]) -> Void) async -> [String: Any]? {
        guard let tid = tenantId else { return nil }
        if blockIfDemoReadOnly() { return nil }
        do {
            let doc = try await firebaseService.fetchTenant(tenantId: tid)
            var map = doc?[field] as? [String: Any] ?? [:]
            change(&map)
            try await firebaseService.replaceTenantFields(tenantId: tid, updates: [field: map])
            return map
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
            return nil
        }
    }

    static let seoTitleLimit = 120
    static let seoDescriptionLimit = 300

    /// Saves the Google title and description. Same fields (and limits) as the AI assistant uses.
    func saveSearchAndSharing(title: String, description: String) async -> Bool {
        guard let tid = tenantId, !blockIfDemoReadOnly() else { return false }
        let t = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.seoTitleLimit))
        let d = String(description.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.seoDescriptionLimit))
        do {
            try await firebaseService.replaceTenantFields(tenantId: tid, updates: ["seoTitle": t, "seoDescription": d])
            await MainActor.run { seoTitle = t; seoDescription = d }
            return true
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
            return false
        }
    }

    /// Layout ("about" → "stack") or alignment ("aboutAlign" → "center"). Returns the map for the live preview.
    func setSectionLayout(key: String, value: String) async -> [String: String] {
        await MainActor.run { webSectionLayouts[key] = value }
        if let saved = await updateTenantMap("webSectionLayouts", { $0[key] = value }) {
            let map = Self.coercedStringMap(saved)
            await MainActor.run { webSectionLayouts = map }
        }
        return webSectionLayouts
    }

    /// nil removes the section's photo setting. Returns the map for the live preview.
    func setSectionPhoto(sectionId: String, _ photo: [String: Any]?) async -> [String: [String: Any]] {
        await MainActor.run {
            if let photo { webSectionPhotos[sectionId] = photo } else { webSectionPhotos.removeValue(forKey: sectionId) }
        }
        if let saved = await updateTenantMap("webSectionPhotos", { map in
            if let photo { map[sectionId] = photo } else { map.removeValue(forKey: sectionId) }
        }) {
            let map = saved.compactMapValues { $0 as? [String: Any] }
            await MainActor.run { webSectionPhotos = map }
        }
        return webSectionPhotos
    }

    /// Uploads a photo to show beside a section's content, on the chosen side.
    func uploadSectionPhoto(sectionId: String, side: String, imageData: Data) async -> [String: [String: Any]]? {
        guard let tid = tenantId else { return nil }
        if blockIfDemoReadOnly() { return nil }
        await MainActor.run { isUploadingSectionPhoto = true; errorMessage = nil }
        defer { Task { @MainActor in isUploadingSectionPhoto = false } }
        do {
            let url = try await firebaseService.uploadTenantGalleryImage(tenantId: tid, imageData: imageData)
            return await setSectionPhoto(sectionId: sectionId, ["url": url, "side": side == "right" ? "right" : "left"])
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
            return nil
        }
    }

    /// Button look for one CTA: solid (default, removes the entry), outline, pill or link.
    func setButtonStyle(key: String, look: String) async -> [String: String] {
        await MainActor.run {
            if look == "solid" { webButtonStyles.removeValue(forKey: key) } else { webButtonStyles[key] = look }
        }
        if let saved = await updateTenantMap("webButtonStyles", { map in
            if look == "solid" { map.removeValue(forKey: key) } else { map[key] = look }
        }) {
            let map = Self.coercedStringMap(saved)
            await MainActor.run { webButtonStyles = map }
        }
        return webButtonStyles
    }

    /// Hidden section ids on a page (from `webPage[page].sections`).
    func hiddenSections(page: String) -> [String] {
        let sections = ((webPage[page] as? [String: Any])?["sections"] as? [String: Any]) ?? [:]
        return sections.compactMap { id, v in ((v as? [String: Any])?["hidden"] as? Bool) == true ? id : nil }
    }

    /// Saves a page's section order, and optionally flips one section's hidden switch.
    /// Returns the live-preview payload `{ order, hidden }`.
    func savePageSections(page: String, order: [String], toggleHiddenId: String? = nil, currentlyHidden: Bool = false) async -> [String: Any] {
        func apply(_ webPage: inout [String: Any]) {
            var pageMap = webPage[page] as? [String: Any] ?? [:]
            var sections = pageMap["sections"] as? [String: Any] ?? [:]
            if let id = toggleHiddenId {
                var entry = sections[id] as? [String: Any] ?? [:]
                entry["hidden"] = !currentlyHidden
                sections[id] = entry
            }
            pageMap["order"] = order
            pageMap["sections"] = sections
            webPage[page] = pageMap
        }
        await MainActor.run { apply(&webPage) }
        if let saved = await updateTenantMap("webPage", { apply(&$0) }) {
            await MainActor.run { webPage = saved }
        }
        return ["order": order, "hidden": hiddenSections(page: page)]
    }

    func setHeaderCart(_ show: Bool) async {
        guard let tid = tenantId, !blockIfDemoReadOnly() else { return }
        await MainActor.run { webHeaderCart = show }
        do {
            try await firebaseService.updateTenant(tenantId: tid, updates: ["webHeaderCart": show])
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    // MARK: Text boxes placed inside a section (same data as the web editor)

    static let maxTextBoxes = 20

    func isTextBox(id: String) -> Bool {
        (webBlocks[id] as? [String: Any])?["type"] as? String == "inline"
    }

    /// The box whose words are being edited, from a preview field key `wc.block.{id}.body`.
    func textBoxId(forFieldKey key: String) -> String? {
        let parts = key.split(separator: ".").map(String.init)
        guard parts.count == 4, parts[0] == "wc", parts[1] == "block", parts[3] == "body", isTextBox(id: parts[2]) else { return nil }
        return parts[2]
    }

    /// Adds a box at a spot, or moves `moving` there. Other boxes left empty are cleared so they can't pile up.
    func placeTextBox(_ spot: [String: Any], words: String? = nil) async -> (id: String, blocks: [String: Any], copy: [String: Any])? {
        guard let tid = tenantId, !blockIfDemoReadOnly() else { return nil }
        let moving = (spot["moving"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let suffix = String((0..<4).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
        let id = moving ?? "blk-" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36) + suffix
        do {
            let doc = try await firebaseService.fetchTenant(tenantId: tid)
            var blocks = doc?["webBlocks"] as? [String: Any] ?? [:]
            var copy = doc?["webCopyOverrides"] as? [String: Any] ?? [:]
            if let words { copy["wc.block.\(id).body"] = words }
            func isInline(_ value: Any) -> Bool { (value as? [String: Any])?["type"] as? String == "inline" }
            for (key, value) in blocks where key != id && isInline(value) {
                let words = (copy["wc.block.\(key).body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if words.isEmpty { blocks.removeValue(forKey: key) }
            }
            if moving == nil, blocks.values.filter(isInline).count >= Self.maxTextBoxes {
                await MainActor.run { errorMessage = "You can have up to \(Self.maxTextBoxes) text boxes." }
                return nil
            }
            var entry = blocks[id] as? [String: Any] ?? ["type": "inline", "page": "home"]
            entry["section"] = spot["section"] as? String ?? ""
            entry["anchor"] = spot["anchor"] as? String ?? ""
            entry["pos"] = (spot["pos"] as? String) == "before" ? "before" : "after"
            entry["index"] = (spot["index"] as? NSNumber)?.intValue ?? 0
            blocks[id] = entry
            var updates: [String: Any] = ["webBlocks": blocks]
            if words != nil { updates["webCopyOverrides"] = copy }
            try await firebaseService.replaceTenantFields(tenantId: tid, updates: updates)
            let saved = blocks
            await MainActor.run { webBlocks = saved }
            return (id, saved, copy)
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
            return nil
        }
    }

    // MARK: Text box undo / redo

    private func isInlineBlock(_ value: Any) -> Bool { (value as? [String: Any])?["type"] as? String == "inline" }

    /// The saved text boxes and their words right now, for Undo / Redo.
    func textBoxSnapshot() async -> TextBoxSnapshot? {
        guard let tid = tenantId else { return nil }
        guard let doc = try? await firebaseService.fetchTenant(tenantId: tid) else { return nil }
        let blocks = (doc["webBlocks"] as? [String: Any] ?? [:]).filter { isInlineBlock($0.value) }
        let copy = doc["webCopyOverrides"] as? [String: Any] ?? [:]
        var words: [String: String] = [:]
        for id in blocks.keys {
            let key = "wc.block.\(id).body"
            if let text = copy[key] as? String { words[key] = text }
        }
        let payload: [String: Any] = ["blocks": blocks, "words": words]
        guard let json = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return nil }
        return TextBoxSnapshot(json: json)
    }

    /// Runs a text box change and records it so Undo can reverse it.
    func recordingTextBoxHistory<T>(_ history: QuickEditHistoryStore, _ action: () async -> T?) async -> T? {
        let before = await textBoxSnapshot()
        let result = await action()
        if result != nil, let before, let after = await textBoxSnapshot() {
            await MainActor.run { history.recordTextBoxes(before: before, after: after) }
        }
        return result
    }

    /// Puts every text box and its words back exactly as a snapshot had them. Returns the maps for the live preview.
    func applyTextBoxSnapshot(_ snapshot: TextBoxSnapshot) async -> (blocks: [String: Any], copy: [String: Any])? {
        guard let tid = tenantId, !blockIfDemoReadOnly() else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: snapshot.json) as? [String: Any] else { return nil }
        let want = object["blocks"] as? [String: Any] ?? [:]
        let words = object["words"] as? [String: String] ?? [:]
        do {
            let doc = try await firebaseService.fetchTenant(tenantId: tid)
            var blocks = doc?["webBlocks"] as? [String: Any] ?? [:]
            var copy = doc?["webCopyOverrides"] as? [String: Any] ?? [:]
            for (id, value) in blocks where isInlineBlock(value) {
                blocks.removeValue(forKey: id)
                copy.removeValue(forKey: "wc.block.\(id).body")
            }
            for (id, value) in want { blocks[id] = value }
            for (key, text) in words { copy[key] = text }
            try await firebaseService.replaceTenantFields(tenantId: tid, updates: ["webBlocks": blocks, "webCopyOverrides": copy])
            let savedBlocks = blocks, savedCopy = copy
            await MainActor.run { webBlocks = savedBlocks }
            return (savedBlocks, savedCopy)
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
            return nil
        }
    }

    func setTextBoxAlign(id: String, _ side: String) async -> [String: Any]? {
        guard let blocks = await updateTenantMap("webBlocks", { map in
            guard var entry = map[id] as? [String: Any] else { return }
            entry["textAlign"] = side
            map[id] = entry
        }) else { return nil }
        await MainActor.run { webBlocks = blocks }
        return blocks
    }

    func deleteTextBox(id: String) async -> [String: Any]? {
        guard let blocks = await updateTenantMap("webBlocks", { $0.removeValue(forKey: id) }) else { return nil }
        await MainActor.run { webBlocks = blocks }
        await removeBlockCopy(id: id, fromItem: nil)
        return blocks
    }

    // MARK: Added sections (Text box, FAQ, Policies, Hours and map)

    static let maxBlocksPerPage = 8
    static let maxBlockItems = 12

    func blockCount(page: String) -> Int {
        webBlocks.values.filter {
            let block = $0 as? [String: Any]
            // Text boxes placed inside a section don't count toward the section limit.
            return (block?["page"] as? String ?? "home") == page && (block?["type"] as? String) != "inline"
        }.count
    }

    /// Adds a section at the end of the page's list. Returns the new id and the live-preview payloads.
    func addPageBlock(type: String, page: String, order: [String]) async -> (id: String, blocks: [String: Any], pageSections: [String: Any])? {
        guard ["text", "faq", "policies", "hours"].contains(type), blockCount(page: page) < Self.maxBlocksPerPage else { return nil }
        let suffix = String((0..<4).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
        let id = "blk-" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36) + suffix
        var entry: [String: Any] = ["type": type, "page": page]
        if type == "faq" || type == "policies" { entry["count"] = 3 }
        guard let blocks = await updateTenantMap("webBlocks", { $0[id] = entry }) else { return nil }
        await MainActor.run { webBlocks = blocks }
        let payload = await savePageSections(page: page, order: order + [id])
        return (id, blocks, payload)
    }

    /// Changes how many questions or policies an added section has (1...12). Removed ones lose their words.
    func setBlockItemCount(id: String, count: Int) async -> [String: Any]? {
        let next = max(1, min(count, Self.maxBlockItems))
        guard let blocks = await updateTenantMap("webBlocks", { map in
            var entry = map[id] as? [String: Any] ?? [:]
            entry["count"] = next
            map[id] = entry
        }) else { return nil }
        await MainActor.run { webBlocks = blocks }
        await removeBlockCopy(id: id, fromItem: next)
        return blocks
    }

    /// Deletes an added section, its place in the page order, and its words.
    func deletePageBlock(id: String, page: String, order: [String]) async -> (blocks: [String: Any], pageSections: [String: Any])? {
        var inside: [String] = []
        guard let blocks = await updateTenantMap("webBlocks", { map in
            map.removeValue(forKey: id)
            // Text boxes placed inside the section go with it.
            inside = map.compactMap { key, value in
                let box = value as? [String: Any]
                return box?["type"] as? String == "inline" && box?["section"] as? String == id ? key : nil
            }
            inside.forEach { map.removeValue(forKey: $0) }
        }) else { return nil }
        await MainActor.run { webBlocks = blocks }
        for box in [id] + inside { await removeBlockCopy(id: box, fromItem: nil) }
        let payload = await savePageSections(page: page, order: order.filter { $0 != id })
        return (blocks, payload)
    }

    /// Words of an added section: `wc.block.{id}.…`; with `fromItem`, only questions/answers from that number on.
    private func removeBlockCopy(id: String, fromItem: Int?) async {
        let prefix = "wc.block.\(id)."
        _ = await updateTenantMap("webCopyOverrides") { map in
            for key in Array(map.keys) where key.hasPrefix(prefix) {
                guard let fromItem else { map.removeValue(forKey: key); continue }
                if let range = key.range(of: #"\.(?:q|a)(\d+)$"#, options: .regularExpression),
                   let n = Int(key[range].drop(while: { !$0.isNumber })), n >= fromItem {
                    map.removeValue(forKey: key)
                }
            }
        }
    }

    /// Puts a page's section order and hidden switches back exactly as a snapshot had them (Undo / Redo).
    func applyPageSectionsSnapshot(page: String, snapshot: PageSectionsSnapshot) async -> [String: Any] {
        let hidden = Set(snapshot.hidden)
        func apply(_ webPage: inout [String: Any]) {
            var pageMap = webPage[page] as? [String: Any] ?? [:]
            var sections = pageMap["sections"] as? [String: Any] ?? [:]
            for id in Set(sections.keys).union(snapshot.order) {
                var entry = sections[id] as? [String: Any] ?? [:]
                if hidden.contains(id) { entry["hidden"] = true } else { entry.removeValue(forKey: "hidden") }
                sections[id] = entry
            }
            pageMap["order"] = snapshot.order
            pageMap["sections"] = sections
            webPage[page] = pageMap
        }
        await MainActor.run { apply(&webPage) }
        if let saved = await updateTenantMap("webPage", { apply(&$0) }) {
            await MainActor.run { webPage = saved }
        }
        return ["order": snapshot.order, "hidden": hiddenSections(page: page)]
    }

    /// Removes the logo; the header goes back to the shop name (web editor does the same).
    func removeLogo() async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        do {
            try await firebaseService.updateTenant(tenantId: tid, updates: ["logoUrl": "", "webHeaderBrand": "name"])
            await MainActor.run { logoUrl = ""; webHeaderBrand = "name" }
            NotificationCenter.default.post(name: .tenantLogoDidChange, object: nil, userInfo: ["logoUrl": ""])
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    func uploadHeroImage(imageData: Data) async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        await MainActor.run { isUploadingHero = true; errorMessage = nil }
        do {
            let url = try await firebaseService.uploadTenantHeroImage(tenantId: tid, imageData: imageData)
            let dims = Self.pixelDimensionsOfJPEGData(imageData) ?? (w: 16, h: 9)
            try await firebaseService.updateTenant(tenantId: tid, updates: [
                "heroImageUrl": url,
                "heroImagePixelWidth": dims.w,
                "heroImagePixelHeight": dims.h
            ])
            do {
                try await firebaseService.syncMyPublicSite()
            } catch {
                // Public projection is Admin-only; preview still reloads and native inject can stamp.
            }
            await MainActor.run {
                heroImageUrl = url
                heroImagePixelWidth = dims.w
                heroImagePixelHeight = dims.h
                isUploadingHero = false
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                isUploadingHero = false
            }
        }
    }

    private static func intFromFirestore(_ value: Any?) -> Int? {
        switch value {
        case let i as Int: return i
        case let n as NSNumber: return n.intValue
        default: return nil
        }
    }

    private static func pixelDimensionsOfJPEGData(_ data: Data) -> (w: Int, h: Int)? {
        guard let img = UIImage(data: data) else { return nil }
        let w = Int(round(img.size.width * img.scale))
        let h = Int(round(img.size.height * img.scale))
        guard w > 0, h > 0 else { return nil }
        return (w, h)
    }

    func uploadClassicAboutImage(imageData: Data) async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        await MainActor.run { isUploadingClassicAboutImage = true; errorMessage = nil }
        do {
            let url = try await firebaseService.uploadTenantGalleryImage(tenantId: tid, imageData: imageData)
            let dims = Self.pixelDimensionsOfJPEGData(imageData) ?? (w: 16, h: 9)
            try await firebaseService.updateTenant(tenantId: tid, updates: [
                "classicAboutImageUrl": url,
                "classicAboutImagePixelWidth": dims.w,
                "classicAboutImagePixelHeight": dims.h
            ])
            await MainActor.run {
                classicAboutImageUrl = url
                classicAboutImagePixelWidth = dims.w
                classicAboutImagePixelHeight = dims.h
                isUploadingClassicAboutImage = false
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                isUploadingClassicAboutImage = false
            }
        }
    }

    func uploadStudio12PhilosophyImage(imageData: Data) async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        await MainActor.run { isUploadingStudio12Philosophy = true; errorMessage = nil }
        do {
            let url = try await firebaseService.uploadTenantGalleryImage(tenantId: tid, imageData: imageData)
            let dims = Self.pixelDimensionsOfJPEGData(imageData) ?? (w: 16, h: 9)
            try await firebaseService.updateTenant(tenantId: tid, updates: [
                "studio12PhilosophyImageUrl": url,
                "studio12PhilosophyImagePixelWidth": dims.w,
                "studio12PhilosophyImagePixelHeight": dims.h
            ])
            await MainActor.run {
                studio12PhilosophyImageUrl = url
                studio12PhilosophyImagePixelWidth = dims.w
                studio12PhilosophyImagePixelHeight = dims.h
                isUploadingStudio12Philosophy = false
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                isUploadingStudio12Philosophy = false
            }
        }
    }

    func uploadStudio12BookCtaImage(imageData: Data) async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        await MainActor.run { isUploadingStudio12BookCta = true; errorMessage = nil }
        do {
            let url = try await firebaseService.uploadTenantGalleryImage(tenantId: tid, imageData: imageData)
            let dims = Self.pixelDimensionsOfJPEGData(imageData) ?? (w: 16, h: 9)
            try await firebaseService.updateTenant(tenantId: tid, updates: [
                "studio12BookCtaImageUrl": url,
                "studio12BookCtaImagePixelWidth": dims.w,
                "studio12BookCtaImagePixelHeight": dims.h
            ])
            await MainActor.run {
                studio12BookCtaImageUrl = url
                studio12BookCtaImagePixelWidth = dims.w
                studio12BookCtaImagePixelHeight = dims.h
                isUploadingStudio12BookCta = false
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                isUploadingStudio12BookCta = false
            }
        }
    }

    /// Parallel gallery uploads (bounded concurrency); returned URLs match `items` order.
    private func uploadGalleryBatch(tenantId: String, items: [Data], concurrency: Int = 4) async throws -> [String] {
        guard !items.isEmpty else { return [] }
        var result: [String] = []
        result.reserveCapacity(items.count)
        var i = 0
        while i < items.count {
            let upper = min(i + concurrency, items.count)
            let slice = Array(items[i..<upper])
            let base = i
            let part: [(Int, String)] = try await withThrowingTaskGroup(of: (Int, String).self) { group in
                for (offset, data) in slice.enumerated() {
                    let idx = base + offset
                    group.addTask {
                        let url = try await self.firebaseService.uploadTenantGalleryImage(tenantId: tenantId, imageData: data)
                        return (idx, url)
                    }
                }
                var acc: [(Int, String)] = []
                for try await x in group {
                    acc.append(x)
                }
                return acc.sorted { $0.0 < $1.0 }
            }
            result.append(contentsOf: part.map { $0.1 })
            i = upper
        }
        return result
    }

    func addGalleryImages(imageDataList: [Data]) async {
        guard let tid = tenantId, !imageDataList.isEmpty else { return }
        if blockIfDemoReadOnly() { return }
        await MainActor.run { isUploadingGallery = true; errorMessage = nil }
        do {
            let urls = try await uploadGalleryBatch(tenantId: tid, items: imageDataList)
            var updated = galleryImages
            updated.append(contentsOf: urls)
            try await firebaseService.updateTenant(tenantId: tid, updates: [
                "galleryImages": updated,
                "featuredWorkImages": featuredWorkImages
            ])
            await MainActor.run {
                galleryImages = updated
                isUploadingGallery = false
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                isUploadingGallery = false
            }
        }
    }

    func addGalleryImage(imageData: Data) async {
        await addGalleryImages(imageDataList: [imageData])
    }

    /// Replaces the image at `index`, or appends when uploading beyond the end. Used by Quick edit taps on `galleryImage:<n>`.
    func replaceOrAppendGalleryImage(at index: Int, imageData: Data) async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        guard index >= 0, index < 256 else {
            await MainActor.run {
                errorMessage = "That gallery slot is not available."
            }
            return
        }
        await MainActor.run { isUploadingGallery = true; errorMessage = nil }
        do {
            let urls = try await uploadGalleryBatch(tenantId: tid, items: [imageData])
            guard let newURL = urls.first else {
                await MainActor.run { isUploadingGallery = false }
                return
            }
            var updated = await MainActor.run { galleryImages }
            while updated.count < index {
                updated.append("")
            }
            if index < updated.count {
                updated[index] = newURL
            } else {
                updated.append(newURL)
            }
            try await firebaseService.updateTenant(tenantId: tid, updates: [
                "galleryImages": updated,
                "featuredWorkImages": featuredWorkImages,
            ])
            await MainActor.run {
                galleryImages = updated
                isUploadingGallery = false
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                isUploadingGallery = false
            }
        }
    }

    func removeGalleryImage(at index: Int) async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        guard index >= 0, index < galleryImages.count else { return }
        var updated = galleryImages
        updated.remove(at: index)
        do {
            try await firebaseService.updateTenant(tenantId: tid, updates: [
                "galleryImages": updated,
                "featuredWorkImages": featuredWorkImages
            ])
            await MainActor.run {
                galleryImages = updated
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    func addFeaturedWorkImages(imageDataList: [Data]) async {
        guard let tid = tenantId, !imageDataList.isEmpty else { return }
        if blockIfDemoReadOnly() { return }
        await MainActor.run { isUploadingFeaturedWork = true; errorMessage = nil }
        do {
            let urls = try await uploadGalleryBatch(tenantId: tid, items: imageDataList)
            var updated = featuredWorkImages
            updated.append(contentsOf: urls)
            try await firebaseService.updateTenant(tenantId: tid, updates: ["featuredWorkImages": updated])
            await MainActor.run {
                featuredWorkImages = updated
                isUploadingFeaturedWork = false
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                isUploadingFeaturedWork = false
            }
        }
    }

    func addFeaturedWorkImage(imageData: Data) async {
        await addFeaturedWorkImages(imageDataList: [imageData])
    }

    /// Replaces the image at `index`, or pads sparse slots when uploading out of order. Used by Quick edit taps on `featuredWork:<n>`.
    func replaceOrAppendFeaturedWorkImage(at index: Int, imageData: Data) async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        let slots = featuredWorkImageSlotCount
        guard index >= 0, index < slots else {
            await MainActor.run {
                errorMessage = "That featured slot is not available for this layout."
            }
            return
        }
        await MainActor.run { isUploadingFeaturedWork = true; errorMessage = nil }
        do {
            let urls = try await uploadGalleryBatch(tenantId: tid, items: [imageData])
            guard let newURL = urls.first else {
                await MainActor.run { isUploadingFeaturedWork = false }
                return
            }
            var updated = await MainActor.run { featuredWorkImages }
            while updated.count < index {
                updated.append("")
            }
            if index < updated.count {
                updated[index] = newURL
            } else {
                updated.append(newURL)
            }
            if updated.count > slots {
                updated = Array(updated.prefix(slots))
            }
            try await firebaseService.updateTenant(tenantId: tid, updates: ["featuredWorkImages": updated])
            await MainActor.run {
                featuredWorkImages = updated
                isUploadingFeaturedWork = false
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                isUploadingFeaturedWork = false
            }
        }
    }

    func removeFeaturedWorkImage(at index: Int) async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        guard index >= 0, index < featuredWorkImages.count else { return }
        var updated = featuredWorkImages
        updated.remove(at: index)
        do {
            try await firebaseService.updateTenant(tenantId: tid, updates: ["featuredWorkImages": updated])
            await MainActor.run {
                featuredWorkImages = updated
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    func saveFormFields() async {
        guard let tid = tenantId else { return }
        normalizeGuidedFieldSectionsIfNeeded()
        let schema = formFields.map { $0.toFirestore() }
        await saveTenantUpdates(tid, [
            "formSchema": schema,
            "bookingFormStyleId": BookingFormStyle.resolved(stored: bookingFormStyleId).rawValue,
            "guidedStepTitles": guidedStepTitles,
            "guidedStepOrder": guidedStepOrder.map(\.rawValue),
        ])
    }

    func guidedTitle(for step: GuidedFormStep) -> String {
        guidedTitle(forKey: step.rawValue)
    }

    func guidedTitle(forKey key: String) -> String {
        let custom = guidedStepTitles[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !custom.isEmpty { return custom }
        return defaultGuidedTitle(forKey: key)
    }

    func defaultGuidedTitle(forKey key: String) -> String {
        BookingTemplate.template(from: industry).defaultGuidedStepTitle(for: key)
    }

    func setGuidedTitle(_ title: String, for step: GuidedFormStep) {
        setGuidedTitle(title, forKey: step.rawValue)
    }

    func setGuidedTitle(_ title: String, forKey key: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let preset = defaultGuidedTitle(forKey: key)
        if trimmed.isEmpty || trimmed == preset {
            guidedStepTitles.removeValue(forKey: key)
        } else {
            guidedStepTitles[key] = trimmed
        }
    }

    func moveGuidedStep(from index: Int, direction: Int) {
        let target = index + direction
        guard guidedStepOrder.indices.contains(index), guidedStepOrder.indices.contains(target) else { return }
        guidedStepOrder.swapAt(index, target)
    }

    static func parseGuidedStepTitles(_ raw: [String: Any]?) -> [String: String] {
        guard let raw else { return [:] }
        var titles: [String: String] = [:]
        for step in GuidedWizardStepKey.allCases {
            if let value = raw[step.rawValue] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { titles[step.rawValue] = trimmed }
            }
        }
        return titles
    }

    func saveBookingFormStyle() async {
        guard let tid = tenantId else { return }
        await saveTenantUpdates(tid, [
            "bookingFormStyleId": BookingFormStyle.resolved(stored: bookingFormStyleId).rawValue,
        ])
    }

    func saveContact() async {
        guard let tid = tenantId else { return }
        normalizeServiceCityTitleCase()
        composeServiceAreaForPersistence()
        let updates: [String: Any] = [
            "contactPhone": contactPhone,
            "contactEmail": contactEmail,
            "serviceArea": serviceArea,
            "showContactOnPage": showContactOnPage
        ].merging(contactAddressFirestoreUpdates()) { _, new in new }
        await saveTenantUpdates(tid, updates)
    }

    private func saveTenantUpdates(
        _ tid: String,
        _ updates: [String: Any],
        invalidatePreview: Bool = true
    ) async {
        if blockIfDemoReadOnly() { return }
        await MainActor.run { errorMessage = nil; saveSuccess = false }
        do {
            try await firebaseService.updateTenant(tenantId: tid, updates: updates)
            if let logo = updates["logoUrl"] as? String {
                NotificationCenter.default.post(
                    name: .tenantLogoDidChange,
                    object: nil,
                    userInfo: ["logoUrl": logo]
                )
            }
            await MainActor.run {
                if invalidatePreview {
                    invalidateWebPreview()
                }
                saveSuccess = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    saveSuccess = false
                }
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    func addService(
        name: String,
        durationMinutes: Int?,
        description: String? = nil,
        startingPrice: Double? = nil,
        itinerary: [CharterItineraryStep]? = nil,
        boatIds: [String]? = nil
    ) async {
        guard let tid = tenantId else { return }
        await MainActor.run { errorMessage = nil }
        let nextOrder = (services.map(\.sortOrder).max() ?? -1) + 1
        do {
            _ = try await firebaseService.createTenantService(
                tenantId: tid,
                name: name,
                durationMinutes: durationMinutes,
                description: description,
                sortOrder: nextOrder,
                startingPrice: startingPrice,
                itinerary: itinerary,
                boatIds: boatIds
            )
            await loadData()
            await MainActor.run { invalidateWebPreview() }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    @discardableResult
    func updateService(
        serviceId: String,
        name: String,
        description: String?,
        durationMinutes: Int?,
        startingPrice: Double?,
        itinerary: [CharterItineraryStep]? = nil,
        boatIds: [String]? = nil
    ) async -> Bool {
        guard let tid = tenantId else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        await MainActor.run { isSavingBladeServices = true; errorMessage = nil }
        do {
            let slug = firebaseService.slug(from: trimmed)
            let updates = firebaseService.tenantServiceDisplayUpdates(
                name: trimmed,
                slug: slug,
                durationMinutes: durationMinutes,
                description: description,
                startingPrice: startingPrice,
                itinerary: itinerary,
                boatIds: boatIds
            )
            try await firebaseService.updateTenantService(tenantId: tid, serviceId: serviceId, updates: updates)
            let descStored = description?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalDesc: String? = (descStored?.isEmpty == false) ? descStored : nil
            let finalPrice: Double? = {
                guard let p = startingPrice, p > 0 else { return nil }
                return p
            }()
            await MainActor.run {
                if let idx = services.firstIndex(where: { $0.id == serviceId }) {
                    var s = services[idx]
                    s.name = trimmed
                    s.slug = slug
                    s.durationMinutes = durationMinutes
                    s.description = finalDesc
                    s.price = finalPrice
                    if let itinerary {
                        s.itinerary = itinerary.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        s.hasConfiguredItinerary = true
                    }
                    if let boatIds { s.boatIds = boatIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
                    services[idx] = s
                }
                isSavingBladeServices = false
                invalidateWebPreview()
                saveSuccess = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    saveSuccess = false
                }
            }
            return true
        } catch {
            await MainActor.run {
                isSavingBladeServices = false
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    func updateServiceItinerary(
        serviceId: String,
        itinerary: [CharterItineraryStep]
    ) async -> Bool {
        guard let tid = tenantId else { return false }
        await MainActor.run { isSavingBladeServices = true; errorMessage = nil }
        do {
            let cleaned = itinerary.filter {
                !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            try await firebaseService.updateTenantServiceItinerary(
                tenantId: tid,
                serviceId: serviceId,
                itinerary: cleaned
            )
            await MainActor.run {
                if let index = services.firstIndex(where: { $0.id == serviceId }) {
                    services[index].itinerary = cleaned
                    services[index].hasConfiguredItinerary = true
                }
                isSavingBladeServices = false
                invalidateWebPreview()
            }
            return true
        } catch {
            await MainActor.run {
                isSavingBladeServices = false
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    @discardableResult
    func uploadTenantServiceImage(serviceId: String, imageData: Data) async -> Bool {
        guard let tid = tenantId else { return false }
        if blockIfDemoReadOnly() { return false }
        await MainActor.run { isSavingBladeServices = true; errorMessage = nil }
        do {
            let url = try await firebaseService.uploadTenantServiceImage(
                tenantId: tid,
                serviceId: serviceId,
                imageData: imageData
            )
            try await firebaseService.updateTenantService(
                tenantId: tid,
                serviceId: serviceId,
                updates: ["imageUrl": url]
            )
            await MainActor.run {
                if let index = services.firstIndex(where: { $0.id == serviceId }) {
                    services[index].imageUrl = url
                }
                isSavingBladeServices = false
                invalidateWebPreview()
            }
            return true
        } catch {
            await MainActor.run {
                isSavingBladeServices = false
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    func moveService(from index: Int, direction: Int) async {
        let j = index + direction
        guard services.indices.contains(index), services.indices.contains(j) else { return }
        await MainActor.run { services.swapAt(index, j) }
        await persistServiceSortOrders()
    }

    private func persistServiceSortOrders() async {
        guard let tid = tenantId else { return }
        await MainActor.run { isSavingBladeServices = true; errorMessage = nil }
        do {
            for (i, svc) in services.enumerated() {
                try await firebaseService.updateTenantService(
                    tenantId: tid,
                    serviceId: svc.id,
                    updates: ["sortOrder": i]
                )
            }
            await MainActor.run {
                services = services.enumerated().map { i, s in
                    var t = s
                    t.sortOrder = i
                    return t
                }
                isSavingBladeServices = false
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run {
                isSavingBladeServices = false
                errorMessage = error.localizedDescription
            }
            await loadData()
        }
    }

    func deleteService(_ service: TenantService) async {
        guard let tid = tenantId else { return }
        await MainActor.run { errorMessage = nil }
        do {
            try await firebaseService.deleteTenantService(tenantId: tid, serviceId: service.id)
            await MainActor.run {
                services.removeAll { $0.id == service.id }
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    /// Replaces all tenant services with four industry starter services (Blade, Studio 12, and Classic home use the same list).
    func applyBladeStarterServices(isDemoMode: Bool = false) async {
        guard let tid = tenantId else { return }
        let fam = WebTheme(rawValue: webThemeId)?.family ?? .classic
        guard fam == .blade || fam == .studio12 || fam == .classic else { return }
        let rawIndustry = industry?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let tmpl = BookingTemplate(rawValue: rawIndustry) ?? .custom
        await MainActor.run {
            isApplyingBladeStarters = true
            errorMessage = nil
            saveSuccess = false
        }
        do {
            let existing = try await firebaseService.fetchTenantServices(tenantId: tid)
            for svc in existing {
                try await firebaseService.deleteTenantService(tenantId: tid, serviceId: svc.id)
            }
            for (index, item) in tmpl.bladeStarterServices.enumerated() {
                _ = try await firebaseService.createTenantService(
                    tenantId: tid,
                    name: item.name,
                    durationMinutes: item.durationMinutes,
                    description: item.description,
                    sortOrder: index
                )
            }
            await loadData(isDemoMode: isDemoMode)
            await MainActor.run {
                isApplyingBladeStarters = false
                invalidateWebPreview()
                saveSuccess = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    saveSuccess = false
                }
            }
        } catch {
            await MainActor.run {
                isApplyingBladeStarters = false
                errorMessage = error.localizedDescription
            }
        }
    }

    func addFormField() {
        formFields.append(FormField(key: "field_\(formFields.count + 1)", label: "New field", type: .text, required: false))
    }

    func addFormField(to step: GuidedFormStep) {
        let field = FormField(
            key: "field_\(formFields.count + 1)",
            label: "New field",
            type: .text,
            required: step != .project
        )
        var service = formFields.filter { $0.guidedStep == .service }
        var project = formFields.filter { $0.guidedStep == .project }
        var contact = formFields.filter { $0.guidedStep == .contact }
        switch step {
        case .service: service.append(field)
        case .project: project.append(field)
        case .contact: contact.append(field)
        }
        formFields = service + project + contact
    }

    func formFields(for step: GuidedFormStep) -> [FormField] {
        let fields = formFields.filter { $0.guidedStep == step }
        if step == .contact {
            return fields.sorted {
                GuidedFormStep.contactSortOrder(for: $0.key) < GuidedFormStep.contactSortOrder(for: $1.key)
            }
        }
        return fields
    }

    func applyGuidedStepOrder(_ orderedStepFields: [FormField], for step: GuidedFormStep) {
        var service = formFields.filter { $0.guidedStep == .service }
        var project = formFields.filter { $0.guidedStep == .project }
        var contact = formFields.filter { $0.guidedStep == .contact }
        switch step {
        case .service: service = orderedStepFields
        case .project: project = orderedStepFields
        case .contact: contact = orderedStepFields
        }
        formFields = service + project + contact
    }

    func normalizeGuidedFieldSectionsIfNeeded() {
        guard BookingFormStyle.resolved(stored: bookingFormStyleId) == .guided else { return }
        formFields = formFields(for: .service) + formFields(for: .project) + formFields(for: .contact)
    }

    func removeFormField(_ field: FormField) {
        formFields.removeAll { $0.id == field.id }
    }

    func updateFormField(_ updatedField: FormField) {
        guard let index = formFields.firstIndex(where: { $0.id == updatedField.id }) else { return }
        formFields[index] = updatedField
    }

    func moveFormFields(from source: IndexSet, to destination: Int) {
        formFields.move(fromOffsets: source, toOffset: destination)
    }



    var activeTemplateFamily: TemplateFamily {
        WebTheme(rawValue: webThemeId)?.family ?? .classic
    }

    /// Blade and Studio 12 render `reviews` on the home page.
    var showsSiteReviewsEditor: Bool {
        let fam = activeTemplateFamily
        return fam == .blade || fam == .studio12
    }

    /// Resolved page Open (hamburger) icon color for Quick Edit.
    var resolvedSidebarOpenIconColorHex: String {
        let home = sidebarIconColorHome.trimmingCharacters(in: .whitespacesAndNewlines)
        if home.hasPrefix("#") { return WebColorPalettes.normalizeHex(home) }
        let booking = sidebarIconColorBooking.trimmingCharacters(in: .whitespacesAndNewlines)
        if booking.hasPrefix("#") { return WebColorPalettes.normalizeHex(booking) }
        return WebColorPalettes.normalizeHex(primaryColorHex)
    }

    /// Resolved drawer Close icon color (explicit override or contrast on sidebar background).
    var resolvedSidebarCloseIconColorHex: String {
        let stored = sidebarCloseIconColorHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if stored.hasPrefix("#") { return WebColorPalettes.normalizeHex(stored) }
        return Self.contrastingInkHex(on: sidebarBackgroundColorHex)
    }

    /// Resolved drawer text color (explicit override or contrast on sidebar background).
    var resolvedSidebarTextColorHex: String {
        let stored = sidebarTextColorHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if stored.hasPrefix("#") { return WebColorPalettes.normalizeHex(stored) }
        return Self.contrastingInkHex(on: sidebarBackgroundColorHex)
    }

    static func contrastingInkHex(on backgroundHex: String) -> String {
        let c = Color(hex: backgroundHex)
        guard let comps = UIColor(c).cgColor.components, comps.count >= 3 else { return "#FFFFFF" }
        let lum = 0.299 * comps[0] + 0.587 * comps[1] + 0.114 * comps[2]
        return lum > 0.58 ? "#1A1A1A" : "#F7F5F0"
    }

    /// Persists color fields touched from preview quick-edit chrome.
    /// Skips WKWebView reload by default — preview already has live CSS patches.
    func savePreviewQuickEditColors(invalidatePreview: Bool = false) async -> Bool {
        guard let tid = tenantId else { return false }
        await MainActor.run { errorMessage = nil }
        var updates = WebColorPalettes.firestoreUpdates(paletteId: webColorPaletteId, tokens: currentColorTokens())
        updates["sidebarBackgroundColor"] = sidebarBackgroundColorHex
        updates["sidebarTextColor"] = sidebarTextColorHex
        updates["sidebarCloseIconColor"] = sidebarCloseIconColorHex
        updates["sidebarIconColorHome"] = sidebarIconColorHome
        updates["sidebarIconColorBooking"] = sidebarIconColorBooking
        await saveTenantUpdates(tid, updates, invalidatePreview: invalidatePreview)
        return await MainActor.run { errorMessage == nil }
    }

    func applyColorTokensLocally(_ tokens: WebColorPaletteTokens) {
        backgroundColorHex = tokens.backgroundColor
        cardSurfaceColorHex = tokens.cardSurfaceColor
        textColorHex = tokens.textColor
        primaryColorHex = tokens.primaryColor
        primaryColorHoverHex = tokens.primaryColorHover
        accentTextColorHex = tokens.accentTextColor
        // Palette / accent chips reset drawer to match default CTA fill.
        sidebarBackgroundColorHex = tokens.primaryColor
        sidebarTextColorHex = ""
        sidebarCloseIconColorHex = ""
        sidebarIconColorHome = ""
        sidebarIconColorBooking = ""
        featuredWorkBackgroundColorHex = tokens.featuredWorkBackgroundColor
        featuredWorkTextColorHex = tokens.featuredWorkTextColor
        bookingFormCardBackgroundColorHex = tokens.bookingFormCardBackgroundColor
        galleryPageBackgroundColorHex = tokens.galleryPageBackgroundColor
        galleryPageTextColorHex = tokens.galleryPageTextColor
        aboutSectionBackgroundColorHex = tokens.aboutSectionBackgroundColor
        aboutSectionTextColorHex = tokens.aboutSectionTextColor
        syncPreviewHeroSlotColorFromTokens()
        syncTattooSectionThemeFromFeaturedIfNeeded()
    }

    func syncPreviewHeroSlotColorFromTokens() {
        previewHeroSlotColorHex = DesignViewModel.mixedHeroSlotHex(
            background: backgroundColorHex,
            accent: primaryColorHex
        )
    }

    /// Approximates web `tenantHeroPlaceholderSlotStyle` mix for the hero empty slot.
    static func mixedHeroSlotHex(background: String, accent: String) -> String {
        let bg = Color(hex: background)
        let ac = Color(hex: accent)
        guard let bgC = UIColor(bg).cgColor.components,
              let acC = UIColor(ac).cgColor.components else { return background }
        let br = bgC.count >= 3 ? bgC[0] : 0
        let bgG = bgC.count >= 3 ? bgC[1] : 0
        let bb = bgC.count >= 3 ? bgC[2] : 0
        let ar = acC.count >= 3 ? acC[0] : 0
        let ag = acC.count >= 3 ? acC[1] : 0
        let ab = acC.count >= 3 ? acC[2] : 0
        let lum = (0.299 * ar + 0.587 * ag + 0.114 * ab)
        let baseR = lum > 0.62 ? br : (bgC.count >= 3 ? bgC[0] : br)
        let baseG = lum > 0.62 ? bgG : (bgC.count >= 3 ? bgC[1] : bgG)
        let baseB = lum > 0.62 ? bb : (bgC.count >= 3 ? bgC[2] : bb)
        let mixA: CGFloat = 0.48
        let mixB: CGFloat = 0.52
        func clamp(_ v: CGFloat) -> CGFloat { min(1, max(0, v)) }
        return String(
            format: "#%02X%02X%02X",
            Int(clamp(ar * mixA + baseR * mixB) * 255),
            Int(clamp(ag * mixA + baseG * mixB) * 255),
            Int(clamp(ab * mixA + baseB * mixB) * 255)
        )
    }

    /// Full tenant color+theme snapshot for WKUserScript injection (in-app preview).
    /// The page reads this at document-start so it never waits on publicSites sync.
    func previewTenantOverrideJSON() -> String {
        let tokens = currentColorTokens()
        var dict: [String: Any] = [
            "webThemeId": webThemeId,
            "resolvedWebThemeId": webThemeId,
            "backgroundColor": tokens.backgroundColor,
            "textColor": tokens.textColor,
            "cardSurfaceColor": tokens.cardSurfaceColor,
            "primaryColor": tokens.primaryColor,
            "primaryColorHover": tokens.primaryColorHover,
            "accentTextColor": tokens.accentTextColor,
            "featuredWorkBackgroundColor": tokens.featuredWorkBackgroundColor,
            "featuredWorkTextColor": tokens.featuredWorkTextColor,
            "galleryPageBackgroundColor": tokens.galleryPageBackgroundColor,
            "galleryPageTextColor": tokens.galleryPageTextColor,
            "aboutSectionBackgroundColor": tokens.aboutSectionBackgroundColor,
            "aboutSectionTextColor": tokens.aboutSectionTextColor,
            "sidebarBackgroundColor": sidebarBackgroundColorHex,
            "sidebarTextColor": sidebarTextColorHex,
            "sidebarCloseIconColor": sidebarCloseIconColorHex,
            "sidebarIconColorHome": sidebarIconColorHome,
            "sidebarIconColorBooking": sidebarIconColorBooking,
            "webSurfaceColors": webSurfaceColors,
            "webSurfaceGradients": webSurfaceGradients,
            "webButtonColors": webButtonColors,
            "webTextColors": webTextColors,
            "webTextFontSizes": webTextFontSizes,
        ]
        if !previewHeroSlotColorHex.isEmpty {
            dict["heroSlotBg"] = previewHeroSlotColorHex
        }
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let json = String(data: data, encoding: .utf8) else { return "{}" }
        return json
    }

    func previewColorPatchPayload(heroSlotOverride: String? = nil) -> [String: String] {
        let tokens = currentColorTokens()
        var payload: [String: String] = [
            "webThemeId": webThemeId,
            "resolvedWebThemeId": webThemeId,
            "subscriptionPlan": subscriptionPlan.rawValue,
            "industry": industry ?? "",
            "backgroundColor": tokens.backgroundColor,
            "textColor": tokens.textColor,
            "cardSurfaceColor": tokens.cardSurfaceColor,
            "primaryColor": tokens.primaryColor,
            "primaryColorHover": tokens.primaryColorHover,
            "accentTextColor": tokens.accentTextColor,
            "featuredWorkBackgroundColor": tokens.featuredWorkBackgroundColor,
            "featuredWorkTextColor": tokens.featuredWorkTextColor,
            "galleryPageBackgroundColor": tokens.galleryPageBackgroundColor,
            "galleryPageTextColor": tokens.galleryPageTextColor,
            "aboutSectionBackgroundColor": tokens.aboutSectionBackgroundColor,
            "aboutSectionTextColor": tokens.aboutSectionTextColor,
            "sidebarBackgroundColor": sidebarBackgroundColorHex,
            "sidebarTextColor": sidebarTextColorHex,
            "sidebarCloseIconColor": sidebarCloseIconColorHex,
            "sidebarIconColorHome": sidebarIconColorHome,
        ]
        let heroSlot = heroSlotOverride ?? previewHeroSlotColorHex
        if !heroSlot.isEmpty {
            payload["heroSlotBg"] = heroSlot
        }
        return payload
    }

    func currentColorTokens() -> WebColorPaletteTokens {
        let basePalette = WebColorPalettes.palette(family: activeTemplateFamily, id: webColorPaletteId)
        var strip = basePalette?.tokens.stripColors ?? [
            backgroundColorHex, cardSurfaceColorHex, primaryColorHex,
        ]
        if strip.count >= 3 { strip[2] = primaryColorHex }
        return WebColorPaletteTokens(
            backgroundColor: backgroundColorHex,
            cardSurfaceColor: cardSurfaceColorHex,
            textColor: textColorHex,
            primaryColor: primaryColorHex,
            primaryColorHover: primaryColorHoverHex,
            accentTextColor: accentTextColorHex,
            featuredWorkBackgroundColor: featuredWorkBackgroundColorHex,
            featuredWorkTextColor: featuredWorkTextColorHex,
            bookingFormCardBackgroundColor: bookingFormCardBackgroundColorHex,
            galleryPageBackgroundColor: galleryPageBackgroundColorHex,
            galleryPageTextColor: galleryPageTextColorHex,
            aboutSectionBackgroundColor: aboutSectionBackgroundColorHex,
            aboutSectionTextColor: aboutSectionTextColorHex,
            stripColors: strip
        )
    }

    /// Swaps accent on dark templates; applies full v3 palette on Classic / Luxe / Studio 12 when applicable.
    func applyWebColorAccent(_ accent: WebColorAccentOption) async {
        guard let tid = tenantId else { return }
        guard WebColorPalettes.usesAccentPicker(family: activeTemplateFamily) else { return }
        let baseId = webColorPaletteId
        let tokens: WebColorPaletteTokens
        if WebColorPalettes.appliesFullPaletteForAccent(family: activeTemplateFamily, accentId: accent.id),
           let full = WebColorPalettes.palette(family: activeTemplateFamily, id: accent.id) {
            tokens = full.tokens
        } else {
            tokens = WebColorPalettes.tokensReplacingAccent(currentColorTokens(), accent: accent)
        }
        await MainActor.run {
            errorMessage = nil
            applyColorTokensLocally(tokens)
            webButtonColors = [:]
            webSurfaceColors = [:]
            webTextColors = [:]
            webTextFontSizes = [:]
            bumpWebPreviewColorPatch()
        }
        var updates = WebColorPalettes.firestoreUpdates(paletteId: baseId, tokens: tokens)
        updates["webTextColors"] = [String: String]()
        updates["webButtonColors"] = [String: String]()
        updates["webSurfaceColors"] = [String: String]()
        updates["webTextFontSizes"] = [String: String]()
        updates["sidebarBackgroundColor"] = tokens.primaryColor
        updates["sidebarTextColor"] = ""
        updates["sidebarCloseIconColor"] = ""
        updates["sidebarIconColorHome"] = ""
        updates["sidebarIconColorBooking"] = ""
        await saveTenantUpdates(tid, updates)
    }

    /// Applies a curated palette for the current template family and persists tenant colors.
    func applyWebColorPalette(_ palette: WebColorPalette) async {
        guard let tid = tenantId else { return }
        guard palette.family == activeTemplateFamily else {
            await MainActor.run {
                errorMessage = "This palette doesn’t match your active template."
            }
            return
        }
        await MainActor.run {
            errorMessage = nil
            webColorPaletteId = palette.id
            applyColorTokensLocally(palette.tokens)
            webButtonColors = [:]
            webSurfaceColors = [:]
            webTextColors = [:]
            webTextFontSizes = [:]
            bumpWebPreviewColorPatch()
        }
        var updates = WebColorPalettes.firestoreUpdates(paletteId: palette.id, tokens: palette.tokens)
        updates["webTextColors"] = [String: String]()
        updates["webButtonColors"] = [String: String]()
        updates["webSurfaceColors"] = [String: String]()
        updates["webTextFontSizes"] = [String: String]()
        updates["sidebarBackgroundColor"] = palette.tokens.primaryColor
        updates["sidebarTextColor"] = ""
        updates["sidebarCloseIconColor"] = ""
        updates["sidebarIconColorHome"] = ""
        updates["sidebarIconColorBooking"] = ""
        await saveTenantUpdates(
            tid,
            updates,
            invalidatePreview: false
        )
    }

    /// Applies a **web layout** only. Business type stays in Settings (`industry` unchanged).
    func applyWebTheme(_ theme: WebTheme) async {
        guard let tid = tenantId else { return }
        let industryMatches = industry != nil && theme.bookingIndustry.rawValue == industry
        let charterOk = theme == .charterV1 && (industry == BookingTemplate.charters.rawValue)
        guard theme.isUniversal || industryMatches || charterOk else {
            await MainActor.run { errorMessage = "This layout doesn’t match your business type. Change it in Settings if needed." }
            return
        }
        let began = await MainActor.run { () -> Bool in
            if isApplyingWebTheme { return false }
            isApplyingWebTheme = true
            errorMessage = nil
            return true
        }
        guard began else { return }
        let family = theme.family
        let defaultPalette = WebColorPalettes.defaultPalette(for: family)
        var updates: [String: Any] = [
            "webThemeId": theme.rawValue,
            "resolvedWebThemeId": theme.rawValue,
        ]
        for (key, value) in WebColorPalettes.firestoreUpdates(paletteId: defaultPalette.id, tokens: defaultPalette.tokens) {
            updates[key] = value
        }
        updates["webTextColors"] = [String: String]()
        updates["webButtonColors"] = [String: String]()
        updates["webSurfaceColors"] = [String: String]()
        updates["webTextFontSizes"] = [String: String]()
        // A new template starts on its own layouts too (header, hero, gallery... and alignment).
        updates["webSectionLayouts"] = [String: String]()
        updates["sidebarBackgroundColor"] = defaultPalette.tokens.primaryColor
        updates["sidebarTextColor"] = ""
        updates["sidebarCloseIconColor"] = ""
        updates["sidebarIconColorHome"] = ""
        updates["sidebarIconColorBooking"] = ""
        do {
            try await firebaseService.updateTenant(tenantId: tid, updates: updates)
            await MainActor.run {
                webThemeId = theme.rawValue
                webColorPaletteId = defaultPalette.id
                applyColorTokensLocally(defaultPalette.tokens)
                webButtonColors = [:]
                webSurfaceColors = [:]
                webTextColors = [:]
                webTextFontSizes = [:]
                webSectionLayouts = [:]
                holdPreviewColorPatchOnReload = true
                invalidateWebPreview()
                saveSuccess = true
            }
            Task { @MainActor in try? await Task.sleep(nanoseconds: 2_000_000_000); saveSuccess = false }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
        try? await Task.sleep(nanoseconds: 400_000_000)
        await MainActor.run { isApplyingWebTheme = false }
    }

    // MARK: - Shop / Products
    /// Persists public page visibility (nav + direct URLs).
    func savePublicPageVisibility() async {
        guard let tid = tenantId else { return }
        await saveTenantUpdates(tid, [
            "showGalleryPage": showGalleryPage,
            "showBookPage": showBookPage,
            "showAboutPage": showAboutPage,
            "showChartersPage": showChartersPage,
            "showHowItWorksPage": showHowItWorksPage,
            "showTeamPage": showTeamPage,
            "showMeetTheTeamOnHome": showMeetTheTeamOnHome,
            "shopEnabled": shopEnabled
        ])
    }

    func saveShopEnabled() async {
        await savePublicPageVisibility()
    }

    /// Pickup / shipping toggles, optional drop-off spot, and default parcel.
    func saveShopShippingSettings() async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        var dropOff: [String: Any] = [:]
        let name = shopDropOffName.trimmingCharacters(in: .whitespacesAndNewlines)
        let street = shopDropOffStreet.trimmingCharacters(in: .whitespacesAndNewlines)
        let city = shopDropOffCity.trimmingCharacters(in: .whitespacesAndNewlines)
        let state = shopDropOffState.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let zip = shopDropOffZip.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { dropOff["name"] = name }
        if !street.isEmpty { dropOff["street1"] = street }
        if !city.isEmpty { dropOff["city"] = city }
        if !state.isEmpty { dropOff["state"] = state }
        if !zip.isEmpty { dropOff["zip"] = zip }

        var parcel: [String: Any] = [:]
        if let w = Double(shopDefaultWeightOz.trimmingCharacters(in: .whitespaces)), w > 0 {
            parcel["weightOz"] = w
        }
        if let l = Double(shopDefaultLengthIn.trimmingCharacters(in: .whitespaces)), l > 0 {
            parcel["lengthIn"] = l
        }
        if let w = Double(shopDefaultWidthIn.trimmingCharacters(in: .whitespaces)), w > 0 {
            parcel["widthIn"] = w
        }
        if let h = Double(shopDefaultHeightIn.trimmingCharacters(in: .whitespaces)), h > 0 {
            parcel["heightIn"] = h
        }

        var updates: [String: Any] = [
            "shopPickupEnabled": shopPickupEnabled,
            "shopShowPickupAddressOnCheckout": shopShowPickupAddressOnCheckout,
            "shopShippingEnabled": shopShippingEnabled,
            // Quotes always use business contact address — clear legacy custom origin.
            "shopShipFrom": FieldValue.delete(),
        ]
        if dropOff.isEmpty {
            updates["shopDropOffLocation"] = FieldValue.delete()
        } else {
            updates["shopDropOffLocation"] = dropOff
        }
        if parcel.isEmpty {
            updates["shopDefaultParcel"] = FieldValue.delete()
        } else {
            updates["shopDefaultParcel"] = parcel
        }
        await saveTenantUpdates(tid, updates)
    }

    /// Address string used to search nearby carrier drop-off spots.
    var shopShippingSearchAddressLine: String {
        let street = contactAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let suite = contactAddressSuite.trimmingCharacters(in: .whitespacesAndNewlines)
        let area = serviceArea.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if !street.isEmpty {
            parts.append(suite.isEmpty ? street : "\(street), \(suite)")
        }
        if !area.isEmpty { parts.append(area) }
        return parts.joined(separator: ", ")
    }

    var shopShippingQuoteOriginSummary: String {
        let line = shopShippingSearchAddressLine
        if line.isEmpty {
            return "Add your business address under Design → Contact so we can quote shipping from your studio ZIP."
        }
        return line
    }

    func applyShopDropOff(_ spot: ShopDropOffSpot) {
        shopDropOffName = spot.name
        shopDropOffStreet = spot.street
        shopDropOffCity = spot.city
        shopDropOffState = spot.state
        shopDropOffZip = spot.zip
    }

    func clearShopDropOff() {
        shopDropOffName = ""
        shopDropOffStreet = ""
        shopDropOffCity = ""
        shopDropOffState = ""
        shopDropOffZip = ""
    }

    var hasShopDropOffSelected: Bool {
        !shopDropOffName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !shopDropOffStreet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var shopDropOffSummary: String {
        var lines: [String] = []
        let name = shopDropOffName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { lines.append(name) }
        let street = shopDropOffStreet.trimmingCharacters(in: .whitespacesAndNewlines)
        if !street.isEmpty { lines.append(street) }
        let city = shopDropOffCity.trimmingCharacters(in: .whitespacesAndNewlines)
        let state = shopDropOffState.trimmingCharacters(in: .whitespacesAndNewlines)
        let zip = shopDropOffZip.trimmingCharacters(in: .whitespacesAndNewlines)
        let cityLine = [city, [state, zip].filter { !$0.isEmpty }.joined(separator: " ")]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        if !cityLine.isEmpty { lines.append(cityLine) }
        return lines.joined(separator: "\n")
    }

    /// Persists team page visibility toggles and per-member roster fields.
    func saveTeamPageSettings() async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        await saveTenantUpdates(tid, [
            "showTeamPage": showTeamPage,
            "showMeetTheTeamOnHome": showMeetTheTeamOnHome,
        ])
        await saveTeamMemberVisibility()
        await MainActor.run { invalidateWebPreview() }
    }

    func uploadTeamMemberProfilePhoto(memberUid: String, imageData: Data) async -> String? {
        guard let tid = tenantId else { return nil }
        if blockIfDemoReadOnly() { return nil }
        await MainActor.run {
            uploadingTeamMemberPhotoUid = memberUid
            errorMessage = nil
        }
        do {
            let url = try await firebaseService.uploadTeamMemberProfilePhoto(
                tenantId: tid,
                memberUid: memberUid,
                imageData: imageData
            )
            await MainActor.run {
                if let idx = teamMemberVisibility.firstIndex(where: { $0.uid == memberUid }) {
                    teamMemberVisibility[idx].profilePhotoUrl = url
                }
            }
            _ = try await functions.httpsCallable("updateTenantMember").call([
                "memberUid": memberUid,
                "profilePhotoUrl": url,
            ])
            await MainActor.run {
                uploadingTeamMemberPhotoUid = nil
                invalidateWebPreview()
            }
            return url
        } catch {
            await MainActor.run {
                uploadingTeamMemberPhotoUid = nil
                errorMessage = error.localizedDescription
            }
            return nil
        }
    }

    private func loadTeamMemberVisibility(ownerUid: String?) async {
        do {
            let result = try await functions.httpsCallable("listTenantMembers").call([:])
            let data = result.data as? [String: Any]
            let raw = data?["members"] as? [[String: Any]]
            let members = TenantSessionStore.parseTeamMembers(raw, ownerUid: ownerUid)
            await MainActor.run {
                teamMemberVisibility = members.map(TeamMemberVisibilityDraft.init(member:))
            }
        } catch {
            await MainActor.run {
                teamMemberVisibility = []
                errorMessage = error.localizedDescription
            }
        }
    }

    private func saveTeamMemberVisibility() async {
        for member in teamMemberVisibility {
            let payload: [String: Any] = [
                "memberUid": member.uid,
                "showOnTeamPage": member.showOnTeamPage,
                "showOnTeamHome": member.showOnTeamHome,
                "isBookable": member.isBookable,
                "providerAboutText": member.providerAboutText.trimmingCharacters(in: .whitespacesAndNewlines),
                "profilePhotoUrl": member.profilePhotoUrl.trimmingCharacters(in: .whitespacesAndNewlines),
                "memberSettings": [
                    "canEditPortfolio": member.canEditPortfolio,
                    "canEditPublicBio": member.canEditPublicBio,
                ],
            ]
            do {
                _ = try await functions.httpsCallable("updateTenantMember").call(payload)
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
                return
            }
        }
    }

    func addProduct(
        name: String,
        category: String,
        description: String,
        price: Double,
        salePrice: Double?,
        imageData: Data?,
        isActive: Bool,
        weightOz: Double? = nil,
        lengthIn: Double? = nil,
        widthIn: Double? = nil,
        heightIn: Double? = nil
    ) async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        await MainActor.run { isUploadingProduct = true }
        do {
            var imageUrl = ""
            if let data = imageData {
                imageUrl = try await firebaseService.uploadProductImage(tenantId: tid, imageData: data)
            }
            let docId = try await firebaseService.createTenantProduct(
                tenantId: tid,
                name: name,
                category: category,
                description: description,
                price: price,
                salePrice: salePrice,
                imageUrl: imageUrl,
                isActive: isActive,
                weightOz: weightOz,
                lengthIn: lengthIn,
                widthIn: widthIn,
                heightIn: heightIn,
                sortOrder: products.count
            )
            let descTrim = description.trimmingCharacters(in: .whitespacesAndNewlines)
            let product = Product(
                id: docId,
                name: name,
                category: category,
                description: descTrim,
                price: price,
                salePrice: salePrice,
                imageUrl: imageUrl,
                isActive: isActive,
                weightOz: weightOz,
                lengthIn: lengthIn,
                widthIn: widthIn,
                heightIn: heightIn,
                sortOrder: products.count
            )
            await MainActor.run { products.append(product); isUploadingProduct = false; invalidateWebPreview() }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription; isUploadingProduct = false }
        }
    }

    func updateProduct(
        _ product: Product,
        name: String,
        category: String,
        description: String,
        price: Double,
        salePrice: Double?,
        imageData: Data?,
        isActive: Bool,
        weightOz: Double? = nil,
        lengthIn: Double? = nil,
        widthIn: Double? = nil,
        heightIn: Double? = nil
    ) async {
        guard let tid = tenantId else { return }
        if blockIfDemoReadOnly() { return }
        await MainActor.run { isUploadingProduct = true }
        do {
            var imageUrl: String? = nil
            if let data = imageData {
                imageUrl = try await firebaseService.uploadProductImage(tenantId: tid, imageData: data)
            }
            try await firebaseService.updateTenantProduct(
                tenantId: tid,
                productId: product.id,
                name: name,
                category: category,
                description: description,
                price: price,
                salePrice: salePrice,
                imageUrl: imageUrl,
                isActive: isActive,
                weightOz: weightOz,
                lengthIn: lengthIn,
                widthIn: widthIn,
                heightIn: heightIn
            )
            let descTrim = description.trimmingCharacters(in: .whitespacesAndNewlines)
            let updated = Product(
                id: product.id,
                name: name,
                category: category,
                description: descTrim,
                price: price,
                salePrice: salePrice,
                imageUrl: imageUrl ?? product.imageUrl,
                isActive: isActive,
                weightOz: weightOz,
                lengthIn: lengthIn,
                widthIn: widthIn,
                heightIn: heightIn,
                sortOrder: product.sortOrder
            )
            await MainActor.run {
                if let idx = products.firstIndex(where: { $0.id == product.id }) {
                    products[idx] = updated
                }
                isUploadingProduct = false
                invalidateWebPreview()
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription; isUploadingProduct = false }
        }
    }

    /// Moves a product up or down in the shop and saves the order.
    func moveProduct(_ product: Product, by step: Int) async {
        guard let tid = tenantId, !blockIfDemoReadOnly() else { return }
        guard let from = products.firstIndex(where: { $0.id == product.id }) else { return }
        let to = from + step
        guard products.indices.contains(to) else { return }
        var list = products
        list.insert(list.remove(at: from), at: to)
        for i in list.indices { list[i].sortOrder = i }
        let saved = list
        await MainActor.run { products = saved }
        do {
            try await firebaseService.setProductOrder(tenantId: tid, orderedIds: saved.map(\.id))
            await MainActor.run { invalidateWebPreview() }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    func deleteProduct(_ product: Product) async {
        guard let tid = tenantId else { return }
        do {
            try await firebaseService.deleteTenantProduct(tenantId: tid, productId: product.id)
            await MainActor.run { products.removeAll { $0.id == product.id }; invalidateWebPreview() }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    var shopOrdersRevenueCents: Int {
        shopOrders
            .filter {
                let s = $0.statusLower
                return s != ShopOrderStatus.cancelled
                    && s != ShopOrderStatus.pendingPayment
                    && s != ShopOrderStatus.refunded
                    && s != ShopOrderStatus.partiallyRefunded
            }
            .reduce(0) { $0 + ($1.totalCents ?? $1.subtotalCents) }
    }

    var shopPendingOrderCount: Int {
        shopOrders.filter {
            let s = $0.statusLower
            return s == ShopOrderStatus.pending || s == ShopOrderStatus.paid
        }.count
    }

    var shopUnreadOrderCount: Int {
        shopOrders.filter {
            let s = $0.statusLower
            return (s == ShopOrderStatus.pending || s == ShopOrderStatus.paid) && $0.readAt == nil
        }.count
    }

    static func shopOrderCustomerDocumentId(_ order: ShopOrder) -> String? {
        let email = (order.realCustomerEmail ?? "").lowercased()
        let phone = PhoneFormatting.normalizedForStorage(order.customerPhone)
        let digits = PhoneFormatting.digits(from: phone ?? "")
        if digits.count >= 10 { return String(digits.suffix(10)) }
        if !email.isEmpty {
            let safe = email.replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression)
            return String(safe.prefix(120))
        }
        return nil
    }

    func addShopOrderCustomerToContacts(_ order: ShopOrder) async -> Bool {
        guard let tid = tenantId else { return false }
        let name = (order.customerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let email = (order.realCustomerEmail ?? "").lowercased()
        let phone = PhoneFormatting.normalizedForStorage(order.customerPhone)
        guard !name.isEmpty else {
            await MainActor.run { errorMessage = "Customer name is required to save contact." }
            return false
        }
        guard !email.isEmpty || (phone != nil && !(phone ?? "").isEmpty) else {
            await MainActor.run { errorMessage = "Add an email or phone number to save contact." }
            return false
        }
        do {
            let customerId = Self.shopOrderCustomerDocumentId(order) ?? UUID().uuidString
            try await firebaseService.upsertTenantCustomer(
                tenantId: tid,
                customerId: customerId,
                name: name,
                email: email,
                phone: phone
            )
            return true
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
            return false
        }
    }

    func isShopOrderCustomerInContacts(_ order: ShopOrder) async -> Bool {
        guard let tid = tenantId else { return false }
        let email = (order.realCustomerEmail ?? "").lowercased()
        let phone = PhoneFormatting.normalizedForStorage(order.customerPhone) ?? ""
        let digits = PhoneFormatting.digits(from: phone)
        let targetPhoneId = digits.count >= 10 ? String(digits.suffix(10)) : ""
        let targetEmailId = email.isEmpty
            ? ""
            : String(email.replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression).prefix(120))
        guard !targetPhoneId.isEmpty || !targetEmailId.isEmpty else { return false }
        do {
            let customers = try await firebaseService.fetchTenantCustomers(tenantId: tid)
            return customers.contains { customer in
                let existingPhoneDigits = PhoneFormatting.digits(from: customer.phone ?? "")
                let existingPhoneId = existingPhoneDigits.count >= 10 ? String(existingPhoneDigits.suffix(10)) : ""
                let existingEmailId = customer.email
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                    .replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression)
                if !targetPhoneId.isEmpty && existingPhoneId == targetPhoneId { return true }
                if !targetEmailId.isEmpty && String(existingEmailId.prefix(120)) == targetEmailId { return true }
                return false
            }
        } catch {
            return false
        }
    }

    func updateShopOrderStatus(_ order: ShopOrder, status: String) async {
        guard let tid = tenantId else { return }
        do {
            try await firebaseService.updateTenantShopOrder(
                tenantId: tid,
                orderId: order.id,
                updates: ["status": status]
            )
            await MainActor.run {
                if let idx = shopOrders.firstIndex(where: { $0.id == order.id }) {
                    shopOrders[idx].status = status
                }
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    func markShopOrderRead(_ order: ShopOrder, sessionStore: TenantSessionStore? = nil) async {
        guard order.readAt == nil, let tid = tenantId else { return }
        let readAt = Date()
        do {
            try await firebaseService.updateTenantShopOrder(
                tenantId: tid,
                orderId: order.id,
                updates: ["readAt": readAt]
            )
            await MainActor.run {
                if let idx = shopOrders.firstIndex(where: { $0.id == order.id }) {
                    shopOrders[idx].readAt = readAt
                }
                sessionStore?.markShopOrderReadLocally(orderId: order.id, readAt: readAt)
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    /// Studio 12 “How it works” — max steps stored and rendered on web.
    static let studio12ProcessStepsLimit = 12
    static let charterFaqsLimit = 8

    static let defaultCharterFaqs: [CharterFaq] = [
        CharterFaq(id: 0, question: "What happens if the weather is bad?", answer: "Captains will reschedule or fully refund trips cancelled for weather."),
        CharterFaq(id: 1, question: "Is gear included?", answer: "Rods, bait, ice and fishing licenses are included on every listed charter unless noted."),
        CharterFaq(id: 2, question: "Can I bring my own group?", answer: "Yes, most charters are private bookings for your group only."),
        CharterFaq(id: 3, question: "How do I cancel or reschedule?", answer: "Call your captain to cancel or reschedule. Their number is on your confirmation text and on the booking confirmation page.")
    ]

    func moveStudio12ProcessStep(from index: Int, direction: Int) {
        let j = index + direction
        guard studio12ProcessSteps.indices.contains(index), studio12ProcessSteps.indices.contains(j) else { return }
        studio12ProcessSteps.swapAt(index, j)
        normalizeStudio12ProcessStepIds()
    }

    func deleteStudio12ProcessStep(at index: Int) {
        guard studio12ProcessSteps.indices.contains(index) else { return }
        studio12ProcessSteps.remove(at: index)
        normalizeStudio12ProcessStepIds()
        if studio12ProcessSteps.isEmpty {
            studio12ProcessSteps = Studio12IndustryCopy.processSteps(for: Studio12IndustryCopy.template(from: industry))
        }
    }

    func addStudio12ProcessStep() {
        guard studio12ProcessSteps.count < Self.studio12ProcessStepsLimit else { return }
        studio12ProcessSteps.append(Studio12ProcessStep(id: studio12ProcessSteps.count, title: "New step", body: ""))
        normalizeStudio12ProcessStepIds()
    }

    func resetStudio12ProcessStepsToIndustryDefaults() {
        studio12ProcessSteps = Studio12IndustryCopy.processSteps(for: Studio12IndustryCopy.template(from: industry))
    }

    func updateStudio12ProcessStep(at index: Int, title: String, body: String) {
        guard studio12ProcessSteps.indices.contains(index) else { return }
        var steps = studio12ProcessSteps
        steps[index].title = title
        steps[index].body = body
        studio12ProcessSteps = steps
    }

    /// Writes current `studio12ProcessSteps` to Firestore (preview step sheet and inline quick edit).
    func persistStudio12ProcessSteps(invalidatePreview: Bool = true) async {
        guard let tid = tenantId else { return }
        await MainActor.run { errorMessage = nil }
        do {
            try await firebaseService.updateTenant(
                tenantId: tid,
                updates: ["studio12ProcessSteps": studio12ProcessStepsFirestorePayload()]
            )
            await MainActor.run {
                if invalidatePreview { invalidateWebPreview() }
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    private func normalizeStudio12ProcessStepIds() {
        studio12ProcessSteps = studio12ProcessSteps.enumerated().map {
            Studio12ProcessStep(id: $0.offset, title: $0.element.title, body: $0.element.body)
        }
    }

    private static func mergedStudio12ProcessSteps(from raw: Any?, industry: String?) -> [Studio12ProcessStep] {
        let base = Studio12IndustryCopy.processSteps(for: Studio12IndustryCopy.template(from: industry))
        guard let arr = raw as? [[String: Any]], !arr.isEmpty else { return base }
        return Array(arr.prefix(Self.studio12ProcessStepsLimit)).enumerated().map { i, d in
            let tRaw = (d["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let bRaw = (d["body"] as? String ?? d["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = i < base.count ? base[i] : base[base.count - 1]
            return Studio12ProcessStep(
                id: i,
                title: tRaw.isEmpty ? fallback.title : tRaw,
                body: bRaw.isEmpty ? fallback.body : bRaw
            )
        }
    }

    func updateCharterFaq(at index: Int, question: String, answer: String) {
        guard charterFaqs.indices.contains(index) else { return }
        var faqs = charterFaqs
        faqs[index].question = question
        faqs[index].answer = answer
        charterFaqs = faqs
    }

    func addCharterFaq() {
        guard charterFaqs.count < Self.charterFaqsLimit else { return }
        charterFaqs.append(CharterFaq(id: charterFaqs.count, question: "New question", answer: ""))
        normalizeCharterFaqIds()
    }

    func deleteCharterFaq(at index: Int) {
        guard charterFaqs.indices.contains(index) else { return }
        charterFaqs.remove(at: index)
        if charterFaqs.isEmpty {
            charterFaqs = Self.defaultCharterFaqs
        } else {
            normalizeCharterFaqIds()
        }
    }

    func moveCharterFaq(from index: Int, direction: Int) {
        let j = index + direction
        guard charterFaqs.indices.contains(index), charterFaqs.indices.contains(j) else { return }
        charterFaqs.swapAt(index, j)
        normalizeCharterFaqIds()
    }

    func persistCharterFaqs(invalidatePreview: Bool = true) async {
        guard let tid = tenantId else { return }
        await MainActor.run { errorMessage = nil }
        do {
            try await firebaseService.updateTenant(
                tenantId: tid,
                updates: ["charterFaqs": charterFaqsFirestorePayload()]
            )
            await MainActor.run {
                if invalidatePreview { invalidateWebPreview() }
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    func persistCharterHomeQuote(invalidatePreview: Bool = true) async {
        await saveQuickEditBatch([
            (fieldKey: Self.charterQuoteCopyKey, value: charterHomeQuote.trimmingCharacters(in: .whitespacesAndNewlines)),
            (fieldKey: Self.charterQuoteByCopyKey, value: charterHomeQuoteBy.trimmingCharacters(in: .whitespacesAndNewlines))
        ], reloadPreview: invalidatePreview)
    }

    private func normalizeCharterFaqIds() {
        charterFaqs = charterFaqs.enumerated().map {
            CharterFaq(id: $0.offset, question: $0.element.question, answer: $0.element.answer)
        }
    }

    private static func mergedCharterFaqs(from raw: Any?) -> [CharterFaq] {
        guard let arr = raw as? [[String: Any]], !arr.isEmpty else { return defaultCharterFaqs }
        return Array(arr.prefix(charterFaqsLimit)).enumerated().map { i, d in
            let q = (d["question"] as? String ?? d["q"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let a = (d["answer"] as? String ?? d["a"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = i < defaultCharterFaqs.count ? defaultCharterFaqs[i] : defaultCharterFaqs[defaultCharterFaqs.count - 1]
            let resolvedAnswer: String = {
                if a.localizedCaseInsensitiveContains("My Trips") { return fallback.answer }
                return a.isEmpty ? fallback.answer : a
            }()
            return CharterFaq(
                id: i,
                question: q.isEmpty ? fallback.question : q,
                answer: resolvedAnswer
            )
        }
    }

    // MARK: - Charter home quote

    private static func charterQuoteDefault(from reviews: [SiteReview]) -> String {
        guard let first = reviews.first else {
            return "Capt. Mike put us on yellowtail before the first cold drink was gone. Best half-day we’ve done in the Keys."
        }
        let quote = first.quote.trimmingCharacters(in: .whitespacesAndNewlines)
        return quote.isEmpty
            ? "Capt. Mike put us on yellowtail before the first cold drink was gone. Best half-day we’ve done in the Keys."
            : quote
    }

    private static func charterQuoteByDefault(from reviews: [SiteReview]) -> String {
        guard let first = reviews.first else { return "Danielle R. · Half-Day Reef Charter" }
        let name = first.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Danielle R. · Half-Day Reef Charter" : name
    }

    private static func resolvedWebCopyOverride(
        _ map: [String: String],
        key: String,
        fallback: String
    ) -> String {
        guard map.keys.contains(key) else { return fallback }
        return map[key] ?? ""
    }

    private func syncCharterHomeQuoteFromCopyMap(_ map: [String: String]) {
        let quoteFallback = Self.charterQuoteDefault(from: reviews)
        let quoteByFallback = Self.charterQuoteByDefault(from: reviews)
        charterHomeQuote = Self.resolvedWebCopyOverride(map, key: Self.charterQuoteCopyKey, fallback: quoteFallback)
        charterHomeQuoteBy = Self.resolvedWebCopyOverride(map, key: Self.charterQuoteByCopyKey, fallback: quoteByFallback)
    }

    var charterQuotePhotoUrl: String {
        galleryImages.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    // MARK: - Site reviews (Blade / Studio 12)

    static let siteReviewsLimit = 3

    private func reviewsFirestorePayload() -> [[String: String]] {
        reviews
            .sorted { $0.id < $1.id }
            .map { rev in
                var row: [String: String] = [
                    "quote": rev.quote,
                    "name": rev.name
                ]
                let svc = rev.service.trimmingCharacters(in: .whitespacesAndNewlines)
                if !svc.isEmpty { row["service"] = svc }
                return row
            }
    }

    func updateSiteReview(at index: Int, quote: String, name: String, service: String) {
        guard reviews.indices.contains(index) else { return }
        var list = reviews
        list[index].quote = quote
        list[index].name = name
        list[index].service = service
        reviews = list
    }

    func addSiteReview() {
        guard reviews.count < Self.siteReviewsLimit else { return }
        reviews.append(SiteReview(id: reviews.count, quote: "", name: "", service: ""))
        normalizeSiteReviewIds()
    }

    func deleteSiteReview(at index: Int) {
        guard reviews.indices.contains(index) else { return }
        reviews.remove(at: index)
        normalizeSiteReviewIds()
    }

    func moveSiteReview(from index: Int, direction: Int) {
        let j = index + direction
        guard reviews.indices.contains(index), reviews.indices.contains(j) else { return }
        reviews.swapAt(index, j)
        normalizeSiteReviewIds()
    }

    func persistSiteReviews(invalidatePreview: Bool = true) async {
        guard let tid = tenantId else { return }
        await MainActor.run { errorMessage = nil }
        do {
            try await firebaseService.updateTenant(
                tenantId: tid,
                updates: ["reviews": reviewsFirestorePayload()]
            )
            await MainActor.run {
                if invalidatePreview { invalidateWebPreview() }
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    private func normalizeSiteReviewIds() {
        reviews = reviews.enumerated().map {
            SiteReview(id: $0.offset, quote: $0.element.quote, name: $0.element.name, service: $0.element.service)
        }
    }

    private static func mergedSiteReviews(from raw: Any?) -> [SiteReview] {
        guard let arr = raw as? [[String: Any]], !arr.isEmpty else { return [] }
        return Array(arr.prefix(siteReviewsLimit)).enumerated().compactMap { i, d in
            let quote = (d["quote"] as? String ?? d["text"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (d["name"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let service = (d["service"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if quote.isEmpty && name.isEmpty && service.isEmpty { return nil }
            return SiteReview(id: i, quote: quote, name: name.isEmpty ? "Client" : name, service: service)
        }
    }
}

extension FormField {
    static let defaultFields: [FormField] = [
        FormField(id: "name", key: "name", label: "Full Name", type: .text, required: true),
        FormField(id: "email", key: "email", label: "Email", type: .email, required: true),
        FormField(id: "phone", key: "phone", label: "Phone", type: .phone, required: true),
        FormField(id: "referenceImages", key: "referenceImages", label: "Reference photos (optional)", type: .file, required: false),
        FormField(id: "notes", key: "notes", label: "Notes", type: .textarea, required: false)
    ]
}

extension DesignViewModel {
    var activePaletteDisplayName: String {
        let family = activeTemplateFamily
        let resolvedId = WebColorPalettes.resolvedPaletteId(stored: webColorPaletteId, family: family)
        let hintTone: WebColorPalettePickerTone = WebColorPalettes.isPaletteLight(
            backgroundHex: backgroundColorHex
        ) ? .light : .dark
        if let palette = WebColorPalettes.palette(family: family, id: resolvedId, pickerTone: hintTone) {
            return palette.name
        }
        if let match = WebColorPalettes.palettes(for: family, tone: hintTone).first(where: {
            WebColorPalettes.pickerPaletteIsActive(
                storedPaletteId: webColorPaletteId,
                storedPrimaryHex: primaryColorHex,
                storedBackgroundHex: backgroundColorHex,
                palette: $0
            )
        }) {
            return match.name
        }
        return WebColorPalettes.defaultPalette(for: family).name
    }
}
