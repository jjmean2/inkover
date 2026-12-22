import CoreGraphics

/// 씨앗이 같으면 같은 순서로 나오는 난수
struct SeededRandom {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed }

    /// -1...1
    mutating func next() -> CGFloat {
        // SplitMix64
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return CGFloat(z >> 11) / CGFloat(1 << 53) * 2 - 1
    }
}

/// 손으로 그린 듯한 선. 조금씩 다르게 두 번 그어 연필로 덧그린 느낌을 낸다.
struct Sketch {
    private var random: SeededRandom
    let amplitude: CGFloat

    init(seed: UInt64, amplitude: CGFloat) {
        random = SeededRandom(seed)
        self.amplitude = amplitude
    }

    /// 두 점을 잇는 흔들리는 선
    mutating func line(_ a: CGPoint, _ b: CGPoint, into path: CGMutablePath, passes: Int = 2) {
        let length = a.distance(to: b)
        guard length > 0 else { return }
        // 짧은 선이 지나치게 구불거리지 않게 한다.
        let amp = min(amplitude, length * 0.08)
        let u = (b - a) * (1 / length), n = CGPoint(x: -u.y, y: u.x)
        for _ in 0..<passes {
            let start = a + CGPoint(x: random.next(), y: random.next()) * (amp * 0.6)
            let end = b + CGPoint(x: random.next(), y: random.next()) * (amp * 0.6)
            let t = 0.5 + random.next() * 0.15
            let control = a + (b - a) * t + n * (random.next() * amp * 1.5)
            path.move(to: start)
            path.addQuadCurve(to: end, control: control)
        }
    }

    /// 2차 곡선을 통째로 흔든다. 토막으로 나누면 이음매에서 꺾여 보인다.
    mutating func curve(_ a: CGPoint, _ control: CGPoint, _ b: CGPoint, into path: CGMutablePath) {
        let amp = min(amplitude, a.distance(to: b) * 0.08)
        for _ in 0..<2 {
            path.move(to: a + CGPoint(x: random.next(), y: random.next()) * (amp * 0.6))
            path.addQuadCurve(to: b + CGPoint(x: random.next(), y: random.next()) * (amp * 0.6),
                              control: control + CGPoint(x: random.next(), y: random.next()) * (amp * 2))
        }
    }

    /// 꼭짓점을 조금씩 지나치는 사각형
    mutating func rectangle(_ r: CGRect, into path: CGMutablePath) {
        let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4]
            let d = b - a, length = hypot(d.x, d.y)
            guard length > 0 else { continue }
            let over = d * (min(amplitude, length * 0.1) / length)
            line(a - over * CGFloat(0.5 + random.next() * 0.3), b + over * CGFloat(0.5 + random.next() * 0.3), into: path)
        }
    }

    /// 시작과 끝이 조금 겹치는 원
    mutating func ellipse(_ r: CGRect, into path: CGMutablePath) {
        let c = CGPoint(x: r.midX, y: r.midY)
        for pass in 0..<2 {
            let start = random.next() * .pi, count = 18
            let points: [CGPoint] = (0...count).map { i in
                let angle = start + CGFloat(i) / CGFloat(count) * (.pi * 2 + 0.35)
                let wobble = 1 + random.next() * min(amplitude / max(min(r.width, r.height), 1), 0.04) * CGFloat(pass + 1)
                return CGPoint(x: c.x + cos(angle) * r.width / 2 * wobble, y: c.y + sin(angle) * r.height / 2 * wobble)
            }
            path.move(to: points[0])
            for (a, b) in zip(points, points.dropFirst()).dropFirst() { path.addQuadCurve(to: (a + b) * 0.5, control: a) }
            path.addLine(to: points[points.count - 1])
        }
    }
}
