import Foundation
import InkoverCore

/// 주석을 누르면 고르거나 옮기고, 빈 곳을 끌면 영역을, ⇧ 와 함께 끌면 여러 주석을 고른다. ⌥ 와 함께 주석을 끌면 복제한다.
@MainActor
func startSelecting(_ p: Pointer, in host: GestureHost) -> Gesture? {
    let model = host.model
    model.region = nil
    guard let a = model.hit(p.point) else {
        if p.shift { return MarqueeGesture(model, from: p.point) }
        model.selection = []
        return RegionGesture(model, from: p.point)
    }
    if p.option {
        if !model.selection.contains(a.id) { model.select(a) }
        return MoveGesture(model, from: p.point, duplicating: true)
    }
    if p.shift {
        model.selection.formSymmetricDifference([a.id])
        return model.selection.contains(a.id) ? MoveGesture(model, from: p.point) : nil
    }
    if model.selection.contains(a.id), p.clicks < 2 || a.kind != .text {
        // 여러 개 중 하나를 눌렀다가 안 움직이고 떼면 그것만 남긴다.
        return MoveGesture(model, from: p.point, selectingIfStill: a)
    }
    model.select(a)
    if a.kind == .text, p.clicks == 2 {
        host.beginText(a, undoingTo: model.state)
        return nil
    }
    return MoveGesture(model, from: p.point)
}

/// 선택한 주석 옮기기
final class MoveGesture: Gesture {
    private let model: EditorModel
    private let old: EditState
    private var last: CGPoint
    private var selectingIfStill: Annotation?
    /// 움직이기 시작할 때 사본을 만들어 그것을 옮긴다.
    private var duplicating: Bool

    /// `old` 는 실행 취소로 돌아갈 상태. 방금 놓은 주석을 이어서 옮길 때는 놓기 전 상태를 준다.
    init(_ model: EditorModel, from p: CGPoint, undoingTo old: EditState? = nil, selectingIfStill a: Annotation? = nil,
         duplicating: Bool = false) {
        self.model = model
        self.old = old ?? model.state
        last = p
        selectingIfStill = a
        self.duplicating = duplicating
    }

    func drag(to p: Pointer) {
        guard p.point != last else { return }
        if duplicating {
            model.duplicateSelection()
            duplicating = false
        }
        model.updateSelected { $0.translate(dx: p.point.x - last.x, dy: p.point.y - last.y) }
        last = p.point
        selectingIfStill = nil
    }

    func end() {
        if let a = selectingIfStill { model.select(a) }
        model.record(since: old)
    }
}

/// 손잡이로 크기나 방향 바꾸기
final class HandleGesture: Gesture {
    private let model: EditorModel
    private let old: EditState
    private let id: Annotation.ID
    private let handle: Annotation.Handle

    init(_ model: EditorModel, _ a: Annotation, _ handle: Annotation.Handle) {
        self.model = model
        old = model.state
        id = a.id
        self.handle = handle
    }

    func drag(to p: Pointer) {
        model.update(id) { a in
            var q = p.point
            if p.shift, let anchor = handle.anchor { q = constrain(q, from: anchor, kind: a.kind) }
            a.moveHandle(handle.role, to: q)
        }
    }

    func end() { model.record(since: old) }
}

/// 상자에 닿는 주석을 더 고르기
final class MarqueeGesture: Gesture {
    private let model: EditorModel
    private let from: CGPoint
    private let keeping: Set<Annotation.ID>
    private(set) var marquee: CGRect?

    init(_ model: EditorModel, from p: CGPoint) {
        self.model = model
        from = p
        keeping = model.selection
    }

    func drag(to p: Pointer) {
        let box = Span(from, p.point).rect
        marquee = box
        model.selection = keeping.union(model.touching(box))
    }
}

/// 자르기·가리기에 쓸 영역 고르기. 작업 영역 안의 정수 픽셀로 맞춘다.
final class RegionGesture: Gesture {
    private let model: EditorModel
    private let from: CGPoint

    init(_ model: EditorModel, from p: CGPoint) {
        self.model = model
        from = Self.clamp(p, to: model.visibleRect)
    }

    func drag(to p: Pointer) {
        let to = Self.clamp(p.shift ? constrain(p.point, from: from, kind: .rectangle) : p.point, to: model.visibleRect)
        let r = Span(from, to).rect.integral.intersection(model.visibleRect)
        model.region = min(r.width, r.height) >= 4 ? r : nil
    }

    private static func clamp(_ p: CGPoint, to r: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
    }
}

/// ⇧: 선은 45° 단위, 도형은 정사각형으로 맞춘다.
func constrain(_ p: CGPoint, from o: CGPoint, kind: Annotation.Kind) -> CGPoint {
    let dx = p.x - o.x, dy = p.y - o.y
    if kind.isLine {
        let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        let length = hypot(dx, dy)
        return CGPoint(x: o.x + cos(angle) * length, y: o.y + sin(angle) * length)
    }
    let side = max(abs(dx), abs(dy))
    return CGPoint(x: o.x + (dx < 0 ? -side : side), y: o.y + (dy < 0 ? -side : side))
}
