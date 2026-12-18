//
//  DesignWebsiteHelpOverlay.swift
//
//  Website Builder help: the screen dims and short labels point at the real buttons.
//  Shown once on first open, once on the first time Edit is turned on, and again from "?".
//

import SwiftUI
import UIKit

enum DesignWebsiteHelpStore {
    static let overviewSeenKey = "designWebsiteHelpOverviewSeen"
    static let toolsSeenKey = "designWebsiteHelpToolsSeen"
}

enum BuilderHelpStep {
    case overview
    case tools
}

/// Controls the help labels can point at.
enum BuilderHelpSpot: Hashable {
    case editSwitch, manage, view, themeBar, help, preview
    case fill, textColor, addText, menu, sections, logo, collapse
}

/// Remembers the UIKit view behind each control, so its position can be read when help opens.
/// (Toolbar buttons live in the navigation bar, where SwiftUI's own frame reporting doesn't reach.)
@MainActor
final class BuilderHelpSpots {
    static let shared = BuilderHelpSpots()

    private struct WeakView { weak var view: UIView? }
    private var views: [BuilderHelpSpot: WeakView] = [:]

    func register(_ view: UIView, for spot: BuilderHelpSpot) {
        views[spot] = WeakView(view: view)
    }

    /// Frames of the controls on screen right now, in window coordinates.
    func frames() -> [BuilderHelpSpot: CGRect] {
        views.compactMapValues { entry in
            guard let view = entry.view, view.window != nil, !view.bounds.isEmpty else { return nil }
            return view.convert(view.bounds, to: nil)
        }
    }
}

private struct BuilderHelpSpotProbe: UIViewRepresentable {
    let spot: BuilderHelpSpot

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        BuilderHelpSpots.shared.register(view, for: spot)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        BuilderHelpSpots.shared.register(uiView, for: spot)
    }
}

extension View {
    func builderHelpSpot(_ spot: BuilderHelpSpot) -> some View {
        background(BuilderHelpSpotProbe(spot: spot))
    }
}

struct DesignWebsiteHelpOverlay: View {
    let step: BuilderHelpStep
    var onClose: () -> Void

    @State private var frames: [BuilderHelpSpot: CGRect] = [:]

    /// One label and the straight line from it to its control.
    private struct Callout: Identifiable {
        let id: BuilderHelpSpot
        let text: String
        /// Label box (the text hugs its leading edge, or trailing edge when `trailing`).
        let box: CGRect
        let line: (from: CGPoint, to: CGPoint)
        var trailing = false
    }

    var body: some View {
        GeometryReader { geo in
            let spots = localFrames(in: geo)
            let callouts = step == .overview
                ? overviewCallouts(spots, size: geo.size)
                : toolCallouts(spots, size: geo.size)

            ZStack(alignment: .topLeading) {
                // Dim everything except the controls being explained.
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: geo.size))
                    for hole in holes(spots) {
                        path.addRoundedRect(in: hole, cornerSize: CGSize(width: 14, height: 14))
                    }
                }
                .fill(Color.black.opacity(0.7), style: FillStyle(eoFill: true))

