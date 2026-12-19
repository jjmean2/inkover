import AppKit

/// 이미지에 얹는 주석 하나. 모든 좌표는 원본 이미지의 픽셀 단위이고 원점은 왼쪽 위다.
public struct Annotation: Identifiable, Equatable {
    /// 종류마다 다른 내용
    public enum Content: Equatable {
        /// `bend` 는 휜 정도. 가운데가 옆으로 밀려난 거리 / 길이
        case arrow(Span, bend: CGFloat)
        case line(Span)
        case rectangle(Span), ellipse(Span), highlight(Span), spotlight(Span)
        case pixelate(Span), blur(Span), redact(Span)
        case freehand([CGPoint])
        case text(String, at: CGPoint)
        case number(Int, at: CGPoint)

        /// 도구로 막 그리기 시작한 내용
        public init(_ kind: Kind, _ span: Span) {
            switch kind {
            case .arrow: self = .arrow(span, bend: 0)
            case .line: self = .line(span)
            case .rectangle: self = .rectangle(span)
            case .ellipse: self = .ellipse(span)
            case .highlight: self = .highlight(span)
            case .spotlight: self = .spotlight(span)
            case .pixelate: self = .pixelate(span)
            case .blur: self = .blur(span)
            case .redact: self = .redact(span)
            case .freehand: self = .freehand([span.start])
            case .text: self = .text("", at: span.start)
            case .number: self = .number(1, at: span.start)
            }
        }
    }

    /// 내용 없이 종류만 가리킬 때 쓴다.
    public enum Kind: CaseIterable {
        case arrow, line, rectangle, ellipse, freehand, text, number, highlight, spotlight, blur, pixelate, redact

        /// 아래에서 위로 그리는 순서. 픽셀 효과와 스포트라이트는 원본에 작용하므로 다른 주석보다 아래에 놓인다.
        public enum Layer: CaseIterable { case pixels, spotlight, shapes }

        public var layer: Layer {
            switch self {
            case .blur, .pixelate: return .pixels
            case .spotlight: return .spotlight
            default: return .shapes
            }
        }

        /// 내용을 덮어 가리는 종류. 서로 바꿀 수 있고, 선택한 영역에 바로 적용할 수 있다.
        public static let covers: [Kind] = [.blur, .pixelate, .redact]
        public var isCover: Bool { Self.covers.contains(self) }
        public var isLine: Bool { self == .arrow || self == .line }
        public var canFill: Bool { self == .rectangle || self == .ellipse }
        public var canDash: Bool { isLine || canFill }
        public var usesColor: Bool { layer == .shapes }
        public var usesSize: Bool { self != .highlight && self != .spotlight && self != .redact }
    }

    public private(set) var id = UUID()
    public var content: Content
    public var style: Style
    /// 자르기에 걸쳐 잘린 주석. 다시 옮기기 전까지는 작업 영역을 넓히지 않는다.
    public var isClipped = false

    public init(_ content: Content, style: Style = Style()) {
        self.content = content
        self.style = style
    }

    public init(_ kind: Kind, _ span: Span, style: Style = Style()) {
        self.init(Content(kind, span), style: style)
    }

    public func duplicated() -> Annotation {
        var copy = self
        copy.id = UUID()
        return copy
    }

    public var kind: Kind {
        switch content {
        case .arrow: return .arrow
        case .line: return .line
        case .rectangle: return .rectangle
        case .ellipse: return .ellipse
        case .highlight: return .highlight
        case .spotlight: return .spotlight
        case .pixelate: return .pixelate
        case .blur: return .blur
        case .redact: return .redact
        case .freehand: return .freehand
        case .text: return .text
        case .number: return .number
        }
    }

    // MARK: 내용 꺼내고 바꾸기

    /// 두 점으로 정해지는 종류의 좌표. 나머지는 nil 이고, 넣어도 바뀌지 않는다.
    public var span: Span? {
        get {
            switch content {
            case .arrow(let s, _), .line(let s), .rectangle(let s), .ellipse(let s), .highlight(let s),
                 .spotlight(let s), .pixelate(let s), .blur(let s), .redact(let s): return s
            case .freehand, .text, .number: return nil
            }
        }
        set {
            guard span != nil, let s = newValue else { return }
            if case .arrow(_, let bend) = content { content = .arrow(s, bend: bend) } else { content = Content(kind, s) }
        }
    }

    public var text: String? {
        get {
            if case .text(let text, _) = content { return text }
            return nil
        }
        set {
            if case .text(_, let origin) = content, let newValue { content = .text(newValue, at: origin) }
        }
    }

    public var number: Int? {
        get {
            if case .number(let number, _) = content { return number }
            return nil
        }
        set {
            if case .number(_, let center) = content, let newValue { content = .number(newValue, at: center) }
        }
    }

