// What one panel of the tome cascade shows, in SwiftUI: sill's list, or one of
// wand's two toolbars, on the panel's surface with its border and line-pets.
// `PanelController` owns the window around it.

import AppKit
import Effects      // EffectSpec.rainbow, LinePet (re-exports Palette)
import PaletteKit
import SwiftUI
import ThemeKitUI
import WandCore

/// The rows of one open level, and what the pointer does to them.
@MainActor @Observable
final class TomeLevel {
    let layout: TomeLayout
    let look: TomeLook
    let header: HeaderSpec?
    /// The live rows, top first (left first in a toolbar).
    private(set) var entries: [TomeEntry] = []
    /// The entry under the pointer.
    var highlight: TomeRowID?
    /// The middles of the separators, from the top of the list as it is scrolled.
    fileprivate(set) var separators: [CGFloat] = []

    /// Row frames from the top left of the panel, as laid out.
    @ObservationIgnored var rowRects: [TomeRowID: CGRect] = [:]
    @ObservationIgnored var onHover: (TomeRowID?) -> Void = { _ in }
    @ObservationIgnored var onClick: (TomeRowID) -> Void = { _ in }
    /// (row, the row it was dropped above). nil: the level cannot be sorted.
    @ObservationIgnored var onMove: ((TomeRowID, TomeRowID?) -> Void)?
    /// (row, screen point). nil: the level has no row context menu.
    @ObservationIgnored var onSecondaryClick: ((TomeRowID, CGPoint) -> Void)?

    /// Every entry the level opened with.
    @ObservationIgnored private var built: [TomeRowID: TomeEntry] = [:]

    init(_ nodes: [PanelNode], layout: TomeLayout, look: TomeLook,
         header: HeaderSpec? = nil,
         fetchIcon: @MainActor (String, @escaping @MainActor () -> Void) -> Void
             = IconResolver.fetchMissing) {
        self.layout = layout
        self.look = look
        self.header = header
        for (id, node) in zip(TomeRowID.entries(of: nodes), nodes) {
            built[id] = TomeEntry(node, id: id, layout: layout, look: look)
        }
        show(nodes)
        for entry in entries {
            fetchIcon(entry.iconSpec) { [weak self] in self?.resolveIcon(of: entry.id) }
        }
    }

    /// Show `nodes`: the ones the level opened with, less or in another order.
    func show(_ nodes: [PanelNode]) {
        entries = TomeRowID.entries(of: nodes).compactMap { built[$0] }
    }

    private func resolveIcon(of id: TomeRowID) {
        built[id]?.resolveIcon()
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].resolveIcon()
    }

    func entry(_ id: TomeRowID) -> TomeEntry? { entries.first { $0.id == id } }

    var listItems: [ListItem<TomeRowID>] {
        TomeEntry.listItems(entries, header: header, lit: highlight, look: look)
    }

    /// The size of the panel: the rows, the space around them, the pets' margin.
    var contentSize: NSSize {
        let size: NSSize
        if layout.isHorizontal {
            size = NSHostingView(rootView: TomeToolBar(level: self, isInPanel: false)).fittingSize
        } else {
            size = NSSize(
                width: PanelLayout.contentWidth + 2 * TomeLevelView.listInset,
                height: ListItem.contentHeight(of: listItems, collapsed: [],
                                               metrics: look.listStyle.metrics)
                    + 2 * TomeLevelView.listInset)
        }
        let margin = 2 * look.outerMargin
        return NSSize(width: size.width + margin, height: size.height + margin)
    }
}

struct TomeLevelView: View {
    let level: TomeLevel
    private var look: TomeLook { level.look }
    @Environment(\.displayScale) private var displayScale

    private static let surface = RoundedRectangle(
        cornerRadius: PanelLayout.cornerRadius, style: .circular)
    /// From the edge of the surface to the highlight of a row.
    static let listInset: CGFloat = 5
    /// From the edge of the surface to the list, which insets the highlight
    /// on its own.
    private var listSides: CGFloat {
        max(0, Self.listInset - look.listStyle.metrics.roundedHInset)
    }

