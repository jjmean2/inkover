import AppKit

/// 드래그로 정하는 두 점. 선은 시작과 끝, 상자는 마주 보는 두 꼭짓점이다.
public struct Span: Equatable {
    public var start: CGPoint
    public var end: CGPoint

    public init(_ start: CGPoint, _ end: CGPoint) {
        self.start = start
        self.end = end
    }

    public init(_ r: CGRect) { self.init(r.origin, CGPoint(x: r.maxX, y: r.maxY)) }

    public var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }
    public var length: CGFloat { hypot(end.x - start.x, end.y - start.y) }
}

/// 이미지에 얹는 주석 하나. 모든 좌표는 원본 이미지의 픽셀 단위이고 원점은 왼쪽 위다.
public struct Annotation: Identifiable, Equatable {
    /// 종류마다 다른 내용
    public enum Content: Equatable {
        case arrow(Span), line(Span)
        case rectangle(Span), ellipse(Span), highlight(Span), redact(Span)
        case pixelate(Span), blur(Span)
        case text(String, at: CGPoint)
        case number(Int, at: CGPoint)
    }

    /// 내용 없이 종류만 가리킬 때 쓴다.
    public enum Kind: CaseIterable {
        case arrow, line, rectangle, ellipse, text, highlight, number, pixelate, blur, redact

        /// 원본 픽셀을 바꾸는 효과. 다른 주석보다 먼저 그리고, 원본 바깥에는 작용하지 않는다.
        public var isPixelEffect: Bool { self == .pixelate || self == .blur }
        /// 내용을 덮어 가리는 종류. 선택한 영역에 바로 적용할 수 있다.
        public var coversContent: Bool { isPixelEffect || self == .redact }
    }

    public let id: UUID
    public var content: Content
    public var style: Style
    /// 자르기에 걸쳐 잘린 주석. 다시 옮기기 전까지는 작업 영역을 넓히지 않는다.
    public var isClipped = false

    public init(_ content: Content, style: Style = Style()) {
        id = UUID()
        self.content = content
        self.style = style
    }

    /// 도구로 막 그리기 시작한 주석
    public init(_ kind: Kind, _ span: Span, style: Style = Style()) {
        let content: Content
        switch kind {
        case .arrow: content = .arrow(span)
        case .line: content = .line(span)
        case .rectangle: content = .rectangle(span)
        case .ellipse: content = .ellipse(span)
        case .highlight: content = .highlight(span)
        case .redact: content = .redact(span)
        case .pixelate: content = .pixelate(span)
        case .blur: content = .blur(span)
        case .text: content = .text("", at: span.start)
        case .number: content = .number(1, at: span.start)
        }
        self.init(content, style: style)
    }

    public var kind: Kind {
        switch content {
        case .arrow: return .arrow
        case .line: return .line
        case .rectangle: return .rectangle
        case .ellipse: return .ellipse
        case .highlight: return .highlight
        case .redact: return .redact
        case .pixelate: return .pixelate
        case .blur: return .blur
        case .text: return .text
        case .number: return .number
        }
    }

    // MARK: 내용 꺼내기

    /// 두 점으로 정해지는 종류의 좌표. 글자와 번호는 nil 이고, 넣어도 바뀌지 않는다.
    public var span: Span? {
        get {
            switch content {
            case .arrow(let s), .line(let s), .rectangle(let s), .ellipse(let s),
                 .highlight(let s), .redact(let s), .pixelate(let s), .blur(let s): return s
            case .text, .number: return nil
            }
        }
        set {
            guard let s = newValue else { return }
            switch content {
            case .arrow: content = .arrow(s)
            case .line: content = .line(s)
            case .rectangle: content = .rectangle(s)
            case .ellipse: content = .ellipse(s)
            case .highlight: content = .highlight(s)
            case .redact: content = .redact(s)
            case .pixelate: content = .pixelate(s)
            case .blur: content = .blur(s)
            case .text, .number: break
            }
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
        if case .number(let number, _) = content { return number }
        return nil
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
        case .arrow(let s), .line(let s), .rectangle(let s), .ellipse(let s),
             .highlight(let s), .redact(let s), .pixelate(let s), .blur(let s):
            return s.rect
        }
    }

