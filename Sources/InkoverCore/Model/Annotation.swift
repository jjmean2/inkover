import AppKit

/// 이미지에 얹는 주석 하나. 모든 좌표는 원본 이미지의 픽셀 단위이고 원점은 왼쪽 위다.
public struct Annotation: Identifiable, Equatable, Codable {
    /// 종류마다 다른 내용
    public enum Content: Equatable, Codable {
        /// `bend` 는 휜 정도. 가운데가 옆으로 밀려난 거리 / 길이
        case arrow(Span, bend: CGFloat)
        case line(Span)
        case rectangle(Span), ellipse(Span), highlight(Span), spotlight(Span)
        case pixelate(Span), blur(Span), erase(Span), redact(Span)
        /// 가로나 세로 길이를 재어 적은 자
        case ruler(Span)
        case freehand([CGPoint])
        case text(String, at: CGPoint)
        /// 가리키는 삐침이나 지시선이 달릴 수 있는 번호
        case number(Int, at: CGPoint, tail: Tail?)
        /// 원본 위에 얹은 다른 이미지. `turns` 는 시계 방향 90° 회전 횟수다.
        case image(UUID, frame: CGRect, opacity: CGFloat, turns: Int)
        case magnifier(Lens)

        /// 새 번호는 아래를 가리킨다.
        public static let defaultTail = Tail(tip: CGPoint(x: 0, y: Tail.pinLength))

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
            case .erase: self = .erase(span)
            case .redact: self = .redact(span)
            case .ruler: self = .ruler(span)
            case .freehand: self = .freehand([span.start])
            case .text: self = .text("", at: span.start)
            case .number: self = .number(1, at: span.start, tail: Content.defaultTail)
            case .image: self = .image(UUID(), frame: span.rect, opacity: 1, turns: 0)
            case .magnifier: self = .magnifier(Lens(source: span.start, radius: span.length))
            }
        }
    }

    /// 내용 없이 종류만 가리킬 때 쓴다.
    public enum Kind: CaseIterable {
        case arrow, line, rectangle, ellipse, freehand, text, number, highlight, spotlight, magnifier, ruler, blur, pixelate, erase, redact, image

        /// 아래에서 위로 그리는 순서. 픽셀 효과와 스포트라이트는 원본에 작용하므로 다른 주석보다 아래에 놓인다.
        public enum Layer: CaseIterable { case pixels, spotlight, overlay, shapes }

        public var layer: Layer {
            switch self {
            case .blur, .pixelate, .erase: return .pixels
            case .spotlight: return .spotlight
            case .image: return .overlay
            default: return .shapes
            }
        }

        /// 내용을 덮어 가리는 종류. 서로 바꿀 수 있고, 선택한 영역에 바로 적용할 수 있다.
        public static let covers: [Kind] = [.blur, .pixelate, .erase, .redact]
        public var isCover: Bool { Self.covers.contains(self) }
        /// 손그림 스타일을 쓸 수 있는 종류
        public var canSketch: Bool { isLine || canFill || self == .text }
        public var canBeTextOnly: Bool { isCover && self != .redact }
        public var isLine: Bool { self == .arrow || self == .line }
        public var canFill: Bool { self == .rectangle || self == .ellipse }
        public var canDash: Bool { isLine || canFill }
        public var usesColor: Bool { layer == .shapes }
        /// 도구 막대에 놓이는 종류. 이미지는 붙여넣어 만든다.
        public var isTool: Bool { self != .image }
        /// 작업 영역을 넓힐 수 있는 종류. 원본에 작용하는 것은 원본 밖으로 나가지 않는다.
        public var canExpand: Bool { layer == .shapes || layer == .overlay }
        public var usesSize: Bool { self != .image && self != .highlight && self != .spotlight && self != .redact && self != .erase }
    }

    public private(set) var id = UUID()
    public var content: Content
    public var style: Style
    /// 손그림 모양을 정하는 씨앗. 같은 씨앗이면 다시 그려도 같은 모양이다.
    public var seed = UInt64.random(in: 0...UInt64.max)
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
        copy.seed = .random(in: 0...UInt64.max)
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
        case .erase: return .erase
        case .redact: return .redact
        case .ruler: return .ruler
        case .freehand: return .freehand
        case .text: return .text
        case .number: return .number
        case .image: return .image
        case .magnifier: return .magnifier
        }
    }

    // MARK: 내용 꺼내고 바꾸기

    /// 두 점으로 정해지는 종류의 좌표. 나머지는 nil 이고, 넣어도 바뀌지 않는다.
    public var span: Span? {
        get {
            switch content {
            case .arrow(let s, _), .line(let s), .rectangle(let s), .ellipse(let s), .highlight(let s),
                 .spotlight(let s), .pixelate(let s), .blur(let s), .erase(let s), .redact(let s), .ruler(let s): return s
            case .image(_, let frame, _, _): return Span(frame)
            case .freehand, .text, .number, .magnifier: return nil
            }
        }
        set {
            guard span != nil, let s = newValue else { return }
            switch content {
            case .arrow(_, let bend): content = .arrow(s, bend: bend)
            case .image(let id, _, let opacity, let turns): content = .image(id, frame: s.rect, opacity: opacity, turns: turns)
            default: content = Content(kind, s)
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
        get {
            if case .number(let number, _, _) = content { return number }
            return nil
        }
        set {
            if case .number(_, let center, let tail) = content, let newValue { content = .number(newValue, at: center, tail: tail) }
        }
    }

    /// 번호가 가리키는 끝. 좌표는 번호 중심에서 떨어진 거리를 원의 반지름으로 나눈 값이라 크기를 바꿔도 모양이 유지된다.
    /// 가까우면 고정 크기의 핀만, 멀면 핀 끝에서 지시선을 이어 점으로 끝낸다. `stretchesPin` 이면 핀을 끝까지 늘인다.
    public struct Tail: Equatable, Codable {
        public var tip: CGPoint
        public var stretchesPin = false

        public init(tip: CGPoint, stretchesPin: Bool = false) {
            self.tip = tip
            self.stretchesPin = stretchesPin
        }

        /// 핀의 길이와 지시선을 그리기 시작하는 길이
        public static let pinLength: CGFloat = 1.5
        static let leaderLength: CGFloat = 2.2

        public var length: CGFloat { hypot(tip.x, tip.y) }
        public var hasLeader: Bool { !stretchesPin && length > Self.leaderLength }

        /// 같은 방향의 기본 핀
        public var pin: Tail? { length > 0 ? Tail(tip: tip * (Self.pinLength / length)) : nil }
    }

    /// 번호의 삐침. 번호가 아니면 nil 이고, 넣어도 바뀌지 않는다.
    public var tail: Tail? {
        get {
            if case .number(_, _, let tail) = content { return tail }
            return nil
        }
        set {
            if case .number(let number, let center, _) = content { content = .number(number, at: center, tail: newValue) }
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
        case .number(_, let center, let tail):
            let shape = BadgeShape(center: center, radius: style.badgeRadius(scale: scale), tail: tail)
            return shape.target.map { shape.circle.union(CGRect(origin: $0, size: .zero)) } ?? shape.circle
        case .arrow, .line, .freehand:
            return polyline?.bounds ?? .null
        case .image(_, let frame, _, _):
            return frame
        case .magnifier(let lens):
            return lens.sourceCircle.union(lens.targetCircle)
        case .rectangle(let s), .ellipse(let s), .highlight(let s), .spotlight(let s),
             .pixelate(let s), .blur(let s), .erase(let s), .redact(let s):
            return s.rect
        case .ruler(let s):
            // 이름표도 내용이므로 잘리지 않게 작업 영역을 넓힌다.
            return RulerShape(s, style: style, scale: scale).bounds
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
            let painted = shape.shaft.map { $0.boundingBoxOfPath.insetBy(dx: -half, dy: -half).union(head) } ?? head
            return style.isSketchy ? painted.insetBy(dx: -sketchPad(scale), dy: -sketchPad(scale)) : painted
        case .line, .rectangle, .ellipse:
            let pad = half + (style.isSketchy ? sketchPad(scale) : 0)
            return r.insetBy(dx: -pad, dy: -pad)
        case .freehand:
            return r.insetBy(dx: -half, dy: -half)
        case .number(_, _, let tail):
            // 둥글린 끝과 지시선 끝의 점
            let pad = (tail?.hasLeader == true ? BadgeShape.dotRadius : BadgeShape.tipRounding) * style.badgeRadius(scale: scale)
            return tail == nil ? r : r.insetBy(dx: -pad, dy: -pad)
        case .magnifier:
            // 확대한 원의 그림자
            let pad = style.lineWidth(scale: scale) / 2 + Lens.shadowRadius * scale
            return r.insetBy(dx: -pad, dy: -pad)
        case .highlight, .spotlight, .redact, .pixelate, .blur, .erase, .text, .image, .ruler:
            return r
        }
    }

    /// 손그림 선이 원래 자리에서 벗어날 수 있는 거리
    private func sketchPad(_ scale: CGFloat) -> CGFloat { style.sketchAmplitude(scale: scale) * 1.5 + style.lineWidth(scale: scale) }

    // MARK: 고르기

    /// 선택 상자가 이 주석에 닿는지. 속이 빈 도형의 안쪽만 그은 경우는 빼 준다.
    public func touches(_ box: CGRect, scale: CGFloat) -> Bool {
        switch content {
        case .arrow, .line, .freehand:
            return polyline?.intersects(box) ?? false
        case .rectangle(let s), .ellipse(let s):
            return paintBounds(scale: scale).intersects(box) && (style.fill != .none || !s.rect.contains(box))
        case .number(_, let center, let tail):
            let shape = BadgeShape(center: center, radius: style.badgeRadius(scale: scale), tail: tail)
            return shape.circle.intersects(box) || shape.target.map { Polyline(points: [center, $0]).intersects(box) } ?? false
        case .magnifier(let lens):
            return lens.targetCircle.intersects(box) || lens.sourceCircle.intersects(box)
        case .highlight, .spotlight, .redact, .pixelate, .blur, .erase, .text, .image:
            return bounds(scale: scale).intersects(box)
        case .ruler(let s):
            return Polyline(points: [s.start, s.end]).intersects(box) || RulerShape(s, style: style, scale: scale).label.intersects(box)
        }
    }

    public func hitTest(_ p: CGPoint, scale: CGFloat) -> Bool {
        let tolerance = style.lineWidth(scale: scale) / 2 + 5 * scale
        let isHollow = style.fill == .none
        switch content {
        case .arrow, .line, .freehand:
            return (polyline?.distance(from: p) ?? .infinity) <= tolerance
        case .ruler(let s):
            return Polyline(points: [s.start, s.end]).distance(from: p) <= tolerance || RulerShape(s, style: style, scale: scale).label.contains(p)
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
        case .number(_, let center, let tail):
            let shape = BadgeShape(center: center, radius: style.badgeRadius(scale: scale), tail: tail)
            return p.distance(to: center) <= shape.radius + 3 * scale
                || shape.target.map { Polyline(points: [center, $0]).distance(from: p) <= 4 * scale } ?? false
        case .magnifier(let lens):
            let near = style.lineWidth(scale: scale) / 2 + 5 * scale
            return p.distance(to: lens.target) <= lens.targetRadius
                || abs(p.distance(to: lens.source) - lens.radius) <= near
                || lens.connector.map { Polyline(points: [$0.0, $0.1]).distance(from: p) <= near } ?? false
        case .image(_, let frame, _, _):
            return frame.contains(p)
        case .highlight, .spotlight, .redact, .pixelate, .blur, .erase, .text:
            return bounds(scale: scale).insetBy(dx: -3 * scale, dy: -3 * scale).contains(p)
        }
    }

    // MARK: 손잡이와 이동

    public struct Handle: Equatable {
        public enum Edge { case start, end }
        public enum Role: Equatable {
            case start, end, bend, tail
            case lens(Lens.Part)
            /// 상자에서 움직일 변. 변 가운데 손잡이는 한쪽이 nil 이다.
            case box(x: Edge?, y: Edge?)
        }
        public let role: Role
        public let position: CGPoint

        /// 변 가운데 손잡이가 놓인 변의 길이. 모서리와 선의 손잡이는 nil
        public let sideLength: CGFloat?
        /// 끌 때 움직이지 않는 맞은편 점. ⇧ 로 비율이나 각도를 맞출 수 없는 손잡이는 nil
        public let anchor: CGPoint?

        /// 화면에 보이는 위치만 바꾼다.
        public func moved(to p: CGPoint) -> Handle { Handle(role: role, position: p, sideLength: sideLength, anchor: anchor) }
    }

    public func handles(scale: CGFloat) -> [Handle] {
        switch content {
        case .arrow(let s, let bend):
            return lineEnds(s) + [Handle(role: .bend, position: ArrowCurve(s, bend: bend).point(0.5), sideLength: s.length, anchor: nil)]
        case .line(let s), .ruler(let s):
            return lineEnds(s)
        case .rectangle(let s), .ellipse(let s), .highlight(let s), .spotlight(let s),
             .pixelate(let s), .blur(let s), .erase(let s), .redact(let s):
            return box(s, x: true, y: true, edges: true)
        case .image(_, let frame, _, _):
            return box(Span(frame), x: true, y: true, edges: true)
        case .magnifier(let lens):
            return [Handle(role: .lens(.radius), position: lens.source + CGPoint(x: lens.radius, y: 0), sideLength: nil, anchor: nil),
                    Handle(role: .lens(.target), position: lens.target, sideLength: nil, anchor: nil),
                    Handle(role: .lens(.zoom), position: lens.target + CGPoint(x: lens.targetRadius, y: 0), sideLength: nil, anchor: nil)]
        case .freehand:
            // 가로나 세로로 폭이 없으면 그 방향으로는 늘릴 수 없다.
            let r = bounds(scale: scale)
            return box(Span(r), x: r.width >= scale, y: r.height >= scale, edges: true)
        case .text:
            return box(Span(bounds(scale: scale)), x: true, y: true, edges: false)
        case .number(_, let center, let tail):
            // 삐침이 없을 때도 다시 끌어낼 수 있게 기본 위치에 손잡이를 둔다.
            let position = center + (tail ?? Content.defaultTail).tip * style.badgeRadius(scale: scale)
            return [Handle(role: .tail, position: position, sideLength: nil, anchor: center)]
        }
    }

    private func lineEnds(_ s: Span) -> [Handle] {
        [Handle(role: .start, position: s.start, sideLength: nil, anchor: s.end),
         Handle(role: .end, position: s.end, sideLength: nil, anchor: s.start)]
    }

    private func box(_ s: Span, x canX: Bool, y canY: Bool, edges: Bool) -> [Handle] {
        func at(_ x: Handle.Edge?, _ y: Handle.Edge?) -> CGPoint {
            func pick(_ e: Handle.Edge?, _ a: CGFloat, _ b: CGFloat) -> CGFloat { e == nil ? (a + b) / 2 : e == .start ? a : b }
            return CGPoint(x: pick(x, s.start.x, s.end.x), y: pick(y, s.start.y, s.end.y))
        }
        var result: [Handle] = []
        if canX, canY {
            for (x, y) in [(.start, .start), (.end, .end), (.start, .end), (.end, .start)] as [(Handle.Edge, Handle.Edge)] {
                result.append(Handle(role: .box(x: x, y: y), position: at(x, y), sideLength: nil,
                                     anchor: at(x == .start ? .end : .start, y == .start ? .end : .start)))
            }
        }
        guard edges else { return result }
        for y in [.start, .end] as [Handle.Edge] where canY {
            result.append(Handle(role: .box(x: nil, y: y), position: at(nil, y), sideLength: canX ? s.rect.width : nil, anchor: nil))
        }
        for x in [.start, .end] as [Handle.Edge] where canX {
            result.append(Handle(role: .box(x: x, y: nil), position: at(x, nil), sideLength: canY ? s.rect.height : nil, anchor: nil))
        }
        return result
    }

    /// 손잡이를 `p` 로 옮긴다. 끄는 동안에는 매번 시작할 때의 주석에 대고 불러야 폭이 0 을 지나도 모양을 잃지 않는다.
    /// `free` 면 번호의 핀을 끝까지 늘인다.
    public mutating func moveHandle(_ role: Handle.Role, to p: CGPoint, scale: CGFloat, free: Bool = false) {
        isClipped = false
        switch (role, content) {
        case (.start, .ruler(let s)): content = .ruler(Span(Span.aligned(p, to: s), s.end))
        case (.end, .ruler(let s)): content = .ruler(Span(s.start, Span.aligned(p, to: s)))
        case (.start, _): span = span.map { Span(p, $0.end) }
        case (.end, _): span = span.map { Span($0.start, p) }
        case (.bend, .arrow(let s, _)):
            let d = s.end - s.start, offset = p - (s.start + s.end) * 0.5
            let lengthSquared = d.x * d.x + d.y * d.y
            guard lengthSquared > 0 else { return }
            let bend = min(max((offset.y * d.x - offset.x * d.y) / lengthSquared, -2), 2)
            // 거의 곧으면 완전히 편다.
            content = .arrow(s, bend: abs(bend) < 0.03 ? 0 : bend)
        case (.tail, .number(_, let center, _)):
            let offset = (p - center) * (1 / style.badgeRadius(scale: scale)), length = hypot(offset.x, offset.y)
            if length < BadgeShape.minimumTail {
                tail = nil
            } else if free || length > Tail.leaderLength {
                tail = Tail(tip: offset, stretchesPin: free)
            } else {
                // 가까우면 방향만 따르고 길이는 늘 같게 해서 번호마다 모양이 같다.
                tail = Tail(tip: offset).pin
            }
        case (.box(let x, let y), .text):
            resizeText(x, y, to: p, scale)
        case (.box(let x, let y), .freehand(let points)):
            let from = bounds(scale: scale), to = Self.moving(x, y, of: Span(from), to: p)
            func map(_ v: CGFloat, _ low: CGFloat, _ length: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
                length > 0 ? a + (v - low) / length * (b - a) : v
            }
            content = .freehand(points.map {
                CGPoint(x: map($0.x, from.minX, from.width, to.start.x, to.end.x), y: map($0.y, from.minY, from.height, to.start.y, to.end.y))
            })
        case (.box(let x, let y), _):
            span = span.map { Self.moving(x, y, of: $0, to: p) }
        case (.lens(let part), .magnifier(var lens)):
            lens.move(part, to: p)
            content = .magnifier(lens)
        case (.bend, _), (.tail, _), (.lens, _):
            break
        }
    }

    private static func moving(_ x: Handle.Edge?, _ y: Handle.Edge?, of s: Span, to p: CGPoint) -> Span {
        var s = s
        if x == .start { s.start.x = p.x } else if x == .end { s.end.x = p.x }
        if y == .start { s.start.y = p.y } else if y == .end { s.end.y = p.y }
        return s
    }

    /// 맞은편 모서리를 그대로 두고 글자 크기를 바꾼다.
    private mutating func resizeText(_ x: Handle.Edge?, _ y: Handle.Edge?, to p: CGPoint, _ scale: CGFloat) {
        guard case .text(let text, _) = content else { return }
        let r = bounds(scale: scale)
        let anchor = CGPoint(x: x == .start ? r.maxX : r.minX, y: y == .start ? r.maxY : r.minY)
        let corner = CGPoint(x: x == .start ? r.minX : r.maxX, y: y == .start ? r.minY : r.maxY)
        // 대각선 방향으로 얼마나 움직였는지만 본다.
        let d = corner - anchor, q = p - anchor
        let factor = (q.x * d.x + q.y * d.y) / max(d.x * d.x + d.y * d.y, 1)
        style.size = Style.size(forFontSize: style.fontSize(scale: 1) * factor)
        let new = bounds(scale: scale).size
        content = .text(text, at: CGPoint(x: x == .start ? anchor.x - new.width : anchor.x,
                                          y: y == .start ? anchor.y - new.height : anchor.y))
    }

    /// 원본을 90° 돌릴 때 함께 돌린다. `map` 은 점을 옮기는 함수다.
    mutating func rotate(clockwise: Bool, scale: CGFloat, map: (CGPoint) -> CGPoint) {
        func mapped(_ s: Span) -> Span { Span(map(s.start), map(s.end)) }
        func box(_ r: CGRect) -> CGRect { mapped(Span(r)).rect }
        switch content {
        case .arrow(let s, let bend):
            // 돌려도 왼쪽·오른쪽이 바뀌지 않으므로 휜 방향은 그대로다.
            content = .arrow(mapped(s), bend: bend)
        case .line(let s), .rectangle(let s), .ellipse(let s), .highlight(let s), .spotlight(let s),
             .pixelate(let s), .blur(let s), .erase(let s), .redact(let s), .ruler(let s):
            content = Content(kind, mapped(s))
        case .freehand(let points):
            content = .freehand(points.map(map))
        case .text(let text, let origin):
            // 글자는 똑바로 서 있어 크기가 그대로이므로 가운데를 옮긴다. 상자의 모서리를 쓰면 돌렸다 되돌릴 때 어긋난다.
            let size = bounds(scale: scale).size
            let center = map(CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2))
            content = .text(text, at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
        case .number(let number, let center, let tail):
            let turn: (CGPoint) -> CGPoint = clockwise ? { CGPoint(x: -$0.y, y: $0.x) } : { CGPoint(x: $0.y, y: -$0.x) }
            content = .number(number, at: map(center), tail: tail.map { Tail(tip: turn($0.tip), stretchesPin: $0.stretchesPin) })
        case .image(let id, let frame, let opacity, let turns):
            content = .image(id, frame: box(frame), opacity: opacity, turns: (turns + (clockwise ? 1 : 3)) % 4)
        case .magnifier(var lens):
            lens.source = map(lens.source)
            lens.target = map(lens.target)
            content = .magnifier(lens)
        }
    }

    public mutating func translate(dx: CGFloat, dy: CGFloat) {
        isClipped = false
        let d = CGPoint(x: dx, y: dy)
        switch content {
        case .text(let text, let p): content = .text(text, at: p + d)
        case .number(let number, let p, let tail): content = .number(number, at: p + d, tail: tail)
        case .freehand(let points): content = .freehand(points.map { $0 + d })
        case .image(let id, let frame, let opacity, let turns): content = .image(id, frame: frame.offsetBy(dx: dx, dy: dy), opacity: opacity, turns: turns)
        case .magnifier(var lens):
            lens.source = lens.source + d
            lens.target = lens.target + d
            content = .magnifier(lens)
        case .arrow(let s, _), .line(let s), .rectangle(let s), .ellipse(let s), .highlight(let s),
             .spotlight(let s), .pixelate(let s), .blur(let s), .erase(let s), .redact(let s), .ruler(let s):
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

/// 돋보기. `source` 둘레 `radius` 안을 `zoom` 배로 키워 `target` 에 보여 준다.
public struct Lens: Equatable, Codable {
    public var source: CGPoint
    public var radius: CGFloat
    public var target: CGPoint
    public var zoom: CGFloat

    public enum Part: Equatable { case radius, target, zoom }

    static let shadowRadius: CGFloat = 10

    /// 확대한 원을 오른쪽 위에 둔다.
    public init(source: CGPoint, radius: CGFloat, zoom: CGFloat = 2) {
        self.source = source
        self.radius = max(radius, 1)
        self.zoom = zoom
        let reach = self.radius * (1 + zoom) * 1.15
        target = source + CGPoint(x: reach * 0.8, y: -reach * 0.6)
    }

    public var targetRadius: CGFloat { radius * zoom }
    var sourceCircle: CGRect { CGRect(x: source.x - radius, y: source.y - radius, width: radius * 2, height: radius * 2) }
    var targetCircle: CGRect {
        CGRect(x: target.x - targetRadius, y: target.y - targetRadius, width: targetRadius * 2, height: targetRadius * 2)
    }

    /// 두 원의 가장자리를 잇는 선. 겹치면 없다.
    var connector: (CGPoint, CGPoint)? {
        let d = target - source, length = hypot(d.x, d.y)
        guard length > radius + targetRadius else { return nil }
        let u = d * (1 / length)
        return (source + u * radius, target - u * targetRadius)
    }

    mutating func move(_ part: Part, to p: CGPoint) {
        switch part {
        case .radius: radius = max(p.distance(to: source), 2)
        case .target: target = p
        // 확대한 원의 크기로 배율을 정한다.
        case .zoom: zoom = min(max(p.distance(to: target) / radius, 1.2), 8)
        }
    }
}

/// 번호의 원과 삐침
struct BadgeShape {
    /// 원의 반지름에 대한 비율: 삐침 끝을 둥글게 하는 반지름, 삐침으로 볼 최소 길이, 지시선 굵기와 끝 점의 반지름
    static let tipRounding: CGFloat = 0.08
    static let minimumTail: CGFloat = 1.15
    static let leaderWidth: CGFloat = 0.14
    static let dotRadius: CGFloat = 0.2

    let center: CGPoint
    let radius: CGFloat
    let tail: Annotation.Tail?

    init(center: CGPoint, radius: CGFloat, tail: Annotation.Tail?) {
        self.center = center
        self.radius = radius
        self.tail = tail
    }

    var circle: CGRect { CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2) }
    /// 가리키는 곳
    var target: CGPoint? { tail.map { center + $0.tip * radius } }
    /// 핀의 끝. 지시선이 있으면 그 시작점이다.
    var pinTip: CGPoint? {
        guard let tail else { return nil }
        return tail.hasLeader ? center + tail.tip * (Annotation.Tail.pinLength / tail.length * radius) : target
    }

    /// 원의 옆면에서 시작해 오목하게 좁아지는 핀
    var pinPath: CGPath? {
        guard let tail, let tip = pinTip, tail.length > 0 else { return nil }
        let length = min(tail.length, tail.hasLeader ? Annotation.Tail.pinLength : .infinity)
        let along = tail.tip * (1 / tail.length), side = CGPoint(x: -along.y, y: along.x)
        func point(_ a: CGFloat, _ s: CGFloat) -> CGPoint { center + (along * a + side * s) * radius }
        let path = CGMutablePath()
        // 시작점은 테두리 두께까지 원 안에 들어가게 해서 어깨가 튀어나오지 않게 한다.
        let neck = 1 + (length - 1) * 0.25
        path.move(to: point(0.5, 0.76))
        path.addQuadCurve(to: tip, control: point(neck, 0.22))
        path.addQuadCurve(to: point(0.5, -0.76), control: point(neck, -0.22))
        path.closeSubpath()
        return path
    }
}