    var body: some View {
        let shape = Self.surface
        // Up to the middle of the border's line: at the same edge, the backdrop
        // shows as a dark rim around the corners.
        let rim = look.border == .off ? 0 : CGFloat(look.borderWidth) / 2
        rows
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .themedBackdrop(look.palette, in: shape.inset(by: rim))
            .overlay { border(shape).allowsHitTesting(false) }
            .padding(look.outerMargin)
            .overlay { pets.allowsHitTesting(false) }
            .coordinateSpace(.named(TomeToolBar.panelSpace))
    }

    @ViewBuilder private var rows: some View {
        if level.layout.isHorizontal {
            TomeToolBar(level: level)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(Self.surface)
        } else {
            // Not clipped to the surface: SwiftUI draws that as a mask, and no
            // grey of the list is added to the blur through one.
            list.padding(.horizontal, listSides).padding(.vertical, Self.listInset)
        }
    }

    private var list: some View {
        var style = look.listStyle
        style.draggable = level.onMove != nil
        let items = level.listItems
        let ids = items.map(\.id)
        let view = ThemedListView(
            items: items,
            highlight: .constant(level.highlight),
            style: style,
            palette: look.palette,
            onActivate: { level.onClick($0) },
            onHover: { level.onHover($0) },
            onDrop: { drag, drop in
                guard case .between(let next) = drop.placement else { return }
                level.onMove?(drag.sourceID, next)
            },
            onRowRects: { rects in
                let middles = rects.filter(\.key.isSeparator).map(\.value.midY).sorted()
                if level.separators != middles { level.separators = middles }
                let inset = style.metrics.roundedHInset
                level.rowRects = rects.mapValues {
                    $0.insetBy(dx: inset, dy: 0)
                        .offsetBy(dx: look.outerMargin + listSides,
                                  dy: look.outerMargin + Self.listInset)
                }
            })
            // A separator and a section header count as the entry they belong to.
            .insertionLineInk { level.entry(TomeRowID(node: $0.node, twin: $0.twin))?.ink }
            .dragSourceValidator(\.isEntry)
            .dropTargetValidator { drag, drop in
                guard case .between(let next) = drop.placement else { return false }
                return TomeRowID.entries(of: ids, moving: drag.sourceID, above: next) != nil
            }
        return Group {
            if let secondary = level.onSecondaryClick {
                view.onSecondaryClick(secondary)
            } else {
                view
            }
        }
        .overlay(alignment: .top) { separators.allowsHitTesting(false) }
        .clipped()
    }

    /// Where macOS draws them: 1 pt high, half a point above the middle of their
    /// band, and on whole pixels.
    private var separators: some View {
        ZStack(alignment: .top) {
            ForEach(level.separators, id: \.self) { middle in
                Rectangle().fill(Color(nsColor: look.fixed(.separatorColor)))
                    .blendMode(look.isOnBlur ? .plusLighter : .normal)
                    .frame(height: 1)
                    .offset(y: ((middle - 1) * displayScale).rounded(.down) / displayScale)
            }
        }
        .padding(.horizontal, Self.listInset + 8 - listSides)
    }

    @ViewBuilder private func border(_ shape: RoundedRectangle) -> some View {
        let width = CGFloat(look.borderWidth)
        switch look.border {
        case .off:
            EmptyView()
        case .rainbow:
            AnimatedBorderView(palette: look.palette, effect: .rainbow, in: shape,
                               lineWidth: width, breathTo: width,
                               cycleSeconds: Double(look.borderCycleMs) / 1000,
                               glow: .none)
        case .terminal, .neon, .splatoon, .mono, .vapor, .chomp:
            shape.strokeBorder(Color(nsColor: look.border.staticColor), lineWidth: width)
        }
    }

    @ViewBuilder private var pets: some View {
        if !look.linePets.isEmpty { petsView }
    }

    private var petsView: LinePetsView {
        // At this pace a typical panel takes 5-6 s a lap. A larger pet keeps
        // the pace: the same pet, just bigger.
        var pets = LinePetsView(pets: look.linePets, inset: look.outerMargin,
                                scale: look.petScale, speed: 160)
        pets.chaseGap = 28 * look.petScale
        pets.maxFramesPerSecond = 60
        return pets
    }
}

