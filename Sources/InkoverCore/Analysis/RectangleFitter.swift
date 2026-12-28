import CoreGraphics

/// 네 변을 따로 옮기지 않고, 영역 안에서 "진짜 사각형"으로 보이는 조합을 함께 고른다.
///
/// 변마다 후보 경계를 모은다. 길고 곧은 경계선, 내용이 시작하는 줄, 처음 영역의 변이다.
/// 조합마다 각 변이 그럴듯한지 본다. 나머지 두 변 사이에서 경계가 거의 끊김 없이 이어지거나(카드의 변),
/// 변 바깥이 영역 끝까지 비어 있으면(여백을 걷어 낸 변) 그럴듯하다. 처음 영역의 변을 그대로 둔 것도 받아 준다.
/// 그럴듯한 사각형을 "바깥 겹부터" 늘어놓는다. 처음 영역의 변을 그대로 둔 개수가 적은 것, 그다음 큰 것이 먼저다.
/// 그래서 첫 `A` 는 배경과 내용 사이의 가장 바깥 경계에, 다시 누르면 그 안의 다음 겹에 맞는다.
struct RectangleFitter {
    private let bitmap: Bitmap
    private let w: Int, h: Int
    private let background: Bitmap.Pixel
    private let minimumLine: Int
    private let corner: Int
    /// 바깥을 가로질러도 봐 주는 가는 선의 두께
    private let thin: Int

    /// 경계로 볼 색 차이 (ContentEdges 와 같다)
    private static let difference = 4
    /// 경계가 나머지 두 변 사이에서 이 비율 넘게 끊김 없이 이어져야 변으로 본다.
    static let edgeRatio: CGFloat = 0.9
    /// 변마다 경계선 후보를 이만큼만 둔다.
    private static let perSide = 10

    init?(_ bitmap: Bitmap, scale: CGFloat) {
        guard bitmap.width >= 4, bitmap.height >= 4 else { return nil }
        self.bitmap = bitmap
        w = bitmap.width
        h = bitmap.height
        background = bitmap.borderColor(PixelBox(CGRect(x: 0, y: 0, width: w, height: h))).color
        minimumLine = max(Int((24 * scale).rounded()), 8)
        corner = max(Int((14 * scale).rounded()), 4)
        thin = max(Int((2 * scale).rounded()), 2)
    }

    /// 한 변의 후보. `position` 은 사각형의 변이 놓일 픽셀 경계(0...길이)다.
    private struct Candidate {
        let position: Int
        /// 처음 영역의 변 그대로인지
        let isKept: Bool
        /// 경계가 끊기지 않고 이어진 구간들. 다른 축을 따라 [시작, 끝) 이다.
        let runs: [(Int, Int)]
        /// 변 바깥(영역 끝까지) 띠에서 배경이 아닌 칸 수의 누적. 다른 축을 따라 센다.
        /// 처음 영역의 변이면 그 변의 줄에서 배경이 아닌 칸 수의 누적이다.
        let outside: [Int32]
        /// 바깥 띠에 내용이 있는 칸(다른 축 위치) 수의 누적
        let touched: [Int]
    }

    struct Result {
        let rect: PixelBox
        /// 경계선이 아니라 "바깥이 비어서" 고른 변. 글자처럼 여백을 둘 수 있다.
        let open: (top: Bool, left: Bool, bottom: Bool, right: Bool)
    }

    private func isContent(_ x: Int, _ y: Int) -> Bool { !bitmap[x, y].isSimilar(to: background, tolerance: ContentFitter.tolerance) }
    private func differs(_ a: Bitmap.Pixel, _ b: Bitmap.Pixel) -> Bool { !a.isSimilar(to: b, tolerance: Self.difference) }

    /// 가장 바깥 겹의 사각형. 처음 영역 그대로이거나 찾지 못하면 nil
    func best() -> Result? { ranked().first }

