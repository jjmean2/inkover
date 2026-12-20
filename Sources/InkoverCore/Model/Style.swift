import AppKit

/// 모든 주석이 함께 쓰는 모양
public struct Style: Equatable {
    public var color: InkColor
    /// 굵기·글자 크기·효과 세기를 함께 정하는 값. `sizes` 범위에서 연속으로 바뀐다.
    public var size: CGFloat
    /// 사각형과 원의 안쪽
    public var fill = Fill.none
    public var isDashed = false

    public enum Fill: CaseIterable {
        case none, translucent, solid
    }

    public static let sizes: ClosedRange<CGFloat> = 0...4

    public init(color: InkColor = .red, size: CGFloat = 2) {
        self.color = color
        self.size = size
    }

    public func lineWidth(scale: CGFloat) -> CGFloat { pick([2, 3, 4, 7, 11], scale) }
    public func fontSize(scale: CGFloat) -> CGFloat { pick(Self.fontSizes, scale) }
    private static let fontSizes: [CGFloat] = [13, 17, 22, 32, 48]

    /// `fontSize(scale: 1)` 이 `points` 가 되는 크기. 범위를 벗어나면 양 끝으로 맞춘다.
    static func size(forFontSize points: CGFloat) -> CGFloat {
        guard points > fontSizes[0] else { return sizes.lowerBound }
        for i in 1..<fontSizes.count where points <= fontSizes[i] {
            return CGFloat(i - 1) + (points - fontSizes[i - 1]) / (fontSizes[i] - fontSizes[i - 1])
        }
        return sizes.upperBound
    }

    public func badgeRadius(scale: CGFloat) -> CGFloat { pick([9, 11, 14, 19, 27], scale) }
    public func effectSize(scale: CGFloat) -> CGFloat { pick([5, 7, 10, 14, 20], scale) }

    public func font(scale: CGFloat) -> NSFont {
        .systemFont(ofSize: fontSize(scale: scale), weight: .semibold)
    }

    /// 화살촉 길이. 짧은 화살표에서는 화살표 길이를 넘지 않는다.
    func arrowHead(length: CGFloat, scale: CGFloat) -> CGFloat {
        min(lineWidth(scale: scale) * 3 + 6 * scale, length)
    }

    /// 크기 0, 1, 2… 에 해당하는 값 사이를 직선으로 잇는다.
    private func pick(_ values: [CGFloat], _ scale: CGFloat) -> CGFloat {
        let t = min(max(size, 0), CGFloat(values.count - 1))
        let i = min(Int(t), values.count - 2)
        return (values[i] + (values[i + 1] - values[i]) * (t - CGFloat(i))) * scale
    }
}

/// sRGB 색
public struct InkColor: Hashable {
    public var red, green, blue, alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let red = InkColor(red: 0.95, green: 0.20, blue: 0.20)
    public static let orange = InkColor(red: 1.00, green: 0.55, blue: 0.10)
    public static let yellow = InkColor(red: 1.00, green: 0.84, blue: 0.10)
    public static let green = InkColor(red: 0.18, green: 0.72, blue: 0.33)
    public static let blue = InkColor(red: 0.13, green: 0.48, blue: 0.98)
    public static let black = InkColor(red: 0.08, green: 0.08, blue: 0.09)
    public static let white = InkColor(red: 1, green: 1, blue: 1)

    /// 도구 막대와 숫자 키에 놓인 순서
    public static let presets: [(name: String, color: InkColor)] = [
        ("빨강", .red), ("주황", .orange), ("노랑", .yellow), ("초록", .green), ("파랑", .blue), ("검정", .black), ("흰색", .white),
    ]

    public var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }

    /// 8비트 색으로 바꿨을 때 거의 같은지
    public func isClose(to o: InkColor) -> Bool {
        zip([red, green, blue, alpha], [o.red, o.green, o.blue, o.alpha]).allSatisfy { abs($0 - $1) < 0.004 }
    }

    /// 이 색 위에 올릴 글자색
    public var contrasting: NSColor {
        func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue) > 0.5 ? .black : .white
    }
}
