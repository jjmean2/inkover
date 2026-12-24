import CoreGraphics

/// 스크린샷 속의 길고 곧은 경계선. 창, 카드, 구분선처럼 화면을 나누는 선이다.
/// 글자 획처럼 짧은 경계는 빼서, 스냅이 엉뚱한 곳에 붙지 않게 한다.
public struct ContentEdges: Equatable {
    /// `position` 에 놓인 선이 `range` 에 걸쳐 있다. 세로선이면 position 은 x, range 는 y 다.
    public struct Segment: Equatable {
        public let position: CGFloat
        public let range: ClosedRange<CGFloat>
    }

    public let vertical: [Segment]
    public let horizontal: [Segment]

    /// 경계로 볼 색 차이. 흰 배경 위의 아주 연한 카드(약 8)도 잡는다.
    static let difference = 4
    /// 너무 많으면 사진 같은 곳이라 스냅이 의미가 없으므로 이만큼만 둔다.
    static let limit = 4000

    /// `area` 는 비트맵이 놓인 이미지 좌표. 경계는 픽셀 사이에 놓이므로 position 은 정수다.
    static func detect(_ bitmap: Bitmap, area: CGRect, scale: CGFloat) -> ContentEdges {
        let minimum = max(Int((24 * scale).rounded()), 8)
        func segments(count: Int, length: Int, _ pixel: (Int, Int) -> Bitmap.Pixel, offset: CGFloat, along: CGFloat) -> [Segment] {
            var result: [Segment] = []
            for i in 1..<max(count, 1) {
                var start = -1
                var before = Bitmap.Pixel(r: 0, g: 0, b: 0, a: 0), after = before
                for t in 0...length {
                    var differs = t < length && !pixel(i - 1, t).isSimilar(to: pixel(i, t), tolerance: difference)
                    // 진짜 경계는 적어도 한쪽 면이 같은 색으로 이어진다. 사진의 잡음은 양쪽 다 바뀐다.
                    if differs, start >= 0,
                       !pixel(i - 1, t).isSimilar(to: before, tolerance: difference), !pixel(i, t).isSimilar(to: after, tolerance: difference) {
                        differs = false
                    }
                    if differs, start < 0 {
                        start = t
                        before = pixel(i - 1, t)
                        after = pixel(i, t)
                    }
                    if !differs, start >= 0 {
                        if t - start >= minimum {
                            result.append(Segment(position: offset + CGFloat(i), range: along + CGFloat(start)...along + CGFloat(t)))
                        }
                        start = -1
                    }
                }
                if result.count > limit { return [] }
            }
            return result
        }
        let vertical = segments(count: bitmap.width, length: bitmap.height, { bitmap[$0, $1] }, offset: area.minX, along: area.minY)
        let horizontal = segments(count: bitmap.height, length: bitmap.width, { bitmap[$1, $0] }, offset: area.minY, along: area.minX)
        return ContentEdges(vertical: vertical, horizontal: horizontal)
    }
}
