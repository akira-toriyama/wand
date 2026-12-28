import AppKit
import SwiftUI
import ListCore
import Palette
import ThemeKit
import ThemeKitUI
import XCTest
@testable import WandAdapterMacOS
import WandCore

/// The tome cascade: what a level shows, and what hover, click, DnD sort and
/// delete do to it. The pointer is played by calling what the views call.
@MainActor
final class TomePanelTests: XCTestCase {

    private var controller: PanelController?
    private var closed = 0

    override func tearDown() async throws {
        controller?.dismiss()
        controller = nil
    }

    // MARK: - Fixtures

    private func item(_ name: String, header: String = "", separator: Bool = false,
                      subtitle: String = "", icon: String = "", tint: String = "",
                      iconAnim: String = "", state: String = "", dynamic: String = "",
                      action: Action = .shell("true")) -> PanelNode {
        .item(TomeItem(name: name, group: [], separatorBefore: separator, apps: ["*"],
                       header: header, subtitle: subtitle, icon: icon, tint: tint,
                       iconAnim: iconAnim, filterTitle: "", filterShell: "",
                       state: state, dynamic: dynamic,
                       template: dynamic.isEmpty ? nil : TomeTemplate(
                        kind: .shell, payload: "true", name: "{line}", icon: ""),
                       action: action))
    }

    private var tree: [PanelNode] {
        [item("Alpha"), item("Beta"),
         .folder(name: "Sort", children: [
            item("One", icon: "Ab", action: .key("cmd+shift+n")), item("Two"), item("Three")])]
    }