    /// 그럴듯한 사각형들. 바깥 겹부터: 처음 영역의 변을 그대로 둔 개수가 적은 것, 그다음 넓은 것이 먼저다.
    /// 처음 영역 그대로인 것은 뺀다.
    func ranked() -> [Result] {
        let rows = candidates(horizontal: true), columns = candidates(horizontal: false)
        let tops = rows.top, bottoms = rows.bottom, lefts = columns.top, rights = columns.bottom
        var found: [(kept: Int, area: Int, result: Result)] = []
        let minimum = 4
        for t in tops {
            for b in bottoms where b.position - t.position >= minimum {
                for l in lefts {
                    for r in rights where r.position - l.position >= minimum {
                        if t.isKept, b.isKept, l.isKept, r.isKept { continue }
                        let jt = judge(t, from: l.position, to: r.position), jb = judge(b, from: l.position, to: r.position)
                        guard jt.valid, jb.valid else { continue }
                        let jl = judge(l, from: t.position, to: b.position), jr = judge(r, from: t.position, to: b.position)
                        guard jl.valid, jr.valid else { continue }
                        let kept = [t, b, l, r].filter(\.isKept).count
                        let area = (b.position - t.position) * (r.position - l.position)
                        let rect = PixelBox(CGRect(x: l.position, y: t.position, width: r.position - l.position, height: b.position - t.position))
                        found.append((kept, area, Result(rect: rect, open: (jt.open, jl.open, jb.open, jr.open))))
                    }
                }
            }
        }
        return found.sorted { $0.kept != $1.kept ? $0.kept < $1.kept : $0.area > $1.area }.map(\.result)
    }

    /// 변 하나가 그럴듯한지와, 그것이 "바깥이 비어서"인지
    /// 처음 영역의 변은 그 줄에 내용이 걸쳐 있을 때만 받아 준다. 비어 있으면 더 안쪽으로 줄일 수 있다.
    private func judge(_ c: Candidate, from start: Int, to end: Int) -> (valid: Bool, open: Bool) {
        if c.isKept { return (c.outside[end] > c.outside[start], false) }
        let inset = min(corner, (end - start) / 10)
        let s = start + inset, e = end - inset
        // 글자 줄의 아랫선처럼 띄엄띄엄 이어진 것은 경계가 아니다. 가장 길게 이어진 구간의 비율을 본다.
        let longest = c.runs.map { max(0, min($0.1, e) - max($0.0, s)) }.max() ?? 0
        if e > s, CGFloat(longest) >= Self.edgeRatio * CGFloat(e - s) { return (true, false) }
        // 바깥 띠가 비어 있어야 열린 변이다. 내용을 잘라 낸 것이 아니어야 한다.
        // 다만 가는 선(구분선)이 바깥을 가로질러 지나가는 것은 봐 준다.
        return (c.touched[end] - c.touched[start] <= thin, true)
    }

    /// 영역의 변
    enum Side: CaseIterable { case top, left, bottom, right }

    /// 다른 세 변은 그대로 두고, `side` 를 안쪽에서 가장 가까운 그럴듯한 경계로 옮긴 위치(비트맵 좌표). 없으면 nil
    func nextPosition(_ side: Side) -> Int? {
        let horizontal = side == .top || side == .bottom
        let lists = candidates(horizontal: horizontal)
        let span = horizontal ? w : h
        switch side {
        case .top, .left:
            return lists.top.filter { !$0.isKept && $0.position > 0 && judge($0, from: 0, to: span).valid }
                .map(\.position).min()
        case .bottom, .right:
            let end = horizontal ? h : w
            return lists.bottom.filter { !$0.isKept && $0.position < end && judge($0, from: 0, to: span).valid }
                .map(\.position).max()
        }
    }

    // MARK: 후보

