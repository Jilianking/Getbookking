//
//  PreviewSectionTools.swift
//
//  Section tools in the builder's Edit toolbar: tap a section in the preview → Layout, Photo, Color,
//  Buttons, Move, Hide. Section details come from the site's design bridge (`design-bridge.js`), and the
//  layout rules below mirror the web editor (`web/marketing/assets/design-app.js`) so both offer the same
//  choices and save the same fields (webSectionLayouts, webSectionPhotos, webButtonStyles, webPage).
//

import Foundation

/// One page section as the preview describes it when it's tapped.
struct PreviewSectionInfo: Equatable {
    struct Item: Equatable {
        let id: String
        let label: String
        let hidden: Bool
    }

    struct Button: Equatable {
        let key: String
        let label: String
    }

    /// Display name ("About", "Hero", "FAQ"...).
    let label: String
    /// Page section id (`data-bk-section`), e.g. "about" or "blk-ab12" for an added section. Empty for
    /// cards that aren't a movable section (header, footer, a service card).
    let sectionId: String
    let page: String
    let hidden: Bool
    /// The page's sections in their current order, with names and visibility.
    let items: [Item]
    let theme: String
    let surface: String
    let surfaceKey: String
    /// Current heading alignment in the preview (left / center / right).
    let align: String
    /// The template draws its own photo here (e.g. Studio 12 Philosophy): Photo flips or hides it.
    let ownPhoto: Bool
    let ownPhotoSide: String
    let buttons: [Button]
    /// Added section (Text box / FAQ / Policies / Hours and map).
    let isBlock: Bool
    let blockType: String

    init?(_ d: [String: Any]) {
        func str(_ v: Any?) -> String { (v as? String) ?? "" }
        label = str(d["label"]).isEmpty ? "Section" : str(d["label"])
        theme = str(d["theme"])
        surface = str(d["surface"])
        surfaceKey = str(d["surfaceKey"])
        align = str(d["align"])
        ownPhoto = (d["ownPhoto"] as? Bool) ?? false
        ownPhotoSide = str(d["ownPhotoSide"]).isEmpty ? "left" : str(d["ownPhotoSide"])
        isBlock = (d["isBlock"] as? Bool) ?? false
        blockType = str(d["blockType"])
        buttons = ((d["buttons"] as? [[String: Any]]) ?? []).compactMap {
            let key = str($0["key"])
            return key.isEmpty ? nil : Button(key: key, label: str($0["label"]).isEmpty ? "Button" : str($0["label"]))
        }
        let sec = d["section"] as? [String: Any]
        let id = str(sec?["id"]).isEmpty ? str(d["sectionId"]) : str(sec?["id"])
        sectionId = id
        page = str(sec?["page"]).isEmpty ? "home" : str(sec?["page"])
        hidden = (sec?["hidden"] as? Bool) ?? false
        items = ((sec?["items"] as? [[String: Any]]) ?? []).compactMap {
            let itemId = str($0["id"])
            return itemId.isEmpty ? nil : Item(id: itemId, label: str($0["label"]), hidden: ($0["hidden"] as? Bool) ?? false)
        }
    }

    var isMovable: Bool { !sectionId.isEmpty && !items.isEmpty }
    var order: [String] { items.map(\.id) }
    var position: Int? { items.firstIndex { $0.id == sectionId } }
}

/// Layout choices per section, same rules as the web editor.
enum SectionLayoutRules {
    struct Option: Identifiable, Equatable {
        let id: String
        let label: String
    }

    static let options: [String: [Option]] = [
        "header": [.init(id: "links", label: "Name and links"), .init(id: "center", label: "Centered"), .init(id: "book", label: "Name and Book")],
        "hero": [
            .init(id: "split", label: "Text left"), .init(id: "splitFlip", label: "Photo left"),
            .init(id: "overlay", label: "Text over photo"), .init(id: "card", label: "Text card"),
            .init(id: "stack", label: "Stacked"), .init(id: "text", label: "Text only"),
        ],
        "gallery": [
            .init(id: "two", label: "Two across"), .init(id: "three", label: "Three across"),
            .init(id: "four", label: "Four across"), .init(id: "feature", label: "Featured first"),
            .init(id: "strip", label: "Scrolling strip"),
        ],
        "services": [.init(id: "list", label: "List"), .init(id: "cards", label: "Cards")],
        "shop": [
            .init(id: "two", label: "Two across"), .init(id: "three", label: "Three across"),
            .init(id: "cards", label: "Four across"), .init(id: "list", label: "List"),
        ],
        "about": [.init(id: "split", label: "Side by side"), .init(id: "splitFlip", label: "Flipped"), .init(id: "stack", label: "Stacked")],
        "team": [.init(id: "cards", label: "Cards"), .init(id: "list", label: "List")],
        "promo": [.init(id: "stack", label: "Stacked"), .init(id: "split", label: "Button on side")],
        "footer": [.init(id: "center", label: "Centered"), .init(id: "split", label: "Name and links")],
    ]

