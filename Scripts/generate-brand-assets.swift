#!/usr/bin/env swift

// Regenerates every FGplay brand asset from the masters that
// Scripts/brand/logos.py draws.
//
//   python3 Scripts/brand/logos.py <masters>
//   swift Scripts/generate-brand-assets.swift <masters> <repo-root>
//
// There are three logos: "hero" is the app's own icon and "grass" and
// "letters" are the ones the player can choose instead. iOS gets full-bleed
// squares (the system applies its own mask) in the normal, dark and tinted
// Home Screen appearances. macOS has no system mask, so its icon is the
// artwork clipped to the macOS squircle on the 824/1024 grid with the standard
// drop shadow. Launch and in-app marks reuse the squircle tile.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum BrandAssetError: Error {
    case usage
    case sourceUnreadable
    case contextCreation
    case destinationCreation(URL)
    case destinationWrite(URL)
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func makeContext(_ size: Int, opaque: Bool = false) throws -> CGContext {
    let alphaInfo: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
    guard let context = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: sRGB,
        bitmapInfo: alphaInfo.rawValue
    ) else { throw BrandAssetError.contextCreation }
    context.interpolationQuality = .high
    return context
}

func write(_ image: CGImage, to url: URL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    guard let destination = CGImageDestinationCreateWithURL(
        url as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else { throw BrandAssetError.destinationCreation(url) }
    CGImageDestinationAddImage(destination, image, [
        kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGInterlaceType: 0]
    ] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
        throw BrandAssetError.destinationWrite(url)
    }
}

/// Continuous-corner superellipse close to the Apple icon outline.
func squircle(in rect: CGRect, exponent: Double = 5) -> CGPath {
    let path = CGMutablePath()
    let steps = 1440
    let a = rect.width / 2
    let b = rect.height / 2
    for step in 0...steps {
        let t = Double(step) / Double(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = rect.midX + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / exponent)
        let y = rect.midY + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / exponent)
        if step == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
    }
    path.closeSubpath()
    return path
}

func square(_ source: CGImage, size: Int) throws -> CGImage {
    let context = try makeContext(size, opaque: true)
    context.draw(source, in: CGRect(x: 0, y: 0, width: size, height: size))
    return context.makeImage()!
}

/// The artwork clipped to a squircle occupying `tileFraction` of the canvas.
func tile(_ source: CGImage, size: Int, tileFraction: Double, shadow: Bool) throws -> CGImage {
    let context = try makeContext(size)
    let side = Double(size) * tileFraction
    let origin = (Double(size) - side) / 2
    let rect = CGRect(x: origin, y: origin + (shadow ? Double(size) * 0.008 : 0), width: side, height: side)
    let outline = squircle(in: rect)
    if shadow {
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -Double(size) * 0.012),
            blur: Double(size) * 0.024,
            color: CGColor(gray: 0, alpha: 0.38)
        )
        context.addPath(outline)
        context.setFillColor(CGColor(red: 0.03, green: 0.02, blue: 0.22, alpha: 1))
        context.fillPath()
        context.restoreGState()
    }
    context.saveGState()
    context.addPath(outline)
    context.clip()
    context.draw(source, in: rect)
    // A hairline inner edge keeps the tile readable on dark Docks.
    context.addPath(outline)
    context.setStrokeColor(CGColor(gray: 1, alpha: 0.10))
    context.setLineWidth(max(1, Double(size) * 0.004))
    context.strokePath()
    context.restoreGState()
    return context.makeImage()!
}

/// Halves repeatedly before the final resample so small sizes stay crisp.
func downscale(_ image: CGImage, to size: Int) throws -> CGImage {
    var current = image
    while current.width / 2 >= size, current.width / 2 > 0, current.width != size {
        let next = current.width / 2
        let context = try makeContext(next)
        context.draw(current, in: CGRect(x: 0, y: 0, width: next, height: next))
        current = context.makeImage()!
    }
    guard current.width != size else { return current }
    let context = try makeContext(size)
    context.draw(current, in: CGRect(x: 0, y: 0, width: size, height: size))
    return context.makeImage()!
}

guard CommandLine.arguments.count == 3 else { throw BrandAssetError.usage }
let mastersURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let rootURL = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
func asset(_ path: String) -> URL { rootURL.appendingPathComponent(path) }

func master(_ name: String) throws -> CGImage {
    let url = mastersURL.appendingPathComponent("\(name).png")
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw BrandAssetError.sourceUnreadable
    }
    return try square(image, size: 1024)
}

func writeContents(_ images: [[String: Any]], in folder: String) throws {
    let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
    let data = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    try (data + Data("\n".utf8)).write(to: asset("\(folder)/Contents.json"))
}

let iosAssets = "IOSResources/Assets.xcassets"
let macAssets = "MacResources/Assets.xcassets"
let sharedAssets = "Sources/FGDesignShared/FGDesign.xcassets"

// The asset names match `AppLogo` in PlayerCore.
for (logo, suffix) in [("hero", ""), ("grass", "Grass"), ("letters", "Letters")] {
    let artwork = try master(logo)

    let iosIcon = "\(iosAssets)/AppIcon\(suffix).appiconset"
    var images: [[String: Any]] = []
    for appearance in ["", "dark", "tinted"] {
        let file = "AppIcon-1024" + (appearance.isEmpty ? "" : "-\(appearance)") + ".png"
        try write(
            appearance.isEmpty ? artwork : try master("\(logo)-\(appearance)"),
            to: asset("\(iosIcon)/\(file)")
        )
        var entry: [String: Any] = [
            "filename": file, "idiom": "universal", "platform": "ios", "size": "1024x1024"
        ]
        if !appearance.isEmpty {
            entry["appearances"] = [["appearance": "luminosity", "value": appearance]]
        }
        images.append(entry)
    }
    try writeContents(images, in: iosIcon)

    // The logo inside the app, on both platforms.
    let mark = try downscale(try tile(artwork, size: 1024, tileFraction: 1, shadow: false), to: 512)
    let markSet = "\(sharedAssets)/FGLogo\(suffix.isEmpty ? "Hero" : suffix).imageset"
    try write(mark, to: asset("\(markSet)/logo.png"))
    try writeContents([["filename": "logo.png", "idiom": "universal"]], in: markSet)

    // The Dock icon.
    let macMaster = try tile(artwork, size: 1024, tileFraction: 824.0 / 1024.0, shadow: true)
    if suffix.isEmpty {
        for size in [16, 32, 64, 128, 256, 512, 1024] {
            try write(try downscale(macMaster, to: size), to: asset("\(macAssets)/AppIcon.appiconset/AppIcon-\(size).png"))
        }
        try write(artwork, to: asset("Resources/Brand/AppLogo-1024.png"))
    } else {
        let dockSet = "\(macAssets)/FGDockIcon\(suffix).imageset"
        try write(try downscale(macMaster, to: 512), to: asset("\(dockSet)/dock.png"))
        try writeContents([["filename": "dock.png", "idiom": "universal"]], in: dockSet)
    }
}

print("Brand assets generated from \(mastersURL.path)")
