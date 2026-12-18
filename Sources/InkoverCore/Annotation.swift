import AppKit

/// 모든 좌표는 원본 이미지의 픽셀 단위이고 원점은 왼쪽 위다.
public struct Annotation: Identifiable, Equatable {
    public enum Kind: String, CaseIterable {
        case arrow, line, rectangle, ellipse, text, highlight, number, pixelate, blur, redact
    }

    public let id: UUID
    public var kind: Kind
    public var start: CGPoint
    public var end: CGPoint
    public var color: InkColor
    /// 굵기·글자 크기·효과 세기를 정하는 단계 (0...4)
    public var level: Int
    public var text: String
    public var number: Int
    /// 자르기에 걸쳐 잘린 주석. 다시 옮기기 전까지는 작업 영역을 넓히지 않는다.
    public var isClipped = false

    public init(kind: Kind, start: CGPoint, end: CGPoint, color: InkColor = .red,
                level: Int = 2, text: String = "", number: Int = 1) {
        id = UUID()
        self.kind = kind
        self.start = start
        self.end = end
        self.color = color
        self.level = level
        self.text = text
        self.number = number
    }

    public var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    // MARK: 크기

    public static let levelCount = 5

    private func pick(_ values: [CGFloat], _ scale: CGFloat) -> CGFloat {
        values[min(max(level, 0), values.count - 1)] * scale
    }

    public func lineWidth(scale: CGFloat) -> CGFloat { pick([2, 3, 4, 7, 11], scale) }
    public func fontSize(scale: CGFloat) -> CGFloat { pick([13, 17, 22, 32, 48], scale) }
    public func badgeRadius(scale: CGFloat) -> CGFloat { pick([9, 11, 14, 19, 27], scale) }
    public func effectSize(scale: CGFloat) -> CGFloat { pick([5, 7, 10, 14, 20], scale) }

    public func font(scale: CGFloat) -> NSFont {
        .systemFont(ofSize: fontSize(scale: scale), weight: .semibold)
    }

    // MARK: 편집

    public func bounds(scale: CGFloat) -> CGRect {
        switch kind {
        case .text:
            let size = NSAttributedString(string: text.isEmpty ? " " : text,
                                          attributes: [.font: font(scale: scale)]).size()
            return CGRect(origin: start, size: size)
        case .number:
            let r = badgeRadius(scale: scale)
            return CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2)
        default:
            return rect
        }
    }

    /// 실제로 칠해지는 범위
    public func paintBounds(scale: CGFloat) -> CGRect {
        let width = lineWidth(scale: scale)
        switch kind {
        case .arrow:
            let side = max(width, arrowHead(scale: scale)) / 2
            return rect.insetBy(dx: -side, dy: -side)
        case .line, .rectangle, .ellipse:
            return rect.insetBy(dx: -width / 2, dy: -width / 2)
        default:
            return bounds(scale: scale)
        }
    }

    public func arrowHead(scale: CGFloat) -> CGFloat {
        min(lineWidth(scale: scale) * 3 + 6 * scale, hypot(end.x - start.x, end.y - start.y))
    }

    /// 선택 상자가 이 주석에 닿는지. 속이 빈 도형의 안쪽만 그은 경우는 빼 준다.
    public func touches(_ box: CGRect, scale: CGFloat) -> Bool {
        switch kind {
        case .arrow, .line:
            return (0...200).contains { i in
                let t = CGFloat(i) / 200
                return box.contains(CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
            }
        case .rectangle, .ellipse:
            return paintBounds(scale: scale).intersects(box) && !rect.contains(box)
        default:
            return bounds(scale: scale).intersects(box)
        }
    }

    public var handles: [CGPoint] {
        switch kind {
        case .text, .number: return []
        case .arrow, .line: return [start, end]
        default: return [start, end, CGPoint(x: start.x, y: end.y), CGPoint(x: end.x, y: start.y)]
        }
    }

    public mutating func moveHandle(_ index: Int, to p: CGPoint) {
        isClipped = false
        switch index {
        case 0: start = p
        case 1: end = p
        case 2: start.x = p.x; end.y = p.y
        case 3: end.x = p.x; start.y = p.y
        default: break
        }
    }

    public mutating func translate(dx: CGFloat, dy: CGFloat) {
        isClipped = false
        start.x += dx; start.y += dy
        end.x += dx; end.y += dy
    }

    public func hitTest(_ p: CGPoint, scale: CGFloat) -> Bool {
        let tolerance = lineWidth(scale: scale) / 2 + 5 * scale
        switch kind {
        case .arrow, .line:
            return distance(from: p, toSegment: start, end) <= tolerance
        case .rectangle:
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
                && !rect.insetBy(dx: tolerance, dy: tolerance).contains(p)
        case .ellipse:
            func inside(_ r: CGRect) -> Bool {
                guard r.width > 0, r.height > 0 else { return false }
                let x = (p.x - r.midX) / (r.width / 2), y = (p.y - r.midY) / (r.height / 2)
                return x * x + y * y <= 1
            }
            let inner = rect.insetBy(dx: tolerance, dy: tolerance)
            return inside(rect.insetBy(dx: -tolerance, dy: -tolerance)) && (inner.isNull || !inside(inner))
        default:
            return bounds(scale: scale).insetBy(dx: -3 * scale, dy: -3 * scale).contains(p)
        }
    }
}

private func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y
    let lengthSquared = dx * dx + dy * dy
    guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
    let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared, 0), 1)
    return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
}

public enum InkColor: Int, CaseIterable {
    case red, orange, yellow, green, blue, black, white

    public var nsColor: NSColor {
        switch self {
        case .red: return NSColor(srgbRed: 0.95, green: 0.20, blue: 0.20, alpha: 1)
        case .orange: return NSColor(srgbRed: 1.00, green: 0.55, blue: 0.10, alpha: 1)
        case .yellow: return NSColor(srgbRed: 1.00, green: 0.84, blue: 0.10, alpha: 1)
        case .green: return NSColor(srgbRed: 0.18, green: 0.72, blue: 0.33, alpha: 1)
        case .blue: return NSColor(srgbRed: 0.13, green: 0.48, blue: 0.98, alpha: 1)
        case .black: return NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1)
        case .white: return NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        }
    }

    public var name: String {
        ["빨강", "주황", "노랑", "초록", "파랑", "검정", "흰색"][rawValue]
    }

    /// 이 색 위에 올릴 글자색
    public var contrasting: NSColor { self == .yellow || self == .white ? .black : .white }
}

/// 실행 취소의 단위가 되는 편집 상태
public struct EditState: Equatable {
    public var annotations: [Annotation] = []
    public var crop: CGRect?
    public init() {}
}
