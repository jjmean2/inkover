import CoreGraphics

/// 드래그로 정하는 두 점. 선은 시작과 끝, 상자는 마주 보는 두 꼭짓점이다.
public struct Span: Equatable, Codable {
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
    public var length: CGFloat { start.distance(to: end) }
}

extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CGPoint, k: CGFloat) -> CGPoint { CGPoint(x: a.x * k, y: a.y * k) }
    public func distance(to o: CGPoint) -> CGFloat { hypot(o.x - x, o.y - y) }
}

/// 이어진 선분들
struct Polyline {
    let points: [CGPoint]

    var bounds: CGRect {
        guard let first = points.first else { return .null }
        var lo = first, hi = first
        for p in points {
            lo = CGPoint(x: min(lo.x, p.x), y: min(lo.y, p.y))
            hi = CGPoint(x: max(hi.x, p.x), y: max(hi.y, p.y))
        }
        return Span(lo, hi).rect
    }

    private var segments: [(CGPoint, CGPoint)] {
        points.count == 1 ? [(points[0], points[0])] : Array(zip(points, points.dropFirst()))
    }

    func distance(from p: CGPoint) -> CGFloat {
        segments.map { a, b in
            let d = b - a
            let lengthSquared = d.x * d.x + d.y * d.y
            guard lengthSquared > 0 else { return p.distance(to: a) }
            let t = min(max(((p.x - a.x) * d.x + (p.y - a.y) * d.y) / lengthSquared, 0), 1)
            return p.distance(to: a + d * t)
        }.min() ?? .infinity
    }

    func intersects(_ box: CGRect) -> Bool {
        segments.contains { a, b in
            // 선분에서 상자의 가로·세로 범위 안에 있는 구간이 남는지 본다.
            let d = b - a
            var enter: CGFloat = 0, leave: CGFloat = 1
            for (origin, delta, low, high) in [(a.x, d.x, box.minX, box.maxX), (a.y, d.y, box.minY, box.maxY)] {
                if delta == 0 {
                    if origin < low || origin > high { return false }
                } else {
                    let t1 = (low - origin) / delta, t2 = (high - origin) / delta
                    enter = max(enter, min(t1, t2))
                    leave = min(leave, max(t1, t2))
                }
            }
            return enter <= leave
        }
    }
}

/// 휠 수 있는 화살표의 중심선. `bend` 는 가운데가 옆으로 밀려난 거리를 화살표 길이로 나눈 값이다.
struct ArrowCurve {
    let span: Span
    let control: CGPoint

    init(_ span: Span, bend: CGFloat) {
        self.span = span
        let d = span.end - span.start
        // 2차 곡선은 가운데가 조절점까지의 절반만 움직이므로 두 배로 민다.
        control = (span.start + span.end) * 0.5 + CGPoint(x: -d.y, y: d.x) * (bend * 2)
    }

    func point(_ t: CGFloat) -> CGPoint {
        span.start * ((1 - t) * (1 - t)) + control * (2 * t * (1 - t)) + span.end * (t * t)
    }

    var polyline: Polyline { Polyline(points: (0...32).map { point(CGFloat($0) / 32) }) }

    /// 끝에서 곡선을 따라 `distance` 만큼 되돌아온 위치
    func parameter(beforeEnd distance: CGFloat) -> CGFloat {
        let steps = 256
        var walked: CGFloat = 0, last = span.end
        for i in (0..<steps).reversed() {
            let p = point(CGFloat(i) / CGFloat(steps))
            let step = p.distance(to: last)
            if walked + step >= distance {
                return (CGFloat(i) + (step > 0 ? (walked + step - distance) / step : 0)) / CGFloat(steps)
            }
            walked += step
            last = p
        }
        return 0
    }
}

extension Span {
    var isVertical: Bool { abs(end.y - start.y) > abs(end.x - start.x) }

    /// 가로나 세로로 놓인 `s` 의 방향을 벗어나지 않게 `p` 를 옮긴다.
    static func aligned(_ p: CGPoint, to s: Span) -> CGPoint {
        s.isVertical ? CGPoint(x: s.start.x, y: p.y) : CGPoint(x: p.x, y: s.start.y)
    }
}

extension CGPoint {
    static func * (k: CGFloat, p: CGPoint) -> CGPoint { p * k }
}