    /// 가리는 종류끼리 바꾼다. 위치와 모양은 그대로다.
    public mutating func convert(toCover new: Kind) {
        guard kind.isCover, new.isCover, let span else { return }
        content = Content(new, span)
    }

    /// 선으로 된 종류의 중심선
    private var polyline: Polyline? {
        switch content {
        case .line(let s): return Polyline(points: [s.start, s.end])
        case .arrow(let s, let bend):
            return bend == 0 ? Polyline(points: [s.start, s.end]) : ArrowCurve(s, bend: bend).polyline
        case .freehand(let points): return Polyline(points: points)
        default: return nil
        }
    }

    // MARK: 범위

    public func bounds(scale: CGFloat) -> CGRect {
        switch content {
        case .text(let text, let origin):
            let size = NSAttributedString(string: text.isEmpty ? " " : text,
                                          attributes: [.font: style.font(scale: scale)]).size()
            return CGRect(origin: origin, size: size)
        case .number(_, let center):
            let r = style.badgeRadius(scale: scale)
            return CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        case .arrow, .line, .freehand:
            return polyline?.bounds ?? .null
        case .rectangle(let s), .ellipse(let s), .highlight(let s), .spotlight(let s),
             .pixelate(let s), .blur(let s), .redact(let s):
            return s.rect
        }
    }

    /// 실제로 칠해지는 범위
    public func paintBounds(scale: CGFloat) -> CGRect {
        let half = style.lineWidth(scale: scale) / 2
        let r = bounds(scale: scale)
        switch content {
        case .arrow(let s, let bend):
            guard s.length > 0 else { return r }
            let shape = ArrowShape(s, bend: bend, style: style, scale: scale)
            let head = Polyline(points: shape.head).bounds
            return shape.shaft.map { $0.boundingBoxOfPath.insetBy(dx: -half, dy: -half).union(head) } ?? head
        case .line, .rectangle, .ellipse, .freehand:
            return r.insetBy(dx: -half, dy: -half)
        case .highlight, .spotlight, .redact, .pixelate, .blur, .text, .number:
            return r
        }
    }

    // MARK: 고르기

    /// 선택 상자가 이 주석에 닿는지. 속이 빈 도형의 안쪽만 그은 경우는 빼 준다.
    public func touches(_ box: CGRect, scale: CGFloat) -> Bool {
        switch content {
        case .arrow, .line, .freehand:
            return polyline?.intersects(box) ?? false
        case .rectangle(let s), .ellipse(let s):
            return paintBounds(scale: scale).intersects(box) && (style.fill != .none || !s.rect.contains(box))
        case .highlight, .spotlight, .redact, .pixelate, .blur, .text, .number:
            return bounds(scale: scale).intersects(box)
        }
    }

    public func hitTest(_ p: CGPoint, scale: CGFloat) -> Bool {
        let tolerance = style.lineWidth(scale: scale) / 2 + 5 * scale
        let isHollow = style.fill == .none
        switch content {
        case .arrow, .line, .freehand:
            return (polyline?.distance(from: p) ?? .infinity) <= tolerance
        case .rectangle(let s):
            return s.rect.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
                && !(isHollow && s.rect.insetBy(dx: tolerance, dy: tolerance).contains(p))
        case .ellipse(let s):
            func inside(_ r: CGRect) -> Bool {
                guard !r.isNull, r.width > 0, r.height > 0 else { return false }
                let x = (p.x - r.midX) / (r.width / 2), y = (p.y - r.midY) / (r.height / 2)
                return x * x + y * y <= 1
            }
            return inside(s.rect.insetBy(dx: -tolerance, dy: -tolerance))
                && !(isHollow && inside(s.rect.insetBy(dx: tolerance, dy: tolerance)))
        case .highlight, .spotlight, .redact, .pixelate, .blur, .text, .number:
            return bounds(scale: scale).insetBy(dx: -3 * scale, dy: -3 * scale).contains(p)
        }
    }

    // MARK: 손잡이와 이동

    public struct Handle: Equatable {
        public enum Edge { case start, end }
        public enum Role: Equatable {
            case start, end, bend
            /// 상자에서 움직일 변. 변 가운데 손잡이는 한쪽이 nil 이다.
            case box(x: Edge?, y: Edge?)
        }
        public let role: Role
        public let position: CGPoint

        /// 변 가운데 손잡이가 놓인 변의 길이. 모서리와 선의 손잡이는 nil
        public let sideLength: CGFloat?
        /// 끌 때 움직이지 않는 맞은편 점. ⇧ 로 비율이나 각도를 맞출 수 없는 손잡이는 nil
        public let anchor: CGPoint?
    }