    /// 실제로 칠해지는 범위
    public func paintBounds(scale: CGFloat) -> CGRect {
        let width = style.lineWidth(scale: scale)
        let r = bounds(scale: scale)
        switch content {
        case .arrow(let s):
            let side = max(width, style.arrowHead(length: s.length, scale: scale)) / 2
            return r.insetBy(dx: -side, dy: -side)
        case .line, .rectangle, .ellipse:
            return r.insetBy(dx: -width / 2, dy: -width / 2)
        case .highlight, .redact, .pixelate, .blur, .text, .number:
            return r
        }
    }

    // MARK: 고르기

    /// 선택 상자가 이 주석에 닿는지. 속이 빈 도형의 안쪽만 그은 경우는 빼 준다.
    public func touches(_ box: CGRect, scale: CGFloat) -> Bool {
        switch content {
        case .arrow(let s), .line(let s):
            return (0...200).contains { i in
                let t = CGFloat(i) / 200
                return box.contains(CGPoint(x: s.start.x + (s.end.x - s.start.x) * t,
                                            y: s.start.y + (s.end.y - s.start.y) * t))
            }
        case .rectangle(let s), .ellipse(let s):
            return paintBounds(scale: scale).intersects(box) && !s.rect.contains(box)
        case .highlight, .redact, .pixelate, .blur, .text, .number:
            return bounds(scale: scale).intersects(box)
        }
    }

    public func hitTest(_ p: CGPoint, scale: CGFloat) -> Bool {
        let tolerance = style.lineWidth(scale: scale) / 2 + 5 * scale
        switch content {
        case .arrow(let s), .line(let s):
            return distance(from: p, toSegment: s.start, s.end) <= tolerance
        case .rectangle(let s):
            return s.rect.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
                && !s.rect.insetBy(dx: tolerance, dy: tolerance).contains(p)
        case .ellipse(let s):
            func inside(_ r: CGRect) -> Bool {
                guard r.width > 0, r.height > 0 else { return false }
                let x = (p.x - r.midX) / (r.width / 2), y = (p.y - r.midY) / (r.height / 2)
                return x * x + y * y <= 1
            }
            let inner = s.rect.insetBy(dx: tolerance, dy: tolerance)
            return inside(s.rect.insetBy(dx: -tolerance, dy: -tolerance)) && (inner.isNull || !inside(inner))
        case .highlight, .redact, .pixelate, .blur, .text, .number:
            return bounds(scale: scale).insetBy(dx: -3 * scale, dy: -3 * scale).contains(p)
        }
    }

    // MARK: 손잡이와 이동

    public struct Handle: Equatable {
        public let position: CGPoint
        /// 이 손잡이를 끌 때 움직이지 않는 맞은편 점
        public let anchor: CGPoint
    }

    public var handles: [Handle] {
        guard let s = span else { return [] }
        let ends = [Handle(position: s.start, anchor: s.end), Handle(position: s.end, anchor: s.start)]
        if kind == .arrow || kind == .line { return ends }
        let a = CGPoint(x: s.start.x, y: s.end.y), b = CGPoint(x: s.end.x, y: s.start.y)
        return ends + [Handle(position: a, anchor: b), Handle(position: b, anchor: a)]
    }

    public mutating func moveHandle(_ index: Int, to p: CGPoint) {
        guard var s = span else { return }
        switch index {
        case 0: s.start = p
        case 1: s.end = p
        case 2: s.start.x = p.x; s.end.y = p.y
        case 3: s.end.x = p.x; s.start.y = p.y
        default: return
        }
        isClipped = false
        span = s
    }

    public mutating func translate(dx: CGFloat, dy: CGFloat) {
        isClipped = false
        func moved(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        switch content {
        case .text(let text, let p): content = .text(text, at: moved(p))
        case .number(let number, let p): content = .number(number, at: moved(p))
        case .arrow(let s), .line(let s), .rectangle(let s), .ellipse(let s),
             .highlight(let s), .redact(let s), .pixelate(let s), .blur(let s):
            span = Span(moved(s.start), moved(s.end))
        }
    }
}

extension Style {
    /// 화살촉 길이. 짧은 화살표에서는 화살표 길이를 넘지 않는다.
    func arrowHead(length: CGFloat, scale: CGFloat) -> CGFloat {
        min(lineWidth(scale: scale) * 3 + 6 * scale, length)
    }
}

private func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y
    let lengthSquared = dx * dx + dy * dy
    guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
    let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared, 0), 1)
    return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
}
