// Рисует Resources/AppIcon.icns: iPhone, по экрану которого прошёлся скребок.
//   swift Scripts/make-icon.swift [папка для PNG-превью]
import AppKit

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func gradient(_ c: CGContext, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
    c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

/// Четырёхлучевая искра.
func sparkle(_ center: CGPoint, _ r: CGFloat) -> CGPath {
    let p = CGMutablePath(), k = r * 0.16
    p.move(to: CGPoint(x: center.x, y: center.y + r))
    for (end, control) in [((r, 0), (k, k)), ((0, -r), (k, -k)), ((-r, 0), (-k, -k)), ((0, r), (-k, k))] as [((CGFloat, CGFloat), (CGFloat, CGFloat))] {
        p.addQuadCurve(to: CGPoint(x: center.x + end.0, y: center.y + end.1), control: CGPoint(x: center.x + control.0, y: center.y + control.1))
    }
    p.closeSubpath()
    return p
}

/// Всё в координатах холста 1024; `small` — без мелочей, которые в 16–32 px превращаются в грязь.
func draw(_ c: CGContext, small: Bool) {
    // Подложка по сетке macOS: 824 из 1024, с тенью.
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824), shape = rounded(plate, 186)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: rgb(0x000000, 0.3))
    c.addPath(shape)
    c.setFillColor(rgb(0x1E6BFF))
    c.fillPath()
    c.restoreGState()
    c.addPath(shape)
    c.clip()
    gradient(c, [rgb(0x35D0E8), rgb(0x1E6BFF), rgb(0x4B2FE0)], from: CGPoint(x: 200, y: 924), to: CGPoint(x: 820, y: 100))

    // iPhone.
    c.translateBy(x: 512, y: 512)
    c.rotate(by: -0.14)
    let body = CGRect(x: -178, y: -318, width: 356, height: 636)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: rgb(0x0A1260, 0.5))
    c.addPath(rounded(body, 74))
    c.setFillColor(rgb(0x0E1440))
    c.fillPath()
    c.restoreGState()
    let screen = body.insetBy(dx: 24, dy: 24)
    c.saveGState()
    c.addPath(rounded(screen, 52))
    c.clip()

    // Ниже скребка — ещё не убранные фото.
    c.setFillColor(rgb(0x26307A))
    c.fill(screen)
    let tiles = [0xFFB547, 0xFF6B6B, 0x8C7BFF, 0x36C98F, 0xFF8FB8, 0x4FB3FF, 0xFFD166, 0x9BE15D, 0xFF7F50]
    let columns = small ? 2 : 3, gap: CGFloat = small ? 20 : 12
    let side = (screen.width - gap * CGFloat(columns + 1)) / CGFloat(columns)
    for row in 0..<8 {
        for column in 0..<columns {
            let r = CGRect(x: screen.minX + gap + CGFloat(column) * (side + gap), y: screen.minY + gap + CGFloat(row) * (side + gap), width: side, height: side)
            c.addPath(rounded(r, small ? 20 : 14))
            c.setFillColor(rgb(tiles[(row * 4 + column * 2) % tiles.count]))
            c.fillPath()
        }
    }

    // Выше — чисто.
    let left = CGPoint(x: screen.minX - 20, y: -96), right = CGPoint(x: screen.maxX + 20, y: 34)
    let clean = CGMutablePath()
    clean.addLines(between: [left, right, CGPoint(x: right.x, y: screen.maxY + 9), CGPoint(x: left.x, y: screen.maxY + 9)])
    clean.closeSubpath()
    c.addPath(clean)
    c.clip()
    gradient(c, [rgb(0xFFFFFF), rgb(0xCFF3FF)], from: CGPoint(x: 0, y: screen.maxY), to: CGPoint(x: 0, y: -90))
    c.restoreGState()

    // Искры на чистом экране.
    c.setFillColor(rgb(0x1E8BFF))
    c.addPath(sparkle(CGPoint(x: -14, y: 158), small ? 112 : 92))
    if !small { c.addPath(sparkle(CGPoint(x: 84, y: 66), 38)) }
    c.fillPath()

    // Скребок: резинка по границе и ручка.
    c.saveGState()
    c.translateBy(x: 0, y: -31)
    c.rotate(by: atan2(right.y - left.y, right.x - left.x))
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: rgb(0x0A1260, 0.55))
    c.setFillColor(rgb(0xFFFFFF))
    c.addPath(rounded(CGRect(x: -232, y: -34, width: 464, height: small ? 72 : 58), 24))
    c.fillPath()
    c.setShadow(offset: .zero, blur: 0, color: nil)
    c.setFillColor(rgb(0x1B2458))
    c.addPath(rounded(CGRect(x: -232, y: small ? 10 : 8, width: 464, height: small ? 28 : 16), 8))
    c.fillPath()
    c.restoreGState()
}

func image(_ pixels: Int) -> Data {
    let c = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    draw(c, small: pixels <= 64)
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = fm.temporaryDirectory.appending(path: "WipeWipe-\(UUID().uuidString).iconset")
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: iconset) }
for points in [16, 32, 128, 256, 512] {
    try image(points).write(to: iconset.appending(path: "icon_\(points)x\(points).png"))
    try image(points * 2).write(to: iconset.appending(path: "icon_\(points)x\(points)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(filePath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", iconset.path, "-o", root.appending(path: "Resources/AppIcon.icns").path]
try tool.run()
tool.waitUntilExit()
guard tool.terminationStatus == 0 else { fatalError("iconutil: \(tool.terminationStatus)") }
if CommandLine.arguments.count > 1 {
    for pixels in [1024, 128, 64, 32] {
        try image(pixels).write(to: URL(filePath: CommandLine.arguments[1]).appending(path: "icon-\(pixels).png"))
    }
}