    public var handles: [Handle] {
        guard let s = span else { return [] }
        if kind.isLine {
            var result = [Handle(role: .start, position: s.start, sideLength: nil, anchor: s.end),
                          Handle(role: .end, position: s.end, sideLength: nil, anchor: s.start)]
            if case .arrow(_, let bend) = content {
                result.append(Handle(role: .bend, position: ArrowCurve(s, bend: bend).point(0.5), sideLength: s.length, anchor: nil))
            }
            return result
        }
        func at(_ x: Handle.Edge?, _ y: Handle.Edge?) -> CGPoint {
            func pick(_ e: Handle.Edge?, _ a: CGFloat, _ b: CGFloat) -> CGFloat { e == nil ? (a + b) / 2 : e == .start ? a : b }
            return CGPoint(x: pick(x, s.start.x, s.end.x), y: pick(y, s.start.y, s.end.y))
        }
        let corners: [(Handle.Edge, Handle.Edge)] = [(.start, .start), (.end, .end), (.start, .end), (.end, .start)]
        let edges: [(Handle.Edge?, Handle.Edge?)] = [(nil, .start), (nil, .end), (.start, nil), (.end, nil)]
        return corners.map { x, y in
            Handle(role: .box(x: x, y: y), position: at(x, y), sideLength: nil,
                   anchor: at(x == .start ? .end : .start, y == .start ? .end : .start))
        } + edges.map { x, y in
            Handle(role: .box(x: x, y: y), position: at(x, y), sideLength: x == nil ? s.rect.width : s.rect.height, anchor: nil)
        }
    }

    public mutating func moveHandle(_ role: Handle.Role, to p: CGPoint) {
        guard var s = span else { return }
        isClipped = false
        switch role {
        case .start: s.start = p
        case .end: s.end = p
        case .bend:
            let d = s.end - s.start, offset = p - (s.start + s.end) * 0.5
            let lengthSquared = d.x * d.x + d.y * d.y
            guard lengthSquared > 0 else { return }
            let bend = min(max((offset.y * d.x - offset.x * d.y) / lengthSquared, -2), 2)
            // 거의 곧으면 완전히 편다.
            content = .arrow(s, bend: abs(bend) < 0.03 ? 0 : bend)
            return
        case .box(let x, let y):
            if x == .start { s.start.x = p.x } else if x == .end { s.end.x = p.x }
            if y == .start { s.start.y = p.y } else if y == .end { s.end.y = p.y }
        }
        span = s
    }

    public mutating func translate(dx: CGFloat, dy: CGFloat) {
        isClipped = false
        let d = CGPoint(x: dx, y: dy)
        switch content {
        case .text(let text, let p): content = .text(text, at: p + d)
        case .number(let number, let p): content = .number(number, at: p + d)
        case .freehand(let points): content = .freehand(points.map { $0 + d })
        case .arrow(let s, _), .line(let s), .rectangle(let s), .ellipse(let s), .highlight(let s),
             .spotlight(let s), .pixelate(let s), .blur(let s), .redact(let s):
            span = Span(s.start + d, s.end + d)
        }
    }
}

/// 화살표의 몸통과 화살촉
struct ArrowShape {
    /// 화살촉보다 짧은 화살표에는 몸통이 없다.
    private(set) var shaft: CGPath?
    private(set) var head: [CGPoint] = []

    init(_ s: Span, bend: CGFloat, style: Style, scale: CGFloat) {
        guard s.length > 0 else { return }
        let size = style.arrowHead(length: s.length, scale: scale)
        let neck: CGPoint
        let path = CGMutablePath()
        path.move(to: s.start)
        if bend == 0 {
            let u = CGPoint(x: (s.end.x - s.start.x) / s.length, y: (s.end.y - s.start.y) / s.length)
            neck = CGPoint(x: s.end.x - u.x * size, y: s.end.y - u.y * size)
            path.addLine(to: CGPoint(x: neck.x + u.x * size * 0.3, y: neck.y + u.y * size * 0.3))
        } else {
            let curve = ArrowCurve(s, bend: bend)
            neck = curve.point(curve.parameter(beforeEnd: size))
            let t = curve.parameter(beforeEnd: size * 0.7)
            path.addQuadCurve(to: curve.point(t), control: s.start * (1 - t) + curve.control * t)
        }
        if s.length > size { shaft = path }
        let reach = max(neck.distance(to: s.end), .ulpOfOne)
        let half = CGPoint(x: (s.end.x - neck.x) / reach * size * 0.5, y: (s.end.y - neck.y) / reach * size * 0.5)
        head = [s.end, CGPoint(x: neck.x - half.y, y: neck.y + half.x), CGPoint(x: neck.x + half.y, y: neck.y - half.x)]
    }
}
