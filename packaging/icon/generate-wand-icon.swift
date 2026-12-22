#!/usr/bin/env swift

// Renders wand's app icon, an SF Symbol in white on a rounded indigo square, and
// writes assets/Wand.icns, the one icon file the repo tracks. package.sh copies
// it to Wand.app/Contents/Resources/Wand.icns. Run from the repo root:
//
//     swift packaging/icon/generate-wand-icon.swift
//
// The ten PNGs iconutil packs go to a temporary directory, never into the
// checkout.
//
// Each PNG is drawn into a bitmap context of exactly its pixel size, in sRGB.
// Do not draw through NSImage.lockFocus: it renders at the main display's
// backing scale and tags the PNG with that display's colour profile, so on a
// 2x display every file comes out at twice its nominal size. iconutil still
// exits 0 then, and the .icns it writes lacks the 16 pt and 128 pt images
// (measured 2026-12-22 with `sips -g pixelWidth` and `iconutil -c iconset`).
//
// The symbol's shape comes from the macOS that runs this script, so compare the
// new icon with the committed one before you commit it.

import AppKit
import ImageIO
import UniformTypeIdentifiers

let icns = "assets/Wand.icns"
let symbolName = "wand.and.stars"
let background = NSColor(srgbRed: 0.36, green: 0.22, blue: 0.78, alpha: 1)
let foreground = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

func fail(_ message: String) -> Never {
    fputs("generate-wand-icon: \(message)\n", stderr)
    exit(1)
}

let fm = FileManager.default
let workDir = fm.temporaryDirectory
    .appendingPathComponent("wand-icon-\(UUID().uuidString)")
// iconutil accepts only an input directory named *.iconset.
let iconset = workDir.appendingPathComponent("Wand.iconset").path
try fm.createDirectory(atPath: iconset, withIntermediateDirectories: true)

guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else {
    fail("no sRGB colour space")
}

func renderIcon(pixels: Int, symbolSize: CGSize) -> CGImage {
    let side = CGFloat(pixels)
    let canvas = CGRect(x: 0, y: 0, width: side, height: side)
    guard let ctx = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
        bytesPerRow: 0, space: sRGB,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else {
        fail("no \(pixels) px bitmap context")
    }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx,
                                                  flipped: false)

    // macOS Big Sur convention is ~22.5% of the side length for the corner
    // radius.
    background.setFill()
    NSBezierPath(roundedRect: canvas, xRadius: side * 0.225,
                 yRadius: side * 0.225).fill()

    // The symbol's point size is 65% of the side. Larger and it hugs the
    // edges; smaller and it looks lost in the canvas.
    let config = NSImage.SymbolConfiguration(pointSize: side * 0.65,
                                             weight: .regular)
        .applying(.preferringMonochrome())
    guard let symbol = NSImage(systemSymbolName: symbolName,
                               accessibilityDescription: nil)?
        .withSymbolConfiguration(config)
    else {
        fail("no SF Symbol \(symbolName)")
    }

    // In a layer of its own, `sourceAtop` paints only where the symbol has
    // alpha, not the square below it.
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    // The light and the dark appearance fill opposite ends of this symbol's
    // wand (measured on macOS 26.7.3, 2026-12-22). Fix one, or the icon follows
    // the setting of the Mac that runs this.
    NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
        symbol.draw(in: CGRect(x: (side - symbolSize.width) / 2,
                               y: (side - symbolSize.height) / 2,
                               width: symbolSize.width,
                               height: symbolSize.height))
    }
    foreground.setFill()
    canvas.fill(using: .sourceAtop)
    ctx.endTransparencyLayer()

    guard let image = ctx.makeImage() else {
        fail("no image from the \(pixels) px context")
    }
    return image
}

func writePNG(_ image: CGImage, path: String) {
    let url = URL(fileURLWithPath: path) as CFURL
    guard let dest = CGImageDestinationCreateWithURL(
        url, UTType.png.identifier as CFString, 1, nil)
    else {
        fail("cannot open \(path) for writing")
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        fail("cannot encode \(path)")
    }
}

// The icon is redrawn at every pixel size, not downscaled from one master.
//
// `symbol` is the `size` that AppKit gives the symbol image in a process without
// a display. Do not read `size` here: it depends on the main display's backing
// scale, so the symbol would move by up to a pixel from one Mac to another
// (measured 2026-12-22: 823 x 737 at 1024 px without a display, 823 x 736 on a
// 2x display).
let renders: [(pixels: Int, symbol: CGSize, names: [String])] = [
    (16,   CGSize(width: 14,  height: 13),  ["16x16"]),
    (32,   CGSize(width: 26,  height: 23),  ["16x16@2x", "32x32"]),
    (64,   CGSize(width: 53,  height: 47),  ["32x32@2x"]),
    (128,  CGSize(width: 103, height: 93),  ["128x128"]),
    (256,  CGSize(width: 206, height: 184), ["128x128@2x", "256x256"]),
    (512,  CGSize(width: 412, height: 369), ["256x256@2x", "512x512"]),
    (1024, CGSize(width: 823, height: 737), ["512x512@2x"]),
]
for render in renders {
    let image = renderIcon(pixels: render.pixels, symbolSize: render.symbol)
    for name in render.names {
        writePNG(image, path: "\(iconset)/icon_\(name).png")
    }
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset, "-o", icns]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    fail("iconutil exited \(iconutil.terminationStatus)")
}

try fm.removeItem(at: workDir)

print("wrote \(icns)")
