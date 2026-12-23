// Renders the Pare app icon: a bold accent "P" on #0B0B0C, with one soft glow.
// swift tools/make-pare-icon.swift <out.png> [size]
import CoreGraphics
import ImageIO
import Foundation
import UniformTypeIdentifiers

let out = CommandLine.arguments[1]
let S = CGFloat(Int(CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "1024")!)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!

func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255,
            alpha: a)
}

// The page.
ctx.setFillColor(c(0x0B0B0C))
ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))

// One soft lift behind the mark.
let glowCenter = CGPoint(x: S * 0.46, y: S * 0.56)
if let glow = CGGradient(colorsSpace: space,
                         colors: [c(0xF0701F, 0.16), c(0xF0701F, 0)] as CFArray,
                         locations: [0, 1]) {
    ctx.drawRadialGradient(glow, startCenter: glowCenter, startRadius: S * 0.02,
                           endCenter: glowCenter, endRadius: S * 0.34, options: [])
}

// A geometric P: a rounded stem with a thick bowl.
let thickness = S * 0.105
let stemX = S * 0.285
let stemTop = S * 0.80
let stemBottom = S * 0.185
let stem = CGPath(roundedRect: CGRect(x: stemX, y: stemBottom, width: thickness,
                                      height: stemTop - stemBottom),
                  cornerWidth: thickness / 2, cornerHeight: thickness / 2, transform: nil)
ctx.addPath(stem)
ctx.setFillColor(c(0xF0701F))
ctx.fillPath()

let bowlCenter = CGPoint(x: S * 0.455, y: S * 0.625)
let bowlRadius = S * 0.175
ctx.setStrokeColor(c(0xF0701F))
ctx.setLineWidth(thickness)
ctx.setLineCap(.round)
ctx.strokeEllipse(in: CGRect(x: bowlCenter.x - bowlRadius, y: bowlCenter.y - bowlRadius,
                             width: bowlRadius * 2, height: bowlRadius * 2))

let image = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL,
                                           UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("wrote", out)
