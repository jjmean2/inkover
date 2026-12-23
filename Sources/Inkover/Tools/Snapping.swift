import CoreGraphics
import Foundation
import InkoverCore

/// 끄는 동안 붙은 정렬선. 가로선이면 `y`, 세로선이면 `x` 에 놓인다.
struct SnapGuide: Equatable {
    var vertical: Bool
    var position: CGFloat
    /// 가운데 선에 붙었는지. 테두리와 색을 달리한다.
    var isCenter = false
}

/// 옮기거나, 크기를 바꾸거나, 그릴 때 다른 주석과 이미지의 테두리·가운데에 붙인다.
/// 화살표와 선은 양 끝이 상자의 모서리이므로 시작과 끝 위치도 테두리로 다룬다.
struct Snapper {
    static let enabledKey = "snapsToObjects"

    private struct Line {
        var position: CGFloat
        var isCenter: Bool
    }
    private let xs: [Line], ys: [Line]
    private let threshold: CGFloat

    /// `excluding` 은 끄는 주석이라 대상에서 뺀다. 끄면 아무 데도 붙지 않는다.
    @MainActor
    init(_ model: EditorModel, excluding: Set<Annotation.ID>, threshold: CGFloat) {
        self.threshold = threshold
        guard UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true else {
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
        xs = boxes.flatMap { [Line(position: $0.minX, isCenter: false), Line(position: $0.midX, isCenter: true), Line(position: $0.maxX, isCenter: false)] }
        ys = boxes.flatMap { [Line(position: $0.minY, isCenter: false), Line(position: $0.midY, isCenter: true), Line(position: $0.maxY, isCenter: false)] }
    }

    /// `edges` 중 대상에 가장 가까운 것이 붙도록 옮길 거리와 그 정렬선
    private func nearest(_ edges: [CGFloat], _ targets: [Line], vertical: Bool) -> (shift: CGFloat, guide: SnapGuide?) {
        var best: (shift: CGFloat, guide: SnapGuide?) = (0, nil)
        var distance = threshold
        for e in edges {
            for t in targets where abs(t.position - e) < distance {
                distance = abs(t.position - e)
                best = (t.position - e, SnapGuide(vertical: vertical, position: t.position, isCenter: t.isCenter))
            }
        }
        return best
    }

    /// 상자를 통째로 옮길 때. `enabled` 가 false 면(⌃ 를 누르고 있으면) 붙이지 않는다.
    func snap(moving box: CGRect, enabled: Bool = true) -> (offset: CGPoint, guides: [SnapGuide]) {
        guard enabled else { return (.zero, []) }
        let x = nearest([box.minX, box.midX, box.maxX], xs, vertical: true)
        let y = nearest([box.minY, box.midY, box.maxY], ys, vertical: false)
        return (CGPoint(x: x.shift, y: y.shift), [x.guide, y.guide].compactMap { $0 })
    }

    /// 한 점(변, 모서리, 선의 끝)을 끌 때. `x`, `y` 가 false 면 그 방향으로는 붙이지 않는다.
    func snap(point p: CGPoint, x: Bool = true, y: Bool = true, enabled: Bool = true) -> (point: CGPoint, guides: [SnapGuide]) {
        guard enabled else { return (p, []) }
        let none: (shift: CGFloat, guide: SnapGuide?) = (0, nil)
        let sx = x ? nearest([p.x], xs, vertical: true) : none
        let sy = y ? nearest([p.y], ys, vertical: false) : none
        return (CGPoint(x: p.x + sx.shift, y: p.y + sy.shift), [sx.guide, sy.guide].compactMap { $0 })
    }
}