    /// `horizontal` 이면 위·아래 변(가로줄), 아니면 왼쪽·오른쪽 변(세로줄)의 후보.
    /// 반환의 top 은 앞쪽(위·왼쪽), bottom 은 뒤쪽(아래·오른쪽) 변이다.
    private func candidates(horizontal: Bool) -> (top: [Candidate], bottom: [Candidate]) {
        let count = horizontal ? h : w, length = horizontal ? w : h
        func pixel(_ line: Int, _ t: Int) -> Bitmap.Pixel { horizontal ? bitmap[t, line] : bitmap[line, t] }
        func content(_ line: Int, _ t: Int) -> Bool { horizontal ? isContent(t, line) : isContent(line, t) }
        /// 줄 `line` 이 `t` 에서 앞뒤와 같은 색으로 이어지는지
        func smooth(_ line: Int, _ t: Int) -> Bool {
            let p = pixel(line, t)
            return (t == 0 || p.isSimilar(to: pixel(line, t - 1), tolerance: Self.difference))
                && (t == length - 1 || p.isSimilar(to: pixel(line, t + 1), tolerance: Self.difference))
        }
        /// 경계 `position`(줄 position-1 과 position 사이)이 `t` 에서 경계인지.
        /// 진짜 경계는 적어도 한쪽 면이 같은 색으로 이어진다. 사진의 잡음은 양쪽이 다 바뀐다.
        func isEdge(_ position: Int, _ t: Int) -> Bool {
            position > 0 && position < count && differs(pixel(position - 1, t), pixel(position, t))
                && (smooth(position - 1, t) || smooth(position, t))
        }

        // 줄 사이 경계의 세기
        var strength = [Int](repeating: 0, count: count + 1)
        for p in 1..<count { strength[p] = (0..<length).reduce(0) { $0 + (isEdge(p, $1) ? 1 : 0) } }
        // 내용이 처음과 마지막으로 나오는 줄
        let lines = (0..<count).filter { line in (0..<length).contains { content(line, $0) } }

        func pick(_ range: ClosedRange<Int>, extra: [Int]) -> [Int] {
            let strong = range.filter { strength[$0] >= minimumLine }.sorted { strength[$0] > strength[$1] }.prefix(Self.perSide)
            return Array(Set(Array(strong) + extra.filter(range.contains)))
        }
        let front = pick(1...(count - 1), extra: lines.first.map { [$0] } ?? [])
        let back = pick(1...(count - 1), extra: lines.last.map { [$0 + 1] } ?? [])

        func build(_ positions: [Int], front isFront: Bool) -> [Candidate] {
            // 바깥 띠를 한 줄씩 넓혀 가며 누적한다.
            let order = positions.sorted(by: isFront ? (<) : (>))
            var column = [Int32](repeating: 0, count: length)
            var line = isFront ? 0 : count - 1
            var result: [Candidate] = []
            for position in order {
                // 앞쪽 변이면 0..<position, 뒤쪽 변이면 position..<count 가 바깥이다.
                while isFront ? line < position : line >= position {
                    for t in 0..<length where content(line, t) { column[t] += 1 }
                    line += isFront ? 1 : -1
                }
                var outside = [Int32](repeating: 0, count: length + 1)
                var touched = [Int](repeating: 0, count: length + 1)
                var runs: [(Int, Int)] = []
                var start = -1
                for t in 0...length {
                    // 사각형 안쪽 면이 배경색이면 이웃한 물체의 변이다(카드 사이 간격 너머의 옆 카드). 이 사각형의 변이 아니다.
                    let on = t < length && isEdge(position, t) && content(isFront ? position : position - 1, t)
                    if on, start < 0 { start = t }
                    if !on, start >= 0 {
                        runs.append((start, t))
                        start = -1
                    }
                    if t < length {
                        outside[t + 1] = outside[t] + column[t]
                        touched[t + 1] = touched[t] + (column[t] > 0 ? 1 : 0)
                    }
                }
                result.append(Candidate(position: position, isKept: false, runs: runs, outside: outside, touched: touched))
            }
            // 처음 영역의 변은 바깥 대신 그 변의 줄에 걸친 내용을 센다.
            let edgeLine = isFront ? 0 : count - 1
            var onLine = [Int32](repeating: 0, count: length + 1)
            for t in 0..<length { onLine[t + 1] = onLine[t] + (content(edgeLine, t) ? 1 : 0) }
            return result + [Candidate(position: isFront ? 0 : count, isKept: true, runs: [], outside: onLine, touched: [])]
        }
        return (build(front, front: true), build(back, front: false))
    }
}
