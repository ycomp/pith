// Renders the Kiln app icon: a geometric "p" with an orange core, on warm ink.
// swift tools/make-kiln-icon.swift <out.png> [size]
import CoreGraphics
import ImageIO
import Foundation
import UniformTypeIdentifiers

let out = CommandLine.arguments[1]
let S = CGFloat(Int(CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "1024")!)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
// Background: warm ink with a faint top light.
let bg = CGGradient(colorsSpace: space, colors: [c(0x2A2620), c(0x16140F)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: S), end: CGPoint(x: 0, y: 0), options: [])

// A geometric lowercase "p": a cream ring with a stem, and an orange core in the bowl (the pith).
let bowl = CGPoint(x: S * 0.54, y: S * 0.56)
let R = S * 0.205          // ring center-line radius
let T = S * 0.085          // stroke thickness
let cream = c(0xF5F3EE)
ctx.setStrokeColor(cream)
ctx.setLineWidth(T)
ctx.strokeEllipse(in: CGRect(x: bowl.x - R, y: bowl.y - R, width: R * 2, height: R * 2))
// Stem: from the top of the bowl's left side down past the baseline, rounded at the foot.
let stemX = bowl.x - R
let stem = CGPath(roundedRect: CGRect(x: stemX - T / 2, y: S * 0.17, width: T, height: bowl.y + R * 0.0 - S * 0.17 + R * 0.0 + T / 2),
                  cornerWidth: T / 2, cornerHeight: T / 2, transform: nil)
ctx.addPath(stem); ctx.setFillColor(cream); ctx.fillPath()
ctx.fill(CGRect(x: stemX - T / 2, y: bowl.y - T, width: T, height: R))
// The core.
let coreR = S * 0.072
let g = CGGradient(colorsSpace: space, colors: [c(0xF59A4A), c(0xD4540F)] as CFArray, locations: [0, 1])!
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: bowl.x - coreR, y: bowl.y - coreR, width: coreR * 2, height: coreR * 2)); ctx.clip()
ctx.drawRadialGradient(g, startCenter: CGPoint(x: bowl.x - coreR * 0.3, y: bowl.y + coreR * 0.3), startRadius: 0, endCenter: bowl, endRadius: coreR, options: [.drawsAfterEndLocation])
ctx.restoreGState()

let img = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, img, nil)
CGImageDestinationFinalize(dest)
print("wrote", out)
