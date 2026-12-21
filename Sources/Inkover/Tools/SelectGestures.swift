import Foundation
import InkoverCore

/// 선택한 주석 옮기기
final class MoveGesture: Gesture {
    let cursor: CursorShape? = .grabbing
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
    private let original: Annotation
    private let handle: Annotation.Handle
    /// 누른 곳과 실제로 움직일 점의 차이. 손잡이를 조금 빗나가 잡아도 튀지 않게 한다.
    private let offset: CGPoint
    private let ratio: CGFloat

    init(_ model: EditorModel, _ a: Annotation, _ visible: Annotation.Handle, from p: CGPoint) {
        self.model = model
        old = model.state
        original = a
        handle = a.handles(scale: model.scale).first { $0.role == visible.role } ?? visible
        offset = CGPoint(x: handle.position.x - p.x, y: handle.position.y - p.y)
        let r = a.bounds(scale: model.scale)
        ratio = (a.kind == .freehand || a.kind == .image) && r.height > 0 ? r.width / r.height : 1
    }

    func drag(to p: Pointer) {
        var q = CGPoint(x: p.point.x + offset.x, y: p.point.y + offset.y)
        // 번호의 삐침은 중심에서 45° 단위로, 나머지는 맞은편을 기준으로 맞춘다.
        // 이미지는 모서리를 끌면 비율을 지키고, ⇧ 를 누르면 자유롭게 늘인다.
        let keepsRatio = original.kind == .image ? !p.shift : p.shift
        if keepsRatio, let anchor = handle.anchor {
            q = constrain(q, from: anchor, kind: handle.role == .tail ? .line : original.kind, ratio: ratio)
        }
        var a = original
        a.moveHandle(handle.role, to: q, scale: model.scale, free: p.option)
        model.update(original.id) { $0 = a }
    }

    func end() {
        // 글자 크기를 바꿨으면 다음에 쓸 글자도 그 크기로 시작한다.
        if let a = model.selected { model.select(a) }
        model.record(since: old)
    }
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

/// ⇧: 선은 45° 단위, 도형은 `ratio`(가로/세로) 비율로 맞춘다. 기본은 정사각형이다.
func constrain(_ p: CGPoint, from o: CGPoint, kind: Annotation.Kind, ratio: CGFloat = 1) -> CGPoint {
    let dx = p.x - o.x, dy = p.y - o.y
    if kind.isLine {
        let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        let length = hypot(dx, dy)
        return CGPoint(x: o.x + cos(angle) * length, y: o.y + sin(angle) * length)
    }
    let height = max(abs(dx) / ratio, abs(dy)), width = height * ratio
    return CGPoint(x: o.x + (dx < 0 ? -width : width), y: o.y + (dy < 0 ? -height : height))
}
