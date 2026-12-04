// From native/, regenerate the icon with:
// swift Assets/MakeIcon.swift .build/WhatStickers.iconset
// iconutil -c icns .build/WhatStickers.iconset -o Assets/WhatStickers.icns

import CoreGraphics
import Foundation
import ImageIO

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func color(_ hex: UInt32) -> CGColor {
  CGColor(
    red: CGFloat((hex >> 16) & 255) / 255,
    green: CGFloat((hex >> 8) & 255) / 255,
    blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func drawIcon(size: Int, to url: URL) {
  let canvas = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  canvas.translateBy(x: 0, y: CGFloat(size))
  canvas.scaleBy(x: CGFloat(size) / 128, y: -CGFloat(size) / 128)

  let green = color(0x176652)
  canvas.setFillColor(green)
  canvas.addPath(CGPath(roundedRect: CGRect(x: 8, y: 8, width: 112, height: 112),
                        cornerWidth: 25, cornerHeight: 25, transform: nil))
  canvas.fillPath()

  let sticker = CGMutablePath()
  sticker.move(to: CGPoint(x: 44, y: 30))
  sticker.addLine(to: CGPoint(x: 84, y: 30))
  sticker.addQuadCurve(to: CGPoint(x: 98, y: 44), control: CGPoint(x: 98, y: 30))
  sticker.addLine(to: CGPoint(x: 98, y: 72))
  sticker.addLine(to: CGPoint(x: 72, y: 98))
  sticker.addLine(to: CGPoint(x: 44, y: 98))
  sticker.addQuadCurve(to: CGPoint(x: 30, y: 84), control: CGPoint(x: 30, y: 98))
  sticker.addLine(to: CGPoint(x: 30, y: 44))
  sticker.addQuadCurve(to: CGPoint(x: 44, y: 30), control: CGPoint(x: 30, y: 30))
  sticker.closeSubpath()
  canvas.setFillColor(color(0xFFF9EA))
  canvas.addPath(sticker)
  canvas.fillPath()

  let fold = CGMutablePath()
  fold.move(to: CGPoint(x: 72, y: 98))
  fold.addLine(to: CGPoint(x: 72, y: 84))
  fold.addQuadCurve(to: CGPoint(x: 84, y: 72), control: CGPoint(x: 72, y: 72))
  fold.addLine(to: CGPoint(x: 98, y: 72))
  fold.closeSubpath()
  canvas.setFillColor(color(0xA9DCCA))
  canvas.addPath(fold)
  canvas.fillPath()

  canvas.setStrokeColor(green)
  canvas.setLineWidth(7)
  canvas.setLineCap(.round)
  for (x, height): (CGFloat, CGFloat) in [(48, 10), (62, 29), (76, 17)] {
    canvas.move(to: CGPoint(x: x, y: 59 - height / 2))
    canvas.addLine(to: CGPoint(x: x, y: 59 + height / 2))
  }
  canvas.strokePath()

  let png = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
  CGImageDestinationAddImage(png, canvas.makeImage()!, nil)
  precondition(CGImageDestinationFinalize(png), "Could not write \(url.lastPathComponent)")
}

for side in [16, 32, 128, 256, 512] {
  drawIcon(size: side, to: folder.appendingPathComponent("icon_\(side)x\(side).png"))
  drawIcon(size: side * 2, to: folder.appendingPathComponent("icon_\(side)x\(side)@2x.png"))
}