    /// The root panel, laid out as on the screen.
    private func open(_ nodes: [PanelNode], layout: TomeLayout = .list,
                      look: TomeLook = TomeLook(), edits: TomeEdits = TomeEdits(),
                      onSelect: @escaping (TomeItem, Target) -> Void = { _, _ in },
                      sort: Bool = true) throws -> PanelController {
        let controller = PanelController(
            nodes, path: "", layout: layout,
            session: TomeSession(
                look: look,
                target: Target(pid: 1, bundleID: "com.example", title: "",
                               frame: .zero),
                edits: edits, onReorder: sort ? { _, _ in } : nil,
                onDelete: sort ? { _, _ in } : nil, onSelect: onSelect,
                onClose: { [weak self] in self?.closed += 1 }))
        self.controller = controller
        let size = controller.level.contentSize
        controller.show(at: NSRect(origin: NSPoint(x: 100, y: 300), size: size))
        controller.panel.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.level.rowRects.keys.filter { $0.isEntry }.count, nodes.count,
                       "every row reports its frame")
        return controller
    }

    private func id(_ label: String, in controller: PanelController) throws -> TomeRowID {
        try XCTUnwrap(controller.level.entries.first { $0.label.hasSuffix(label) }).id
    }

    private func labels(_ controller: PanelController?) -> [String] {
        controller?.level.entries.map(\.label) ?? []
    }

    // MARK: - Window

    func testThePanelLeavesTheAppBelowItsFocus() throws {
        let panel = try open(tree).panel
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertEqual(panel.level, .popUpMenu)
        XCTAssertEqual(panel.collectionBehavior,
                       [.canJoinAllSpaces, .fullScreenAuxiliary, .transient])
        XCTAssertEqual(panel.appearance?.name, .darkAqua)
        XCTAssertFalse(panel.hasShadow)
        XCTAssertTrue(panel.allowsToolTipsWhenApplicationIsInactive)
    }

    // MARK: - Size and rows

    func testListSizeFollowsTheFontSize() throws {
        let level = TomeLevel([item("Alpha"), item("Beta")], layout: .list, look: TomeLook())
        XCTAssertEqual(level.contentSize, NSSize(width: 250, height: 5 + 26 + 26 + 5))
        var look = TomeLook()
        look.fontSize = 26
        look.linePets = [.chomp]
        let large = TomeLevel([item("Alpha")], layout: .list, look: look)
        XCTAssertEqual(large.contentSize, NSSize(width: 250 + 56, height: 10 + 52 + 56))
        // A second line makes the row higher. The bands keep their size.
        let nodes = [item("A", header: "Edit", subtitle: "a"), item("B", separator: true)]
        for (size, rows) in [(13, 38 + 26), (26, 76 + 52)] {
            var look = TomeLook()
            look.fontSize = size
            XCTAssertEqual(TomeLevel(nodes, layout: .list, look: look).contentSize.height,
                           CGFloat(10 + 22 + rows + 7), "font-size \(size)")
        }
    }

    func testToolbarSizes() throws {
        let toolbar = TomeLevel(tree, layout: .toolbar, look: TomeLook())
        XCTAssertEqual(toolbar.contentSize, NSSize(width: 4 + 34 * 3 + 2 * 2 + 4, height: 42))
        let pills = TomeLevel(tree, layout: .labeledToolbar, look: TomeLook())
        XCTAssertEqual(pills.contentSize.height, 36)
    }

    func testRowFramesAreWhereTheChildPanelsGo() throws {
        let root = try open(tree)
        let sort = try XCTUnwrap(root.level.rowRects[id("Sort", in: root)])
        XCTAssertEqual(sort, CGRect(x: 5, y: 5 + 52, width: 240, height: 26))
        let bar = try open(tree, layout: .toolbar)
        let button = try XCTUnwrap(bar.level.rowRects[id("Sort", in: bar)])
        XCTAssertEqual(button, CGRect(x: 4 + 72, y: 4, width: 34, height: 34))
    }

    func testSectionsSeparatorsAndTheHeader() {
        let entries = TomeLevel(
            [item("A", separator: true), item("B", header: "Edit"), item("C"),
             item("D", header: "Edit", separator: true), item("E", header: "View")],
            layout: .list, look: TomeLook())
        let kinds = { (items: [ListItem<TomeRowID>]) in items.map(\.id.part) }
        XCTAssertEqual(kinds(entries.listItems),
                       [.entry, .section, .entry, .entry, .separator, .entry, .section, .entry])
        let app = HeaderSpec(name: "TextEdit", icon: nil)
        let items = TomeEntry.listItems(entries.entries, header: app, look: TomeLook())
        XCTAssertEqual(kinds(items).prefix(4), [.header, .headerRule, .separator, .entry])
        XCTAssertTrue(items[0].isDisabled)
    }

    func testStateMarks() {
        let level = TomeLevel(
            [item("a", state: "on"), item("b", state: "mixed"), item("c", state: "off"),
             item("d", state: "shell:true"), item("e", state: "shell:false")],
            layout: .list, look: TomeLook())
        XCTAssertEqual(level.entries.map(\.label), ["✓ a", "– b", "c", "✓ d", "e"])
        // On a `dynamic` entry the config warns that `state` is ignored.
        let dynamic = TomeLevel(
            [item("f", state: "on", dynamic: "true"), item("g", state: "shell:true", dynamic: "true")],
            layout: .list, look: TomeLook())
        XCTAssertEqual(dynamic.entries.map(\.label), ["f", "g"])
    }

    func testTextOnTheFillIsTheThemes() {
        XCTAssertEqual(TomeLook().accentText(on: .systemBlue, isInk: false), .white)
        let look = { TomeLook(theme: wandTomePalette($0), named: $0) }
        let text = { (look: TomeLook) in look.accentText(on: look.accent, isInk: false) }
        XCTAssertEqual(text(look("chomp")), NSColor.parseToken("#000000"))
        XCTAssertEqual(text(look("neon")), NSColor.parseToken("#0f0a1f"))
        let splatoon = look("splatoon")
        XCTAssertEqual(Inks.splatoon.map { splatoon.accentText(on: $0, isInk: true) == .black },
                       [false, true, true, true, true, false, false, false, false, false],
                       "black on yellow, lime, neon green and peppermint only")
        // The list has the same rule as the toolbars.
        for (look, ink) in [(TomeLook(), HexColor(.white)), (look("chomp"), HexColor(.black))] {
            XCTAssertEqual(TomeLevel(tree, layout: .list, look: look).listItems[0].accentInk, ink)
        }
        for entry in TomeLevel(tree, layout: .list, look: splatoon).entries {
            let fill = NSColor(entry.ink ?? HexColor(0))
            XCTAssertEqual(entry.listItem(isLit: false).accentInk,
                           HexColor(splatoon.accentText(on: fill, isInk: true)), entry.label)
        }
    }

    /// Every theme keeps the greys of a macOS menu on what is not a title: the
    /// ones for a blur, or the ones for a surface of the theme's own.
    func testTheGreysAreTheSystems() throws {
        for name in ["system", "dracula", "splatoon"] {
            let look = TomeLook(theme: wandTomePalette(name), named: name)
            XCTAssertEqual(look.isOnBlur, name == "system")
            XCTAssertEqual(look.palette.muted, .secondaryLabelColor, name)
            var grey: HexColor?
            NSAppearance(named: name == "system" ? .vibrantDark : .darkAqua)?
                .performAsCurrentDrawingAppearance { grey = HexColor(.tertiaryLabelColor) }
            let rows = TomeLevel([item("A", header: "Edit"), .placeholder(label: "(no items)")],
                                 layout: .list, look: look).listItems
            for row in [rows[0], rows[2]] {
                XCTAssertTrue(row.isDisabled)
                XCTAssertEqual(row.disabledInk, grey, "\(row.primary) under \(name)")
            }
        }
    }

    /// macOS adds its greys to the blur. A mask between the two, which SwiftUI
    /// also makes of a rounded clip, stops that without a word.
    func testNothingMasksTheGreysThatAreAddedToTheBlur() throws {
        for (name, adds) in [("system", true), ("splatoon", false)] {
            let root = try open([item("A", header: "Edit", separator: true, subtitle: "a", icon: "SF:bell"),
                                 item("B", separator: true, action: .key("cmd+b"))],
                                look: TomeLook(theme: wandTomePalette(name), named: name))
            defer { root.dismiss() }
            var added: [Bool] = []
            func visit(_ layer: CALayer, masked: Bool) {
                if layer.delegate is NSVisualEffectView { return }
                let masked = masked || layer.mask != nil
                if layer.compositingFilter as? String == "plusL" { added.append(masked) }
                layer.sublayers?.forEach { visit($0, masked: masked) }
            }
            let host = try XCTUnwrap(root.panel.contentView)
            host.displayIfNeeded()
            CATransaction.flush()
            visit(try XCTUnwrap(host.layer), masked: false)
            XCTAssertEqual(!added.isEmpty, adds, name)
            XCTAssertFalse(added.contains(true), "\(name): a masked layer")
        }
    }

    /// The tome draws its separators where the list leaves room for them, and
    /// has no line below a section title.
    func testTheSeparatorsAreInTheRoomOfTheList() {
        let level = TomeLevel([item("A"), item("B", header: "Edit"), item("C", separator: true)],
                              layout: .list, look: TomeLook(),
                              header: HeaderSpec(name: "App", icon: nil))
        XCTAssertEqual(level.look.palette.border, NSColor.clear)
        let host = NSHostingView(rootView: TomeLevelView(level: level))
        host.frame.size = level.contentSize
        host.layoutSubtreeIfNeeded()
        let metrics = level.look.listStyle.metrics
        let first = metrics.singleRow + metrics.separatorBand / 2
        XCTAssertEqual(level.separators, [
            first,
            first + metrics.separatorBand + 2 * metrics.singleRow + metrics.header1,
        ])
    }

    /// The marks at the end of a row are drawn at their own size. The list inks
    /// them at rest; on the fill they are in the color of the title.
    func testTheMarksAtTheEndOfARow() throws {
        let look = TomeLook()
        let level = TomeLevel(
            [.folder(name: "Sort", children: [item("A")]),
             item("Cut", action: .key("cmd+x")), item("Plain")],
            layout: .list, look: look)
        let greys: [NSColor] = [.secondaryLabelColor, .tertiaryLabelColor]
        for (i, grey) in greys.enumerated() {
            for isLit in [false, true] {
                let row = level.entries[i].listItem(isLit: isLit)
                guard case .custom(let mark) = row.trailing else { return XCTFail(row.primary) }
                XCTAssertEqual(mark.size.height, look.listStyle.metrics.badgeHeight)
                XCTAssertEqual(mark.isTemplate, !isLit, row.primary)
                XCTAssertEqual(row.trailingInk, HexColor(look.fixed(grey)), row.primary)
            }
        }
        XCTAssertEqual(level.listItems[2].trailing, .none)
    }

    /// Plain icons in a list are grey, and under the pointer the grey is added to
    /// the fill: by the list at rest, by wand on the lit row, whose card in a drag
    /// has no list to add it.
    func testAPlainIconInAListStaysGrey() throws {
        let level = TomeLevel([item("Bell", icon: "SF:bell.fill"),
                               item("Tinted", icon: "SF:bell.fill", tint: "orange")],
                              layout: .list, look: TomeLook())
        for isLit in [false, true] {
            let row = level.entries[0].listItem(isLit: isLit)
            XCTAssertEqual(row.imageInk, HexColor(level.look.fixed(.secondaryLabelColor)))
            let icon = try XCTUnwrap(row.image)
            XCTAssertEqual(icon.isTemplate, !isLit)
            XCTAssertNotNil(icon.accessibilityDescription)
            XCTAssertEqual(icon.size, NSSize(width: 26, height: 26))
        }
        XCTAssertEqual(level.listItems[1].image?.isTemplate, false)
        let look = TomeLook()
        let sum = look.sum(of: NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1),
                           and: NSColor(srgbRed: 0, green: 0.25, blue: 1, alpha: 1))
        XCTAssertEqual(sum, NSColor(srgbRed: 0.5, green: 0.75, blue: 1, alpha: 1))
        // On a color of its own, a theme has nothing to add to.
        let opaque = TomeLevel([item("Bell", icon: "SF:bell.fill")], layout: .list,
                               look: TomeLook(theme: wandTomePalette("splatoon"), named: "splatoon"))
        XCTAssertEqual(opaque.entries[0].listItem(isLit: true).image?.isTemplate, true)
    }

    /// An icon of 17 in a row of 26 is half a pixel off the middle at 1x, and
    /// stands on the upper pixel: 4 from the top. At 2x it is in the middle.
    func testAnIconStandsOnTheUpperPixel() throws {
        let square = NSImage(size: NSSize(width: 17, height: 17), flipped: false) {
            NSColor.red.setFill()
            $0.fill()
            return true
        }
        let icon = IconResolver.framed(
            square, side: 17, on: NSSize(width: 26, height: 26), x: 4, in: .darkAqua)
        for (scale, ink) in [(1, 4..<21), (2, 9..<43)] {
            let map = try bitmap(of: icon, side: 26 * scale)
            let rows = (0..<map.pixelsHigh).filter {
                (map.colorAt(x: 8 * scale, y: $0)?.alphaComponent ?? 0) > 0.5
            }
            XCTAssertEqual(rows, Array(ink), "\(scale)x")
        }
    }

    /// The icons are as large as an `NSImageView` draws them, which gives a narrow
    /// symbol more height, and in the same place.
    func testAnIconIsDrawnAsAnImageViewDrawsIt() throws {
        for name in ["bell.fill", "text.bubble", "folder", "key", "pause", "trash", "keyboard"] {
            let icon = try XCTUnwrap(IconResolver.resolve("SF:\(name)", fontSize: 13))
            // 27 less 17 is even: no half pixel, which AppKit rounds by the screen.
            let row = NSView(frame: NSRect(x: 0, y: 0, width: 27, height: 27))
            let view = NSImageView()
            view.translatesAutoresizingMaskIntoConstraints = false
            view.imageScaling = .scaleProportionallyUpOrDown
            view.contentTintColor = .black
            view.image = icon
            row.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 4),
                view.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                view.widthAnchor.constraint(equalToConstant: 17),
                view.heightAnchor.constraint(equalToConstant: 17),
            ])
            row.layoutSubtreeIfNeeded()
            let old = try blank(side: 54)
            old.size = row.bounds.size
            row.cacheDisplay(in: row.bounds, to: old)
            let new = try bitmap(of: IconResolver.framed(
                icon, side: 17, on: row.bounds.size, x: 4, in: .darkAqua), side: 54)
            // The same pixels on a 2x screen. A view on a 1x screen, as on CI, has
            // a coarser drawing of its own, so this asks for the same point only.
            for (was, now) in zip(ink(of: old), ink(of: new)) {
                XCTAssertLessThanOrEqual(abs(was - now), 2, "\(name): \(ink(of: old)), \(ink(of: new))")
            }
        }
    }

    /// The one color of the tome that follows the system's setting.
    func testTheChipBehindAnEmojiFollowsTheSystem() throws {
        let app = NSApplication.shared
        defer { app.appearance = nil }
        for (name, white) in [(NSAppearance.Name.aqua, 0.0), (.darkAqua, 1.0)] {
            app.appearance = NSAppearance(named: name)
            let icon = try XCTUnwrap(IconResolver.resolve("✂️", fontSize: 13, iconChip: true))
            let chip = try XCTUnwrap(bitmap(of: icon).colorAt(x: 50, y: 6)?
                .usingColorSpace(.deviceRGB))
            XCTAssertEqual(chip.alphaComponent, 0.1, accuracy: 0.01, name.rawValue)
            XCTAssertEqual(chip.redComponent, white, accuracy: 0.05, name.rawValue)
        }
    }

    /// `pop` scales the whole panel around its middle.
    func testPopScalesTheContentAroundItsMiddle() throws {
        var look = TomeLook()
        look.openAnim = .pop
        let layer = try XCTUnwrap(try open(tree, look: look).panel.contentView?.layer)
        let pop = try XCTUnwrap(layer.animation(forKey: "pop") as? CABasicAnimation)
        XCTAssertEqual(pop.duration, 0.18)
        let from = try XCTUnwrap(pop.fromValue as? NSValue).caTransform3DValue
        XCTAssertEqual(from.m11, 0.92, accuracy: 0.001)
        // The transform is around the anchor point.
        let middle = (0.5 - layer.anchorPoint.x) * layer.bounds.width
        XCTAssertEqual(middle * from.m11 + from.m41, middle, accuracy: 0.001)
        XCTAssertGreaterThan(layer.bounds.width, 200)
    }

    func testSplatoonRollsAnInkForEachEntry() {
        let look = TomeLook(theme: wandTomePalette("splatoon"), named: "splatoon")
        let level = TomeLevel(tree, layout: .list, look: look)
        let inks = Set(Inks.splatoon.compactMap { HexColor($0) })
        for entry in level.entries {
            XCTAssertTrue(entry.ink.map(inks.contains) ?? false, entry.label)
        }
        XCTAssertNil(TomeLevel(tree, layout: .list, look: TomeLook()).entries[0].ink)
    }

    // MARK: - The defects of v12.1.0

    func testAChildPanelKeepsTheRowSwitches() throws {
        for on in [true, false] {
            var look = TomeLook()
            look.shortcutBadge = on
            look.iconChip = on
            let root = try open(tree, look: look)
            root.hover(try id("Sort", in: root))
            let one = try XCTUnwrap(root.child?.level.entries.first)
            XCTAssertEqual(one.shortcut, on ? "⇧⌘N" : "")
            XCTAssertEqual(try alpha(of: one.icon, x: 0.5, y: 0.06) > 0, on, "chip")
            root.dismiss()
        }
    }

    func testADynamicEntryHasASubtitleAnIconEffectAndItsWebIcon() throws {
        var fetched: [String] = []
        var landed: [@MainActor () -> Void] = []
        let level = TomeLevel(
            [item("Lines", subtitle: "two of them", icon: "SF:bell", iconAnim: "bounce",
                  dynamic: "echo one"),
             item("Site", icon: "favicon:wand.invalid", dynamic: "echo one")],
            layout: .list, look: TomeLook(),
            fetchIcon: { spec, done in fetched.append(spec); landed.append(done) })
        let items = level.listItems
        XCTAssertEqual(items[0].secondary, "two of them")
        XCTAssertEqual(items[0].iconEffect, .bounce)
        XCTAssertNotEqual(items[0].trailing, .none, "a chevron")
        XCTAssertEqual(fetched, ["SF:bell", "favicon:wand.invalid"])
        let placeholder = level.entries[1].icon
        landed[1]()
        XCTAssertFalse(level.entries[1].icon === placeholder, "resolved again")
    }

    func testAToolbarGroupShowsItsFirstTwoLetters() throws {
        for layout in [TomeLayout.toolbar, .labeledToolbar] {
            let level = TomeLevel(tree, layout: layout, look: TomeLook())
            let sort = try XCTUnwrap(level.entries.last)
            XCTAssertEqual(sort.iconSpec, "So")
            // A template takes the color of the button's text.
            XCTAssertEqual(sort.icon?.isTemplate, true)
        }
        XCTAssertNil(TomeLevel(tree, layout: .list, look: TomeLook()).entries[2].icon)
        XCTAssertEqual(IconResolver.resolve("✂️", fontSize: 13)?.isTemplate, false)
    }

    /// projects t-d847.
    func testASortInAChildPanelOutlivesTheHover() throws {
        let root = try open(tree)
        let sort = try id("Sort", in: root)
        root.hover(sort)
        let child = try XCTUnwrap(root.child)
        child.move(try id("Three", in: child), above: try id("One", in: child))
        XCTAssertEqual(labels(child), ["Three", "One", "Two"])
        root.hover(try id("Alpha", in: root))
        XCTAssertNil(root.child)
        root.hover(sort)
        XCTAssertEqual(labels(root.child), ["Three", "One", "Two"])
    }

    // MARK: - Hover and click

    func testHoverOpensAndClosesTheChildPanel() throws {
        let root = try open(tree)
        let sort = try id("Sort", in: root)
        root.hover(sort)
        let child = try XCTUnwrap(root.child)
        XCTAssertEqual(root.level.highlight, sort)
        XCTAssertEqual(child.panel.frame.minX, root.panel.frame.minX + 245)
        XCTAssertEqual(child.panel.frame.maxY, root.panel.frame.maxY - 57)
        root.hover(nil)
        XCTAssertNil(root.level.highlight)
        XCTAssertTrue(root.child === child, "the pointer is on its way to the child")
        root.hover(sort)
        XCTAssertTrue(root.child === child)
        root.hover(try id("Beta", in: root))
        XCTAssertNil(root.child)
        XCTAssertFalse(child.panel.isVisible)
        XCTAssertNil(child.panel.contentView, "its clocks stop")
    }

    func testDynamicRunsOnEveryHoverAndCannotBeEdited() throws {
        let root = try open([item("Lines", dynamic: "echo one; echo; echo two"),
                             item("Bad", dynamic: "exit 3"), item("None", dynamic: "true")])
        root.hover(try id("Lines", in: root))
        XCTAssertEqual(labels(root.child), ["one", "two"])
        XCTAssertNil(root.child?.level.onMove)
        XCTAssertNil(root.child?.level.onSecondaryClick)
        root.hover(try id("Bad", in: root))
        XCTAssertEqual(labels(root.child), ["(error: exit 3)"])
        root.hover(try id("None", in: root))
        XCTAssertEqual(labels(root.child), ["(no items)"])
    }

    func testClickRunsALeafOnceAndClosesTheTree() throws {
        var selected: [String] = []
        let root = try open(tree) { item, _ in selected.append(item.name) }
        let sort = try id("Sort", in: root)
        root.click(sort)
        XCTAssertEqual(closed, 0, "a group does nothing")
        root.hover(sort)
        let child = try XCTUnwrap(root.child)
        let two = try id("Two", in: child)
        child.click(two)
        child.click(two)
        XCTAssertEqual(selected, ["Two"])
        XCTAssertEqual(closed, 1)
        XCTAssertFalse(root.panel.isVisible)
        XCTAssertFalse(child.panel.isVisible)
    }

    // MARK: - Sort and delete

    func testTheGapOfADrop() {
        let rows = TomeLevel([item("A"), item("B", header: "S", separator: true), item("C")],
                             layout: .list, look: TomeLook()).listItems.map(\.id)
        let (a, section, separator, b, c) = (rows[0], rows[1], rows[2], rows[3], rows[4])
        let drop = { TomeRowID.entries(of: rows, moving: $0, above: $1) }
        XCTAssertEqual(drop(c, section), [a, c, b])
        XCTAssertEqual(drop(c, separator), [a, c, b])
        XCTAssertEqual(drop(a, nil), [b, c, a])
        XCTAssertNil(drop(a, b), "it is there already")
        XCTAssertNil(drop(a, a))
        XCTAssertNil(drop(c, nil))
        XCTAssertNil(drop(section, nil))
    }

    func testDeleteKeepsTheTopEdge() throws {
        let root = try open(tree)
        let before = root.panel.frame
        root.delete(try id("Alpha", in: root))
        XCTAssertEqual(labels(root), ["Beta", "Sort"])
        XCTAssertEqual(root.panel.frame.maxY, before.maxY)
        XCTAssertEqual(root.panel.frame.height, before.height - 26)
    }

    /// A sort can add a row: an entry shows its separator once it is no longer
    /// the first of its panel. A toolbar loses a group whose last entry is
    /// deleted.
    func testAnEditGivesThePanelTheSizeOfItsRows() throws {
        let list = try open([item("A", separator: true), item("B")])
        let before = list.panel.frame
        list.move(try id("A", in: list), above: nil)
        XCTAssertEqual(list.level.listItems.map(\.id.part), [.entry, .separator, .entry])
        XCTAssertEqual(list.panel.frame.height, before.height + 7)
        XCTAssertEqual(list.panel.frame.maxY, before.maxY)

        let bar = try open(tree, layout: .toolbar)
        let wide = bar.panel.frame
        bar.hover(try id("Sort", in: bar))
        let child = try XCTUnwrap(bar.child)
        // The buttons are still where they are: the next child panel goes there.
        child.move(try id("One", in: child), above: nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(bar.level.rowRects[try id("Beta", in: bar)]?.origin, CGPoint(x: 40, y: 4))
        for name in ["One", "Two", "Three"] { child.delete(try id(name, in: child)) }
        XCTAssertEqual(labels(bar), ["Alpha", "Beta"])
        XCTAssertEqual(bar.panel.frame.width, wide.width - 36)
        XCTAssertEqual(bar.panel.frame.minX, wide.minX)

        // No further down than the screen, where the list scrolls.
        let bottom = NSScreen.screens.first?.visibleFrame.minY ?? 0
        let low = NSRect(x: 100, y: bottom, width: 250, height: 62)
        XCTAssertEqual(PanelLayout.resized(low, to: NSSize(width: 250, height: 69)), low)
    }

    func testDeletingEveryRowOfAGroupTakesTheGroupAndItsPanel() throws {
        let root = try open(tree)
        root.hover(try id("Sort", in: root))
        let child = try XCTUnwrap(root.child)
        for name in ["One", "Two", "Three"] { child.delete(try id(name, in: child)) }
        XCTAssertNil(root.child)
        XCTAssertEqual(labels(root), ["Alpha", "Beta"])
        XCTAssertEqual(closed, 0)
        for name in ["Alpha", "Beta"] { root.delete(try id(name, in: root)) }
        XCTAssertEqual(closed, 1, "no empty tome stays")
    }

    func testOnlyAListThatTheButtonOpenedIsEdited() throws {
        XCTAssertNotNil(try open(tree).level.onMove)
        XCTAssertNil(try open(tree, layout: .toolbar).level.onMove)
        XCTAssertNil(try open(tree, layout: .toolbar).level.onSecondaryClick)
        let external = try open(tree, sort: false)
        XCTAssertNil(external.level.onMove)
        XCTAssertNil(external.level.onSecondaryClick)
    }

    // MARK: -

    /// The alpha of `image` at a place given as a share of its size.
    private func alpha(of image: NSImage?, x: CGFloat, y: CGFloat) throws -> CGFloat {
        try bitmap(of: XCTUnwrap(image))
            .colorAt(x: Int(x * 100), y: Int(y * 100))?.alphaComponent ?? 0
    }

    /// The left, upper, right and lower edge of what is drawn, in pixels.
    private func ink(of map: NSBitmapImageRep) -> [Int] {
        var xs: [Int] = [], ys: [Int] = []
        for y in 0..<map.pixelsHigh {
            for x in 0..<map.pixelsWide
            where (map.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 {
                xs.append(x)
                ys.append(y)
            }
        }
        return [xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 0, ys.max() ?? 0]
    }

    private func blank(side: Int) throws -> NSBitmapImageRep {
        try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    }

    private func bitmap(of image: NSImage, side: Int = 100) throws -> NSBitmapImageRep {
        let rep = try blank(side: side)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        return rep
    }
}
