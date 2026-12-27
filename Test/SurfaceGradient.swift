//
//  SurfaceGradient.swift
//
//  A section's background style: a gradient from one color to another, or a fade out (second color is
//  "transparent"). Saved in `webSurfaceGradients[surfaceKey]` with the same shape the web editor and the
//  AI assistant write: { from, to, dir }.
//

import SwiftUI

struct SurfaceGradient: Equatable {
    var from: String
    /// A #RRGGBB color, or "transparent" for a fade out.
    var to: String
    /// down, up, right, left, down-right, down-left, up-right, up-left, or radial. (Older saves say "diagonal": down-right.)
    var dir: String

    static let transparent = "transparent"
    /// The direction pad, row by row. The middle one is the round glow.
    static let padOrder = ["up-left", "up", "up-right", "left", "radial", "right", "down-left", "down", "down-right"]

    static func normalized(_ dir: String) -> String { dir == "diagonal" ? "down-right" : dir }

    var isFade: Bool { to == Self.transparent }

    /// Words for each direction, shown under the pad and read by VoiceOver.
    static func directionName(_ dir: String) -> String {
        switch normalized(dir) {
        case "up": return "Bottom to top"
        case "right": return "Left to right"
        case "left": return "Right to left"
        case "down-right": return "Top-left to bottom-right"
        case "down-left": return "Top-right to bottom-left"
        case "up-right": return "Bottom-left to top-right"
        case "up-left": return "Bottom-right to top-left"
        case "radial": return "Glow from the center"
        default: return "Top to bottom"
        }
    }

    /// The arrow drawn on each direction button (the dot is the glow).
    static func arrowSymbol(for dir: String) -> String {
        switch normalized(dir) {
        case "up": return "arrow.up"
        case "right": return "arrow.right"
        case "left": return "arrow.left"
        case "down-right": return "arrow.down.right"
        case "down-left": return "arrow.down.left"
        case "up-right": return "arrow.up.right"
        case "up-left": return "arrow.up.left"
        case "radial": return "circle.fill"
        default: return "arrow.down"
        }
    }

    var dictionary: [String: String] { ["from": from, "to": to, "dir": dir] }

    init(from: String, to: String, dir: String = "down") {
        self.from = from
        self.to = to
        self.dir = dir
    }

    init?(dictionary: Any?) {
        guard let d = dictionary as? [String: Any],
              let from = d["from"] as? String, from.hasPrefix("#"), from.count == 7 else { return nil }
        let rawTo = (d["to"] as? String) ?? ""
        let to = rawTo.lowercased() == Self.transparent ? Self.transparent : rawTo
        guard to == Self.transparent || (to.hasPrefix("#") && to.count == 7) else { return nil }
        self.init(from: from.uppercased(), to: to == Self.transparent ? to : to.uppercased(), dir: (d["dir"] as? String) ?? "down")
    }

    /// A darker color for a new gradient's second color.
    static func darker(_ hex: String, by amount: Double = 0.4) -> String {
        let h = WebColorPalettes.normalizeHex(hex)
        let digits = h.dropFirst()
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return h }
        func channel(_ shift: Int) -> Int { Int(Double((value >> shift) & 0xFF) * (1 - amount)) }
        return String(format: "#%02X%02X%02X", channel(16), channel(8), channel(0))
    }

    /// For small previews in the editor (the site draws the real thing).
    func swiftUIGradient() -> AnyShapeStyle {
        let a = Color(hex: from)
        let b = to == Self.transparent ? Color(hex: from).opacity(0) : Color(hex: to)
        switch Self.normalized(dir) {
        case "radial": return AnyShapeStyle(RadialGradient(colors: [a, b], center: .center, startRadius: 0, endRadius: 60))
        case "up": return AnyShapeStyle(LinearGradient(colors: [a, b], startPoint: .bottom, endPoint: .top))
        case "right": return AnyShapeStyle(LinearGradient(colors: [a, b], startPoint: .leading, endPoint: .trailing))
        case "left": return AnyShapeStyle(LinearGradient(colors: [a, b], startPoint: .trailing, endPoint: .leading))
        case "down-right": return AnyShapeStyle(LinearGradient(colors: [a, b], startPoint: .topLeading, endPoint: .bottomTrailing))
        case "down-left": return AnyShapeStyle(LinearGradient(colors: [a, b], startPoint: .topTrailing, endPoint: .bottomLeading))
        case "up-right": return AnyShapeStyle(LinearGradient(colors: [a, b], startPoint: .bottomLeading, endPoint: .topTrailing))
        case "up-left": return AnyShapeStyle(LinearGradient(colors: [a, b], startPoint: .bottomTrailing, endPoint: .topLeading))
        default: return AnyShapeStyle(LinearGradient(colors: [a, b], startPoint: .top, endPoint: .bottom))
        }
    }
}