    /// Sections whose template markup can't take these layouts.
    private static let unsupported: [String: Set<String>] = ["studio-12-v1": ["gallery"]]
    /// Options that look the same as another one on a template.
    private static let hiddenOptions: [String: [String: Set<String>]] = [
        "luxe-v1": ["about": ["splitFlip"], "footer": ["split"]],
        "stonecut-v1": ["header": ["book"]],
        "blade-v1": ["footer": ["split"]],
        "studio-12-v1": ["header": ["center"]]
    ]
    /// Sections that can take Left / Center (/ Right) heading alignment.
    static let alignSlots: Set<String> = ["hero", "gallery", "services", "about", "team", "shop", "promo"]
    /// Built-in sections that can have a photo beside their content (added sections always can).
    private static let photoSectionIds: Set<String> = ["promo", "about", "reviews", "info", "location", "philosophy", "process", "book"]

    static func slot(for info: PreviewSectionInfo) -> String {
        switch info.label {
        case "Header": return "header"
        case "Hero": return "hero"
        case "Featured", "Gallery": return "gallery"
        case "Services", "Service": return "services"
        case "Shop", "Shop page", "Product": return "shop"
        case "About": return "about"
        case "Team": return "team"
        case "Promo": return "promo"
        case "Footer": return "footer"
        default: break
        }
        let key = info.surfaceKey
        let surface = info.surface
        func has(_ pattern: String) -> Bool { key.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        if has("\\.nav$") { return "header" }
        if has("\\.hero$") || surface == "hero" { return "hero" }
        if has("\\.featured$") || has("gallery") || surface == "gallery" || surface == "featured" { return "gallery" }
        if has("\\.services$") || has("\\.svcCard\\.") { return "services" }
        if has("shop") || has("Product\\.") { return "shop" }
        if has("\\.about$") { return "about" }
        if has("team") { return "team" }
        if has("\\.promo$") { return "promo" }
        if has("\\.footer$") || key == "luxe.legal" { return "footer" }
        return ""
    }

    /// Template layouts this section can switch between (empty when it has none).
    static func layoutOptions(for info: PreviewSectionInfo, theme: String) -> [Option] {
        let s = slot(for: info)
        guard var list = options[s], !(unsupported[theme]?.contains(s) ?? false) else { return [] }
        if let hide = hiddenOptions[theme]?[s] { list.removeAll { hide.contains($0.id) } }
        return list
    }

    static func defaultLayout(slot: String, theme: String) -> String {
        let luxe = theme.contains("luxe")
        let cardServices = ["blade-v1", "stonecut-v1", "studio-12-v1"].contains(theme)
        switch slot {
        case "hero": return luxe ? "overlay" : (theme == "studio-12-v1" ? "splitFlip" : "split")
        case "gallery": return luxe ? "four" : "three"
        case "shop", "team": return "cards"
        case "services": return cardServices ? "cards" : "list"
        case "about": return "split"
        case "promo": return "stack"
        case "header": return "links"
        case "footer": return theme == "stonecut-v1" ? "split" : "center"
        default: return ""
        }
    }

    static func photoAllowed(sectionId: String) -> Bool {
        photoSectionIds.contains(sectionId) || sectionId.hasPrefix("blk-")
    }

    /// SF Symbol that hints at each layout in the picker.
    static func symbol(for optionId: String, slot: String) -> String {
        switch optionId {
        case "split": return slot == "promo" ? "rectangle.split.2x1" : "rectangle.lefthalf.inset.filled"
        case "splitFlip": return "rectangle.righthalf.inset.filled"
        case "overlay": return "photo.fill"
        case "card": return "rectangle.inset.filled"
        case "stack": return "rectangle.split.1x2"
        case "text": return "text.alignleft"
        case "two": return "square.grid.2x2"
        case "three": return "square.grid.3x2"
        case "four", "cards": return slot == "services" || slot == "team" ? "rectangle.grid.2x2" : "square.grid.4x3.fill"
        case "feature": return "rectangle.3.group"
        case "strip": return "rectangle.split.3x1"
        case "list": return "list.bullet.rectangle"
        case "links": return "menubar.rectangle"
        case "center": return "align.horizontal.center"
        case "book": return "rectangle.and.hand.point.up.left"
        default: return "rectangle"
        }
    }
}


/// The page's sections as the Sections list shows them: in order, with visibility, plus whether the page
/// has a header and footer (those are pinned in the list, not movable).
struct PreviewSectionList: Equatable {
    let page: String
    let items: [PreviewSectionInfo.Item]
    let hasHeader: Bool
    let hasFooter: Bool

    init?(_ d: [String: Any]) {
        guard let raw = d["items"] as? [[String: Any]] else { return nil }
        page = (d["page"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "home"
        hasHeader = d["hasHeader"] as? Bool ?? false
        hasFooter = d["hasFooter"] as? Bool ?? false
        items = raw.compactMap { r in
            guard let id = r["id"] as? String, !id.isEmpty else { return nil }
            let label = (r["label"] as? String) ?? ""
            return PreviewSectionInfo.Item(id: id, label: label.isEmpty ? id.capitalized : label, hidden: r["hidden"] as? Bool ?? false)
        }
    }
}
