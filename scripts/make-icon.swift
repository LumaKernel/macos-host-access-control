#!/usr/bin/env swift
// アプリアイコンを描いて .iconset に書き出す。scripts/build-app.sh が呼び、iconutil で .icns にする。
// 使い方: scripts/make-icon.swift <出力先.iconset>
// 図柄: 角丸の紺〜青緑の下地に白い盾、盾の中に Wi-Fi の扇。
// SF Symbols はアプリアイコンへの利用が許諾されていないため、図形はすべてここで描く。
// 図柄を変えたら README が載せる docs/icon.png も作り直す（build/AppIcon.iconset/icon_128x128@2x.png をコピー）。
import AppKit

let canvas: CGFloat = 1024

func drawIcon(in ctx: CGContext) {
    // macOS のアイコン格子に合わせ、1024 中 824 の角丸四角を置く。
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let platePath = CGPath(roundedRect: plate, cornerWidth: 185, cornerHeight: 185, transform: nil)
    let space = CGColorSpaceCreateDeviceRGB()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(platePath)
    ctx.setFillColor(CGColor(red: 0.10, green: 0.16, blue: 0.29, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(platePath)
    ctx.clip()
    let background = CGGradient(colorsSpace: space, colors: [
        CGColor(red: 0.12, green: 0.45, blue: 0.55, alpha: 1),
        CGColor(red: 0.09, green: 0.15, blue: 0.30, alpha: 1),
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(background, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    ctx.restoreGState()

    // 盾: 上辺は水平、両肩を丸め、下に向かって尖る。
    let shield = CGMutablePath()
    let top: CGFloat = 790, shoulder: CGFloat = 640, tip: CGFloat = 215
    let left: CGFloat = 282, right: CGFloat = 742, mid: CGFloat = 512
    shield.move(to: CGPoint(x: mid, y: top + 18))
    shield.addCurve(to: CGPoint(x: right, y: top - 20), control1: CGPoint(x: 600, y: top - 22), control2: CGPoint(x: 680, y: top - 2))
    shield.addLine(to: CGPoint(x: right, y: shoulder - 120))
    shield.addCurve(to: CGPoint(x: mid, y: tip), control1: CGPoint(x: right, y: 360), control2: CGPoint(x: 640, y: 262))
    shield.addCurve(to: CGPoint(x: left, y: shoulder - 120), control1: CGPoint(x: 384, y: 262), control2: CGPoint(x: left, y: 360))
    shield.addLine(to: CGPoint(x: left, y: top - 20))
    shield.addCurve(to: CGPoint(x: mid, y: top + 18), control1: CGPoint(x: 344, y: top - 2), control2: CGPoint(x: 424, y: top - 22))
    shield.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: CGColor(gray: 0, alpha: 0.30))
    ctx.addPath(shield)
    ctx.setFillColor(CGColor(gray: 0.97, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Wi-Fi の扇: 中心から 3 本の弧と点。
    let center = CGPoint(x: mid, y: 410)
    let ink = CGColor(red: 0.10, green: 0.22, blue: 0.38, alpha: 1)
    ctx.setStrokeColor(ink)
    ctx.setLineCap(.round)
    ctx.setLineWidth(42)
    let spread: CGFloat = .pi / 4
    for radius in [90.0, 172.0, 254.0] as [CGFloat] {
        ctx.addArc(center: center, radius: radius, startAngle: .pi / 2 - spread, endAngle: .pi / 2 + spread, clockwise: false)
        ctx.strokePath()
    }
    ctx.setFillColor(ink)
    ctx.fillEllipse(in: CGRect(x: center.x - 31, y: center.y - 31, width: 62, height: 62))
}

func png(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    ctx.scaleBy(x: CGFloat(pixels) / canvas, y: CGFloat(pixels) / canvas)
    drawIcon(in: ctx)
    return rep.representation(using: .png, properties: [:])!
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write("使い方: make-icon.swift <出力先.iconset>\n".data(using: .utf8)!)
    exit(2)
}
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
// iconutil が要求するファイル名と画素数の組。
for base in [16, 32, 128, 256, 512] {
    try png(pixels: base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try png(pixels: base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