/// The `toolbar` and `labeled-toolbar` layouts. sill's `ThemedToolBarView`
/// takes neither an image nor a tooltip, and does not report the button under
/// the pointer.
struct TomeToolBar: View {
    nonisolated static let panelSpace = "tome-panel"

    let level: TomeLevel
    /// Not so for the copy that `contentSize` measures: its frames are of no panel.
    var isInPanel = true

    var body: some View {
        let isLabeled = level.layout == .labeledToolbar
        HStack(spacing: isLabeled ? 3 : 2) {
            ForEach(level.entries, id: \.id) { entry in
                TomeToolButton(entry: entry, level: level)
                    .onGeometryChange(for: CGRect.self) {
                        $0.frame(in: .named(Self.panelSpace))
                    } action: { if isInPanel { level.rowRects[entry.id] = $0 } }
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, isLabeled ? 5 : 4)
        .fixedSize()
    }
}

private struct TomeToolButton: View {
    let entry: TomeEntry
    let level: TomeLevel

    private var look: TomeLook { level.look }
    private var isLabeled: Bool { level.layout == .labeledToolbar }
    private var isLit: Bool { level.highlight == entry.id }

    var body: some View {
        let fill = entry.ink.map { NSColor($0) } ?? look.accent
        let ink = isLit ? look.accentText(on: fill, isInk: entry.ink != nil)
            : look.fixed(look.palette.foreground)
        HStack(spacing: 6) {
            icon
            if isLabeled {
                Text(entry.label).font(.system(size: CGFloat(look.fontSize))).lineLimit(1)
            }
        }
        .foregroundStyle(Color(nsColor: ink))
        .padding(.leading, isLabeled ? 8 : 0)
        .padding(.trailing, isLabeled ? 10 : 0)
        .frame(width: isLabeled ? nil : 34, height: isLabeled ? 28 : 34)
        .background {
            if isLit { RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: fill)) }
        }
        .contentShape(Rectangle())
        .onTapGesture { level.onClick(entry.id) }
        .onHover { inside in
            if inside {
                level.onHover(entry.id)
            } else if isLit {
                level.onHover(nil)
            }
        }
        .help(entry.label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.label)
        .accessibilityAddTraits(.isButton)
    }

    private var icon: some View {
        let side = IconResolver.pt(forFontSize: look.fontSize) + (isLabeled ? 0 : 2)
        let size = isLabeled ? NSSize(width: side, height: 28) : NSSize(width: 34, height: 34)
        return Group {
            if let icon = entry.icon {
                let image = IconResolver.framed(
                    icon, side: side, on: size, x: (size.width - side) / 2,
                    in: look.inkAppearance)
                Image(nsImage: image)
                    .renderingMode(image.isTemplate ? .template : .original)
            } else {
                Color.clear
            }
        }
        .modifier(ToolIconEffect(effect: entry.iconEffect, isLit: isLit))
        .frame(width: size.width, height: size.height)
    }
}

/// `icon-anim` on a toolbar button, once each time the pointer comes onto it.
/// sill plays the same effect on a list row; its player is not public.
private struct ToolIconEffect: ViewModifier {
    let effect: ListIconEffect?
    let isLit: Bool
    @ViewState private var plays = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        Group {
            switch effect {
            case .bounce:
                content.keyframeAnimator(initialValue: 1.0, trigger: plays) {
                    $0.scaleEffect($1)
                } keyframes: { _ in
                    CubicKeyframe(1.24, duration: 0.18)
                    CubicKeyframe(0.90, duration: 0.22)
                    CubicKeyframe(1.0, duration: 0.18)
                }
            case .pulse:
                content.keyframeAnimator(initialValue: 1.0, trigger: plays) {
                    $0.opacity($1)
                } keyframes: { _ in
                    CubicKeyframe(0.3, duration: 1)
                    CubicKeyframe(1.0, duration: 1)
                }
            case nil:
                content
            }
        }
        .onChange(of: isLit) { _, lit in
            if lit, !reduceMotion { plays += 1 }
        }
    }
}
