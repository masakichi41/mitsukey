// 使い方: swift scripts/make-icon.swift <文字> <出力.tiff>
// 塗りつぶしに文字を抜く Apple 日本語入力のアイコンと区別できるよう、枠線の中に文字を描く
import AppKit

let text = CommandLine.arguments[1] as NSString
let out = CommandLine.arguments[2]
let size = NSSize(width: 22, height: 16)
let image = NSImage(size: size)
for scale in [1, 2] {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 22 * scale, pixelsHigh: 16 * scale, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.black.setStroke()
    let frame = NSBezierPath(
        roundedRect: NSRect(origin: .zero, size: size).insetBy(dx: 0.75, dy: 0.75), xRadius: 4.3, yRadius: 4.3)
    frame.lineWidth = 1.5
    frame.stroke()
    // 色はシステムがメニューバーに合わせて変更する（Info.plist の TISIconIsTemplate）
    let look: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: NSColor.black,
    ]
    let s = text.size(withAttributes: look)
    text.draw(at: NSPoint(x: (22 - s.width) / 2, y: (16 - s.height) / 2), withAttributes: look)
    image.addRepresentation(rep)
}
try image.tiffRepresentation!.write(to: URL(fileURLWithPath: out))