                if step == .overview, let bar = spots[.themeBar] {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.9), lineWidth: 1.5)
                        .frame(width: bar.width - 8, height: bar.height - 6)
                        .offset(x: bar.minX + 4, y: bar.minY + 3)
                }

                Path { path in
                    for callout in callouts {
                        path.move(to: callout.line.from)
                        path.addLine(to: callout.line.to)
                    }
                }
                .stroke(Color.white.opacity(0.9), lineWidth: 1.5)

                ForEach(callouts) { callout in
                    label(callout.text)
                        .frame(
                            width: callout.box.width,
                            height: callout.box.height,
                            alignment: callout.trailing ? .topTrailing : .topLeading
                        )
                        .offset(x: callout.box.minX, y: callout.box.minY)
                }

                if step == .tools, let preview = spots[.preview] {
                    label("Tap any words or photo to change it")
                        .frame(width: geo.size.width)
                        .offset(y: preview.minY + 70)
                }

                Text("Tap anywhere to close")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: geo.size.width)
                    // Under the page tip while editing, clear of the site header.
                    .offset(y: step == .overview ? geo.size.height - 90 : (spots[.preview]?.minY ?? 120) + 120)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onClose)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(callouts.map(\.text).joined(separator: ". "))
            .accessibilityHint("Closes help")
            .accessibilityAddTraits([.isButton, .isModal])
        }
        .ignoresSafeArea()
        .onAppear { frames = BuilderHelpSpots.shared.frames() }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.black)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func localFrames(in geo: GeometryProxy) -> [BuilderHelpSpot: CGRect] {
        let origin = geo.frame(in: .global).origin
        return frames.mapValues { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
    }

    private func holes(_ spots: [BuilderHelpSpot: CGRect]) -> [CGRect] {
        let lit: [BuilderHelpSpot] = step == .overview
            ? [.editSwitch, .manage, .view, .help]
            : [.fill, .textColor, .addText, .menu, .sections, .logo, .collapse]
        return lit.compactMap { spot in
            guard let frame = spots[spot] else { return nil }
            return frame.insetBy(dx: -3, dy: -4)
        }
    }

    /// Top of the screen. The rightmost button gets the highest label, so no line crosses a label.
    private func overviewCallouts(_ spots: [BuilderHelpSpot: CGRect], size: CGSize) -> [Callout] {
        var out: [Callout] = []
        let barBottom = spots[.themeBar]?.maxY ?? spots[.manage]?.maxY ?? 110
        let firstRow = barBottom + 28
        let rowStep: CGFloat = 66
        let rowHeight: CGFloat = 52

        func add(_ spot: BuilderHelpSpot, _ text: String, row: Int, left: CGFloat? = nil) {
            guard let frame = spots[spot] else { return }
            let x = left ?? max(12, frame.midX - 18)
            let top = firstRow + CGFloat(row) * rowStep
            out.append(Callout(
                id: spot,
                text: text,
                box: CGRect(x: x, y: top, width: size.width - x - 10, height: rowHeight),
                line: (CGPoint(x: frame.midX, y: frame.maxY + 4), CGPoint(x: frame.midX, y: top + 8))
            ))
        }

        add(.view, "View: see it on a computer", row: 0)
        add(.manage, "Manage: services, photos, pages", row: 1)
        add(.editSwitch, "Edit: turn on to change your site", row: 2, left: 24)

        if let bar = spots[.themeBar] {
            // Left of every line above, so it sits beside them.
            let x = bar.minX + 40
            let rightLimit = (spots[.editSwitch] ?? spots[.manage])?.midX ?? size.width / 2
            out.append(Callout(
                id: .themeBar,
                text: "Colors and template",
                box: CGRect(x: 10, y: firstRow, width: max(90, rightLimit - 18), height: rowHeight),
                line: (CGPoint(x: x, y: bar.maxY), CGPoint(x: x, y: firstRow + 8))
            ))
        }
        return out
    }

    /// Bottom toolbar. Leftmost button gets the highest label (a staircase), so no line crosses a label.
    private func toolCallouts(_ spots: [BuilderHelpSpot: CGRect], size: CGSize) -> [Callout] {
        var out: [Callout] = []
        let tools: [(BuilderHelpSpot, String)] = [
            (.fill, "Page color"),
            (.textColor, "Text color"),
            (.addText, "Add a text box"),
            (.menu, "Your side menu"),
            (.sections, "Move or hide sections"),
            (.logo, "Logo and header"),
        ]
        let shown = tools.filter { spots[$0.0] != nil }
        guard let toolTop = shown.compactMap({ spots[$0.0]?.minY }).min() else { return out }
        let rowStep: CGFloat = 36
        let rowHeight: CGFloat = 30
        let lowestRow = min(toolTop, spots[.collapse]?.minY ?? toolTop) - rowHeight - 12
        let rightEdge = (spots[.collapse]?.minX ?? size.width) - 2

        for (index, tool) in shown.enumerated() {
            guard let frame = spots[tool.0] else { continue }
            let top = lowestRow - CGFloat(shown.count - 1 - index) * rowStep
            // Keep long labels on screen; the line still lands inside the label.
            let x = max(8, min(frame.midX - 18, rightEdge - 165))
            out.append(Callout(
                id: tool.0,
                text: tool.1,
                box: CGRect(x: x, y: top, width: rightEdge - x, height: rowHeight),
                line: (CGPoint(x: frame.midX, y: frame.minY - 4), CGPoint(x: frame.midX, y: top + rowHeight - 6))
            ))
        }

        if let chevron = spots[.collapse] {
            let top = lowestRow - CGFloat(shown.count) * rowStep
            out.append(Callout(
                id: .collapse,
                text: "Hide or show tools",
                box: CGRect(x: size.width - 200, y: top, width: 192, height: rowHeight),
                line: (CGPoint(x: chevron.midX, y: chevron.minY - 4), CGPoint(x: chevron.midX, y: top + rowHeight - 6)),
                trailing: true
            ))
        }
        return out
    }
}
