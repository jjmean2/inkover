import AppKit

/// 화면에 보이는 원본을 읽어 간격, 색, 대비를 잰다. 잘라내거나 가린 내용은 읽을 수 없다.
public struct Inspector {
    let bitmap: Bitmap
    /// 비트맵이 놓인 이미지 좌표
    let area: CGRect
    let colorSpace: CGColorSpace

    private func index(_ p: CGPoint) -> (x: Int, y: Int)? {
        area.contains(p) ? (Int((p.x - area.minX).rounded(.down)), Int((p.y - area.minY).rounded(.down))) : nil
    }

    /// `p` 에서 같은 색이 이어지는 끝에서 끝까지
    public func gap(at p: CGPoint, vertical: Bool) -> Span? {
        guard let (x, y) = index(p) else { return nil }
        let start = bitmap[x, y]
        func walk(_ step: Int) -> Int {
            var n = vertical ? y : x
            while (0..<(vertical ? bitmap.height : bitmap.width)).contains(n + step),
                  bitmap[vertical ? x : n + step, vertical ? n + step : y].isSimilar(to: start) { n += step }
            return n
        }
        let low = CGFloat(walk(-1)), high = CGFloat(walk(1) + 1)
        // 선이 픽셀 가운데를 지나게 한다.
        return vertical
            ? Span(CGPoint(x: area.minX + CGFloat(x) + 0.5, y: area.minY + low), CGPoint(x: area.minX + CGFloat(x) + 0.5, y: area.minY + high))
            : Span(CGPoint(x: area.minX + low, y: area.minY + CGFloat(y) + 0.5), CGPoint(x: area.minX + high, y: area.minY + CGFloat(y) + 0.5))
    }

    public func color(at p: CGPoint) -> InkColor? { index(p).map { ink(bitmap[$0.x, $0.y]) } }

    /// 둘레 20×20 픽셀에서 배경과 가장 대비되는 색
    public func textColor(near p: CGPoint) -> InkColor? {
        contrast(in: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20))?.foreground
    }

    public func average(in rect: CGRect) -> InkColor? {
        var r = 0.0, g = 0.0, b = 0.0, a = 0.0, n = 0.0
        for p in samples(rect) { r += Double(p.r); g += Double(p.g); b += Double(p.b); a += Double(p.a); n += 1 }
        guard n > 0 else { return nil }
        func byte(_ v: Double) -> UInt8 { UInt8((v / n).rounded()) }
        return ink(Bitmap.Pixel(r: byte(r), g: byte(g), b: byte(b), a: byte(a)))
    }

    /// 가장 흔한 색을 배경으로, 그것과 가장 대비되는 색을 글자로 본 WCAG 명도 대비
    public func contrast(in rect: CGRect) -> (ratio: CGFloat, foreground: InkColor, background: InkColor)? {
        let pixels = samples(rect)
        guard let common = Bitmap.dominant(pixels)?.color else { return nil }
        let background = ink(common)
        var seen: Set<UInt32> = []
        var best = (ratio: CGFloat(1), color: background)
        for p in pixels where seen.insert(UInt32(p.r) << 16 | UInt32(p.g) << 8 | UInt32(p.b)).inserted {
            let color = ink(p), ratio = color.contrast(with: background)
            if ratio > best.ratio { best = (ratio, color) }
        }
        return (best.ratio, best.color, background)
    }

    /// 영역의 픽셀. 크면 고르게 건너뛰어 6만 개 안팎만 본다.
    private func samples(_ rect: CGRect) -> [Bitmap.Pixel] {
        let r = rect.integral.intersection(area)
        guard !r.isNull, !r.isEmpty else { return [] }
        let box = PixelBox(r.offsetBy(dx: -area.minX, dy: -area.minY))
        let step = max(Int((r.width * r.height / 60_000).squareRoot().rounded(.up)), 1)
        return stride(from: box.top, to: box.bottom, by: step).flatMap { y in
            stride(from: box.left, to: box.right, by: step).map { bitmap[$0, y] }
        }
    }

    private func ink(_ p: Bitmap.Pixel) -> InkColor {
        let a = CGFloat(p.a) / 255
        let parts = [p.r, p.g, p.b].map { a > 0 ? min(CGFloat($0) / 255 / a, 1) : 0 } + [a]
        guard let space = NSColorSpace(cgColorSpace: colorSpace),
              let c = NSColor(colorSpace: space, components: parts, count: 4).usingColorSpace(.sRGB)
        else { return InkColor(red: parts[0], green: parts[1], blue: parts[2], alpha: a) }
        return InkColor(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: a)
    }
}

/// 색을 글로 적는 방식
public enum ColorFormat: String, CaseIterable {
    case hex, plainHex, rgb, oklch

    public func string(_ c: InkColor) -> String {
        let rgb = [c.red, c.green, c.blue].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        let hex = rgb.map { String(format: "%02X", $0) }.joined()
        switch self {
        case .hex: return "#" + hex
        case .plainHex: return hex
        case .rgb: return "rgb(\(rgb[0]), \(rgb[1]), \(rgb[2]))"
        case .oklch:
            let (l, chroma, hue) = c.oklch
            return String(format: "oklch(%.1f%% %.3f %.1f)", l * 100, chroma, hue)
        }
    }
}

extension InkColor {
    private var linear: [CGFloat] {
        [red, green, blue].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
    }

    /// WCAG 상대 휘도
    var luminance: CGFloat { 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2] }

    /// WCAG 명도 대비 (1~21)
    public func contrast(with o: InkColor) -> CGFloat {
        (max(luminance, o.luminance) + 0.05) / (min(luminance, o.luminance) + 0.05)
    }

    var oklch: (l: CGFloat, c: CGFloat, h: CGFloat) {
        let (r, g, b) = (linear[0], linear[1], linear[2])
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let x = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let y = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let c = hypot(x, y)
        // 무채색은 색상각이 의미가 없다.
        let hue = c < 0.0005 ? 0 : atan2(y, x) * 180 / .pi
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, c, hue < 0 ? hue + 360 : hue)
    }
}
