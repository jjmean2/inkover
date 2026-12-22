import AppKit

/// 모든 주석이 함께 쓰는 모양
public struct Style: Equatable, Codable {
    public var color: InkColor
    /// 굵기·글자 크기·효과 세기를 함께 정하는 값. `sizes` 범위에서 연속으로 바뀐다.
    public var size: CGFloat
    /// 사각형과 원의 안쪽
    public var fill = Fill.none
    public var isDashed = false
    /// 블러·픽셀화·지우기를 글자에만 적용하고 배경은 그대로 둔다.
    public var textOnly = false
    /// 자의 값을 포인트 대신 픽셀로 적는다.
    public var usesPixels = false
    /// 손으로 그린 듯한 선과 글씨
    public var isSketchy = false

    public enum Fill: CaseIterable, Codable {
        case none, translucent, solid
    }

    public static let sizes: ClosedRange<CGFloat> = 0...4

    public init(color: InkColor = .red, size: CGFloat = 2) {
        self.color = color
        self.size = size
    }

    /// 고른 주석의 모양을 다음에 그릴 모양으로 가져온다. 그 종류가 쓰지 않는 값은 건드리지 않는다.
    /// 화살표를 골랐다고 "글자만"이 켜지면 다음 블러가 생각보다 덜 가리게 된다.
    public mutating func adopt(_ o: Style, from kind: Annotation.Kind) {
        if kind.usesColor { color = o.color }
        if kind.usesSize { size = o.size }
        if kind.canFill { fill = o.fill }
        if kind.canDash { isDashed = o.isDashed }
        if kind.canBeTextOnly { textOnly = o.textOnly }
        if kind.canSketch { isSketchy = o.isSketchy }
        if kind == .ruler { usesPixels = o.usesPixels }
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
        if isSketchy, let font = Self.sketchFont(size: fontSize(scale: scale)) { return font }
        return .systemFont(ofSize: fontSize(scale: scale), weight: .semibold)
    }

    /// 영문은 Chalkboard SE 로 쓴다. 한글은 그대로 두면 명조체로 대체되므로, 내려받은 나눔손글씨 펜이 있으면 그것을, 없으면 고딕을 쓴다.
    private static func sketchFont(size: CGFloat) -> NSFont? {
        guard let latin = NSFont(name: "ChalkboardSE-Bold", size: size) else { return nil }
        let korean = ["NanumPen", "AppleSDGothicNeo-Bold"].lazy.compactMap { NSFont(name: $0, size: size) }.first
        guard let korean else { return latin }
        let descriptor = latin.fontDescriptor.addingAttributes([.cascadeList: [korean.fontDescriptor]])
        return NSFont(descriptor: descriptor, size: size) ?? latin
    }

    /// 손그림 선이 흔들리는 폭
    func sketchAmplitude(scale: CGFloat) -> CGFloat { max(lineWidth(scale: scale) * 0.7, 2.5 * scale) }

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
public struct InkColor: Hashable, Codable {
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
        luminance > 0.5 ? .black : .white
    }
}
