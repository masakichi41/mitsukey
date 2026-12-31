// 使い方: swift scripts/make-app-icon.swift <出力先の .iconset フォルダ>
// フォントの使用条件に抵触しないよう、文字を使わずに3つの文節を図形で表す
import AppKit

func draw(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    func color(_ hex: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255,
            alpha: a)
    }
    func shadow(_ y: CGFloat, _ blur: CGFloat, _ a: CGFloat) {
        let s = NSShadow()
        s.shadowOffset = NSSize(width: 0, height: y * CGFloat(px) / 1024)
        s.shadowBlurRadius = blur * CGFloat(px) / 1024
        s.shadowColor = color(0x0B1420, a)
        s.set()
    }

    // Apple のアイコンテンプレートの寸法（1024 のうち 824、角丸 185）
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    shadow(-10, 24, 0.3)
    color(0xF4F1EA).setFill()
    body.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0xFBF9F4), ending: color(0xE6E1D6))!.draw(in: body, angle: -90)

    // 小さいサイズでも3つに見えるよう、間隔を広めに取る
    let h: CGFloat = 240
    let y: CGFloat = 440
    let w: [CGFloat] = [150, 252, 150]
    let gap: CGFloat = 38
    var x = (1024 - w.reduce(0, +) - gap * 2) / 2
    for i in 0..<3 {
        let isChosen = i == 1
        let r = NSRect(x: x, y: y, width: w[i], height: h)
        let key = NSBezierPath(roundedRect: r, xRadius: 54, yRadius: 54)
        NSGraphicsContext.saveGraphicsState()
        shadow(-12, 20, isChosen ? 0.32 : 0.18)
        (isChosen ? color(0xE4502B) : color(0x2B3A4F)).setFill()
        key.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(
            starting: isChosen ? color(0xF26A41) : color(0x40536E), ending: isChosen ? color(0xDB4420) : color(0x263448)
        )!.draw(in: key, angle: -90)
        // 未確定文字列の下線
        let t: CGFloat = isChosen ? 44 : 18
        (isChosen ? color(0xDB4420) : color(0x2B3A4F)).setFill()
        NSBezierPath(
            roundedRect: NSRect(x: x + 6, y: 366 - t / 2, width: w[i] - 12, height: t), xRadius: t / 2, yRadius: t / 2
        ).fill()
        x += w[i] + gap
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    for k in [1, 2] {
        try draw(s * k).representation(using: .png, properties: [:])!.write(
            to: out.appendingPathComponent("icon_\(s)x\(s)\(k == 2 ? "@2x" : "").png"))
    }
}
