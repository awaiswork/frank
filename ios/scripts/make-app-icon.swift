import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Regenerate: swift ios/scripts/make-app-icon.swift ios/Frankly/Assets.xcassets/AppIcon.appiconset/AppIcon.png
//
// frontend/public/favicon.svg geometry (32-unit tile), drawn full-bleed at 1024 with the maskable icon's
// proportions: the tile's content scaled to 61.25% of the canvas and centred.
let side = 1024
let s = CGFloat(side) * 0.6125 / 32
let o = (CGFloat(side) - 32 * s) / 2
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o + x * s, y: o + y * s) }
func rgb(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
// SVG's y axis points down.
ctx.translateBy(x: 0, y: CGFloat(side)); ctx.scaleBy(x: 1, y: -1)

ctx.setFillColor(rgb(0x1B1A15)); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))

ctx.setStrokeColor(rgb(0xF3F0E7)); ctx.setLineWidth(3 * s); ctx.setLineCap(.round)
// M13.1 24 V13 c0-3.1 2.3-4.7 4.8-3.9
let stem = CGMutablePath()
stem.move(to: p(13.1, 24)); stem.addLine(to: p(13.1, 13))
stem.addCurve(to: p(17.9, 9.1), control1: p(13.1, 9.9), control2: p(15.4, 8.3))
// M8.7 15.2 h10
stem.move(to: p(8.7, 15.2)); stem.addLine(to: p(18.7, 15.2))
ctx.addPath(stem); ctx.strokePath()

ctx.setFillColor(rgb(0x63C68C))
ctx.fillEllipse(in: CGRect(x: o + (22.5 - 2.4) * s, y: o + (23 - 2.4) * s, width: 4.8 * s, height: 4.8 * s))

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
precondition(CGImageDestinationFinalize(dest))
