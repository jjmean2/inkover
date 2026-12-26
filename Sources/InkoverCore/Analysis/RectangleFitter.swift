import CoreGraphics

/// 네 변을 따로 옮기지 않고, 영역 안에서 "진짜 사각형"으로 보이는 조합을 함께 고른다.
///
/// 변마다 후보 경계를 모은다. 길고 곧은 경계선, 내용이 시작하는 줄, 처음 영역의 변이다.
/// 조합마다 각 변에 점수를 준다. 나머지 두 변 사이 전체에 걸쳐 경계가 이어지거나(카드의 변),
/// 변 바깥이 영역 끝까지 비어 있으면(글 문단) 높다. 서로 다른 물체의 변을 섞으면 경계가 끝까지 이어지지 않아 낮다.
/// 네 변이 모두 기준을 넘는 조합 중 합계가 가장 높은 것을 고르고, 비기면 큰 쪽을 고른다.
struct RectangleFitter {
    private let bitmap: Bitmap
    private let w: Int, h: Int
    private let background: Bitmap.Pixel
    private let minimumLine: Int
    private let corner: Int

    /// 경계로 볼 색 차이 (ContentEdges 와 같다)
    private static let difference = 4
    /// 변 하나가 이 점수를 넘어야 사각형으로 본다.
    static let passing: CGFloat = 0.6
    /// 처음 영역의 변을 그대로 둘 때의 점수. 바깥을 볼 수 없으므로 중간 값이다.
    static let keepScore: CGFloat = 0.7
    /// 바깥이 비어서 고른 변의 점수. 경계선이 끝까지 이어진 변(1)보다 낮게 해서, 둘레의 것까지 다 감싼 큰 사각형보다
    /// 경계가 뚜렷한 카드를 고르게 한다.
    static let openScore: CGFloat = 0.8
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
    }

    /// 한 변의 후보. `position` 은 사각형의 변이 놓일 픽셀 경계(0...길이)다.
    private struct Candidate {
        let position: Int
        /// 처음 영역의 변 그대로인지
        let isKept: Bool
        /// 경계가 끊기지 않고 이어진 구간들. 다른 축을 따라 [시작, 끝) 이다.
        let runs: [(Int, Int)]
        /// 변 바깥(영역 끝까지) 띠에서 배경이 아닌 칸 수의 누적. 다른 축을 따라 센다.
        let outside: [Int32]
    }

    struct Result {
        let rect: PixelBox
        /// 경계선이 아니라 "바깥이 비어서" 고른 변. 글자처럼 여백을 둘 수 있다.
        let open: (top: Bool, left: Bool, bottom: Bool, right: Bool)
    }

    private func isContent(_ x: Int, _ y: Int) -> Bool { !bitmap[x, y].isSimilar(to: background, tolerance: ContentFitter.tolerance) }
    private func differs(_ a: Bitmap.Pixel, _ b: Bitmap.Pixel) -> Bool { !a.isSimilar(to: b, tolerance: Self.difference) }

    /// 가장 그럴듯한 사각형. 처음 영역 그대로이거나 찾지 못하면 nil
    func best() -> Result? {
        let rows = candidates(horizontal: true), columns = candidates(horizontal: false)
        let tops = rows.top, bottoms = rows.bottom, lefts = columns.top, rights = columns.bottom
        var best: (score: CGFloat, area: Int, result: Result)?
        let minimum = 4
        for t in tops {
            for b in bottoms where b.position - t.position >= minimum {
                for l in lefts {
                    for r in rights where r.position - l.position >= minimum {
                        if t.isKept, b.isKept, l.isKept, r.isKept { continue }
                        let st = score(t, from: l.position, to: r.position), sb = score(b, from: l.position, to: r.position)
                        guard st.value >= Self.passing, sb.value >= Self.passing else { continue }
                        let sl = score(l, from: t.position, to: b.position), sr = score(r, from: t.position, to: b.position)
                        guard sl.value >= Self.passing, sr.value >= Self.passing else { continue }
                        let total = st.value + sb.value + sl.value + sr.value
                        let area = (b.position - t.position) * (r.position - l.position)
                        if let current = best, total < current.score - 0.05 || (total < current.score + 0.05 && area <= current.area) { continue }
                        let rect = PixelBox(CGRect(x: l.position, y: t.position, width: r.position - l.position, height: b.position - t.position))
                        best = (total, area, Result(rect: rect, open: (st.open, sl.open, sb.open, sr.open)))
                    }
                }
            }
        }
        return best?.result
    }

    /// 변 하나의 점수와, 그 점수가 "바깥이 비어서"인지
    private func score(_ c: Candidate, from start: Int, to end: Int) -> (value: CGFloat, open: Bool) {
        if c.isKept { return (Self.keepScore, false) }
        let inset = min(corner, (end - start) / 10)
        let s = start + inset, e = end - inset
        // 글자 줄의 아랫선처럼 띄엄띄엄 이어진 것은 경계가 아니다. 가장 길게 이어진 구간의 비율을 본다.
        let longest = c.runs.map { max(0, min($0.1, e) - max($0.0, s)) }.max() ?? 0
        let edge = e > s ? CGFloat(longest) / CGFloat(e - s) : 0
        let filled = CGFloat(c.outside[end] - c.outside[start])
        // 바깥 띠가 완전히 비어 있어야 열린 변이다. 몇 칸이라도 있으면 내용을 잘라 낸 것이다.
        let open: CGFloat = filled == 0 ? Self.openScore : 0
        return edge >= open ? (edge, false) : (open, true)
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
            return lists.top.filter { !$0.isKept && $0.position > 0 && score($0, from: 0, to: span).value >= Self.passing }
                .map(\.position).min()
        case .bottom, .right:
            let end = horizontal ? h : w
            return lists.bottom.filter { !$0.isKept && $0.position < end && score($0, from: 0, to: span).value >= Self.passing }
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
                var runs: [(Int, Int)] = []
                var start = -1
                for t in 0...length {
                    let on = t < length && isEdge(position, t)
                    if on, start < 0 { start = t }
                    if !on, start >= 0 {
                        runs.append((start, t))
                        start = -1
                    }
                    if t < length { outside[t + 1] = outside[t] + column[t] }
                }
                result.append(Candidate(position: position, isKept: false, runs: runs, outside: outside))
            }
            let none = [Int32](repeating: 0, count: length + 1)
            return result + [Candidate(position: isFront ? 0 : count, isKept: true, runs: [], outside: none)]
        }
        return (build(front, front: true), build(back, front: false))
    }
}
