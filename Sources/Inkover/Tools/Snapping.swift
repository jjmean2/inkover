import CoreGraphics
import Foundation
import InkoverCore

/// 끄는 동안 붙은 정렬선. 가로선이면 `y`, 세로선이면 `x` 에 놓인다.
struct SnapGuide: Equatable {
    var vertical: Bool
    var position: CGFloat
    /// 가운데 선에 붙었는지. 테두리와 색을 달리한다.
    var isCenter = false
    /// 스크린샷 속 내용물의 경계에 붙었는지. 점선으로 그린다.
    var isContent = false
}

/// 옮기거나, 크기를 바꾸거나, 그릴 때 다른 주석과 이미지의 테두리·가운데에 붙인다.
/// 화살표와 선은 양 끝이 상자의 모서리이므로 시작과 끝 위치도 테두리로 다룬다.
struct Snapper {
    static let enabledKey = "snapsToObjects"
    /// 스크린샷 속 창·카드·구분선 같은 길고 곧은 경계에도 붙일지. 위의 설정이 꺼지면 함께 꺼진다.
    static let contentKey = "snapsToContent"

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var snapsToContent: Bool { UserDefaults.standard.object(forKey: contentKey) as? Bool ?? true }

    private struct Line {
        var position: CGFloat
        var isCenter: Bool
        /// 내용물 경계는 걸쳐 있는 범위 근처에서만 붙는다.
        var range: ClosedRange<CGFloat>? = nil
    }
    private let xs: [Line], ys: [Line]
    private let threshold: CGFloat

    /// `excluding` 은 끄는 주석이라 대상에서 뺀다. 끄면 아무 데도 붙지 않는다.
    @MainActor
    init(_ model: EditorModel, excluding: Set<Annotation.ID>, threshold: CGFloat) {
        self.threshold = threshold
        guard Self.isEnabled else {
            xs = []
            ys = []
            return
        }
        var boxes = [model.renderer.sourceRect(for: model.state)]
        // 잘려서 안 보이는 주석에는 붙지 않는다.
        let visible = model.visibleRect
        for a in model.state.annotations where !excluding.contains(a.id) && a.paintBounds(scale: model.scale).intersects(visible) {
            boxes.append(a.bounds(scale: model.scale))
        }
        var xs = boxes.flatMap { [Line(position: $0.minX, isCenter: false), Line(position: $0.midX, isCenter: true), Line(position: $0.maxX, isCenter: false)] }
        var ys = boxes.flatMap { [Line(position: $0.minY, isCenter: false), Line(position: $0.midY, isCenter: true), Line(position: $0.maxY, isCenter: false)] }
        // 거리가 같으면 앞의 것이 이기므로 주석과 이미지의 선을 먼저 둔다.
        if Self.snapsToContent, let edges = model.renderer.contentEdges(for: model.state) {
            xs += edges.vertical.map { Line(position: $0.position, isCenter: false, range: $0.range) }
            ys += edges.horizontal.map { Line(position: $0.position, isCenter: false, range: $0.range) }
        }
        self.xs = xs
        self.ys = ys
    }

    /// `edges` 중 대상에 가장 가까운 것이 붙도록 옮길 거리와 그 정렬선. `across` 는 끄는 것이 다른 축으로 걸친 범위다.
    private func nearest(_ edges: [CGFloat], _ targets: [Line], vertical: Bool, across: ClosedRange<CGFloat>) -> (shift: CGFloat, guide: SnapGuide?) {
        var best: (shift: CGFloat, guide: SnapGuide?) = (0, nil)
        var distance = threshold
        let near = (across.lowerBound - threshold)...(across.upperBound + threshold)
        for e in edges {
            for t in targets where abs(t.position - e) < distance && (t.range?.overlaps(near) ?? true) {
                distance = abs(t.position - e)
                best = (t.position - e, SnapGuide(vertical: vertical, position: t.position, isCenter: t.isCenter, isContent: t.range != nil))
            }
        }
        return best
    }

    /// 상자를 통째로 옮길 때. `enabled` 가 false 면(⌃ 를 누르고 있으면) 붙이지 않는다.
    func snap(moving box: CGRect, enabled: Bool = true) -> (offset: CGPoint, guides: [SnapGuide]) {
        guard enabled else { return (.zero, []) }
        let x = nearest([box.minX, box.midX, box.maxX], xs, vertical: true, across: box.minY...box.maxY)
        let y = nearest([box.minY, box.midY, box.maxY], ys, vertical: false, across: box.minX...box.maxX)
        return (CGPoint(x: x.shift, y: y.shift), [x.guide, y.guide].compactMap { $0 })
    }

    /// 한 점(변, 모서리, 선의 끝)을 끌 때. `x`, `y` 가 false 면 그 방향으로는 붙이지 않는다.
    func snap(point p: CGPoint, x: Bool = true, y: Bool = true, enabled: Bool = true) -> (point: CGPoint, guides: [SnapGuide]) {
        guard enabled else { return (p, []) }
        let none: (shift: CGFloat, guide: SnapGuide?) = (0, nil)
        let sx = x ? nearest([p.x], xs, vertical: true, across: p.y...p.y) : none
        let sy = y ? nearest([p.y], ys, vertical: false, across: p.x...p.x) : none
        return (CGPoint(x: p.x + sx.shift, y: p.y + sy.shift), [sx.guide, sy.guide].compactMap { $0 })
    }
}
