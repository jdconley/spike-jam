#!/usr/bin/env swift
// Rebuild the launcher artwork from the same cut-paper shapes as the center-court print.
// Run scripts/make-icon.swift from the checkout. Coordinates are in a 1024 pt, y-up square.
import AppKit
import CoreGraphics

let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset")
let navy = CGColor(srgbRed: 0.04, green: 0.045, blue: 0.2, alpha: 1)
let blue = CGColor(srgbRed: 0.045, green: 0.16, blue: 0.95, alpha: 1)
let mint = CGColor(srgbRed: 0.48, green: 0.98, blue: 0.9, alpha: 1)
let pink = CGColor(srgbRed: 1, green: 0.14, blue: 0.44, alpha: 1)
let white = CGColor(gray: 1, alpha: 1)

func icon(_ name: String, background: CGColor, ribbon: CGColor, accent: CGColor, ink: CGColor,
          size: Int = 1024, directory: URL = output) throws {
    guard let g = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { fatalError("No icon context") }
    g.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    g.setFillColor(background)
    g.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
    // A tapered arc and two breaks in the pink comet trail keep the silhouette legible at 40 px.
    g.setFillColor(accent)
    g.move(to: CGPoint(x: -30, y: 110))
    g.addQuadCurve(to: CGPoint(x: 770, y: 840), control: CGPoint(x: 200, y: 780))
    g.addQuadCurve(to: CGPoint(x: -30, y: 110), control: CGPoint(x: 240, y: 590))
    g.fillPath()
    g.setFillColor(ribbon)
    g.move(to: CGPoint(x: 60, y: 38))
    g.addQuadCurve(to: CGPoint(x: 431, y: 754), control: CGPoint(x: 209, y: 364))
    g.addLine(to: CGPoint(x: 834, y: 389))
    g.addQuadCurve(to: CGPoint(x: 60, y: 38), control: CGPoint(x: 417, y: 222))
    g.fillPath()
    for (x, y, length, width) in [(94, 162, 350, 70), (163, 7, 385, 85)] {
        let p = CGPoint(x: x, y: y)
        g.setFillColor(background)
        g.addLines(between: [p, CGPoint(x: x + length, y: y + length - width),
                             CGPoint(x: x + width, y: y)])
        g.fillPath()
    }
    g.setFillColor(accent)
    g.move(to: CGPoint(x: 269, y: 0))
    g.addQuadCurve(to: CGPoint(x: 1050, y: 433), control: CGPoint(x: 876, y: 210))
    g.addQuadCurve(to: CGPoint(x: 269, y: 0), control: CGPoint(x: 940, y: 177))
    g.fillPath()
    g.translateBy(x: 589, y: 578)
    g.rotate(by: 0.24)
    let ball = CGRect(x: -310, y: -310, width: 620, height: 620)
    g.setFillColor(ink)
    g.fillEllipse(in: ball.insetBy(dx: -23, dy: -23))
    g.setFillColor(white)
    g.fillEllipse(in: ball)
    g.addEllipse(in: ball)
    g.clip()
    g.setStrokeColor(ink)
    g.setLineCap(.round)
    g.setLineWidth(31)
    for _ in 0..<3 {
        g.move(to: .zero)
        g.addCurve(to: CGPoint(x: 320, y: -4), control1: CGPoint(x: 92, y: 151), control2: CGPoint(x: 245, y: 108))
        g.move(to: CGPoint(x: 45, y: 53))
        g.addQuadCurve(to: CGPoint(x: 189, y: 256), control: CGPoint(x: 21, y: 202))
        g.strokePath()
        g.rotate(by: 2 * .pi / 3)
    }
    guard let image = g.makeImage(),
          let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { fatalError("Unable to encode icon") }
    try data.write(to: directory.appendingPathComponent(name + ".png"))
}

try icon("AppIcon", background: blue, ribbon: pink, accent: mint, ink: navy)
try icon("AppIcon-Dark", background: navy, ribbon: pink, accent: mint, ink: navy)
try icon("AppIcon-Tinted", background: CGColor(gray: 0.08, alpha: 1), ribbon: CGColor(gray: 0.51, alpha: 1),
         accent: CGColor(gray: 0.80, alpha: 1), ink: CGColor(gray: 0, alpha: 1))

let launch = output.deletingLastPathComponent().appendingPathComponent("LaunchBall.imageset")
for scale in 1...3 {
    try icon("Ball@\(scale)x", background: navy, ribbon: pink, accent: mint, ink: navy,
             size: scale * 128, directory: launch)
}
