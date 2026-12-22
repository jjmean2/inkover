import CoreGraphics
import Foundation
import InkoverCore

/// 끄는 동안 붙은 정렬선. 가로선이면 `y`, 세로선이면 `x` 에 놓인다.
struct SnapGuide: Equatable {
    var vertical: Bool
    var position: CGFloat
}

/// 옮기거나 크기를 바꿀 때 다른 주석과 이미지의 가장자리·가운데에 붙인다.
struct Snapper {
    static let enabledKey = "snapsToObjects"
    private let xs: [CGFloat], ys: [CGFloat]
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
        let image = model.renderer.sourceRect(for: model.state)
        var boxes = [image]
        // 잘려서 안 보이는 주석에는 붙지 않는다.
        let visible = model.visibleRect
        for a in model.state.annotations where !excluding.contains(a.id) && a.paintBounds(scale: model.scale).intersects(visible) {
            boxes.append(a.bounds(scale: model.scale))
        }
        xs = boxes.flatMap { [$0.minX, $0.midX, $0.maxX] }
        ys = boxes.flatMap { [$0.minY, $0.midY, $0.maxY] }
    }

    /// `edges` 중 대상에 가장 가까운 것이 붙도록 옮길 거리와 그 정렬선
    private func nearest(_ edges: [CGFloat], _ targets: [CGFloat], vertical: Bool) -> (shift: CGFloat, guide: SnapGuide?) {
        var best: (shift: CGFloat, guide: SnapGuide?) = (0, nil)
        var distance = threshold
        for e in edges {
            for t in targets where abs(t - e) < distance {
                distance = abs(t - e)
                best = (t - e, SnapGuide(vertical: vertical, position: t))
            }
        }
        return best
    }

    /// 상자를 통째로 옮길 때
    func snap(moving box: CGRect) -> (offset: CGPoint, guides: [SnapGuide]) {
        let x = nearest([box.minX, box.midX, box.maxX], xs, vertical: true)
        let y = nearest([box.minY, box.midY, box.maxY], ys, vertical: false)
        return (CGPoint(x: x.shift, y: y.shift), [x.guide, y.guide].compactMap { $0 })
    }

    /// 한 점(변이나 모서리)을 끌 때. `x`, `y` 가 nil 이면 그 방향으로는 붙이지 않는다.
    func snap(point p: CGPoint, x: Bool, y: Bool) -> (point: CGPoint, guides: [SnapGuide]) {
        let none: (shift: CGFloat, guide: SnapGuide?) = (0, nil)
        let sx = x ? nearest([p.x], xs, vertical: true) : none
        let sy = y ? nearest([p.y], ys, vertical: false) : none
        return (CGPoint(x: p.x + sx.shift, y: p.y + sy.shift), [sx.guide, sy.guide].compactMap { $0 })
    }
}
