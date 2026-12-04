// Marks the app icon of Blablabla Dev: an amber band reading "DEV" across the
// bottom of each PNG of an .iconset, edited in place. bundle.sh runs it for every
// build not signed "Blablabla Release", so a test build never looks like the
// installed app in Finder, the Dock, ⌘-Tab or System Settings.
//
//   swift scripts/dev-icon.swift <AppIcon.iconset>
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Failure: Error, CustomStringConvertible { let description: String }

let args = CommandLine.arguments
guard args.count == 2 else {
    FileHandle.standardError.write(Data("usage: swift dev-icon.swift <AppIcon.iconset>\n".utf8))
    exit(2)
}

/// The box (in pixels, origin bottom left) where the icon is opaque: the artwork
/// sits inside a transparent margin, and the band belongs to the artwork.
func opaqueBox(_ bytes: UnsafePointer<UInt8>, width: Int, height: Int, rowBytes: Int) -> CGRect {
    var minX = width, minY = height, maxX = -1, maxY = -1
    for row in 0..<height {
        for x in 0..<width where bytes[row * rowBytes + x * 4 + 3] > 127 {
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, row); maxY = max(maxY, row)
        }
    }
    guard maxX >= 0 else { return CGRect(x: 0, y: 0, width: width, height: height) }
    // Rows count from the top in memory, from the bottom in the context.
    return CGRect(x: minX, y: height - 1 - maxY, width: maxX - minX + 1, height: maxY - minY + 1)
}

func mark(_ url: URL) throws {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw Failure(description: "\(url.lastPathComponent): not an image")
    }
    // At the PNG's own pixel size: iconutil checks each size against its name.
    let width = image.width, height = image.height
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw Failure(description: "\(url.lastPathComponent): no bitmap context")
    }
    let full = CGRect(x: 0, y: 0, width: width, height: height)
    context.draw(image, in: full)
    let box = opaqueBox(context.data!.assumingMemoryBound(to: UInt8.self),
                        width: width, height: height, rowBytes: context.bytesPerRow)

    // Thicker on the small sizes (Finder lists, System Settings), where the
    // band's colour is what tells the two apps apart.
    let band = (box.height * (box.height < 100 ? 0.36 : 0.25)).rounded()
    let bandRect = CGRect(x: box.minX, y: box.minY, width: box.width, height: band)
    // Only where the icon is already painted: the band follows its rounded corners.
    context.setBlendMode(.sourceAtop)
    context.setFillColor(CGColor(srgbRed: 1, green: 0.72, blue: 0.0, alpha: 1))
    context.fill(bandRect)
    context.setFillColor(CGColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 0.35))
    context.fill(CGRect(x: box.minX, y: bandRect.maxY - max(1, (band * 0.04).rounded()),
                        width: box.width, height: max(1, (band * 0.04).rounded())))
    context.setBlendMode(.normal)

    // Below a few pixels the letters are a smudge: the colour alone says it.
    if band >= 8 {
        // The system font at its heaviest weight.
        let size = band * 0.78
        let system = CTFontCreateUIFontForLanguage(.system, size, nil)!
        let black = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(system), [
            kCTFontTraitsAttribute: [kCTFontWeightTrait: 0.62],
        ] as CFDictionary)
        let heavy = CTFontCreateWithFontDescriptor(black, size, nil)
        let text = NSAttributedString(string: "DEV", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): heavy,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                CGColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1),
            NSAttributedString.Key(kCTKernAttributeName as String): band * 0.08,
        ])
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        // Centred on the letters' own outline, not the font's line height.
        context.textPosition = CGPoint(x: bandRect.midX - bounds.midX,
                                       y: bandRect.midY - bounds.midY)
        CTLineDraw(line, context)
    }

    guard let marked = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw Failure(description: "\(url.lastPathComponent): can't write")
    }
    CGImageDestinationAddImage(destination, marked, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw Failure(description: "\(url.lastPathComponent): can't write")
    }
}

do {
    let folder = URL(fileURLWithPath: args[1], isDirectory: true)
    let pngs = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "png" }
    guard !pngs.isEmpty else { throw Failure(description: "\(folder.path): no PNG") }
    for png in pngs { try mark(png) }
} catch {
    FileHandle.standardError.write(Data("dev-icon: \(error)\n".utf8))
    exit(1)
}
