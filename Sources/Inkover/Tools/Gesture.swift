import Foundation
import InkoverCore

/// 이미지 좌표로 바꾼 마우스 입력
struct Pointer {
    var point: CGPoint
    var shift = false
    var command = false
    var option = false
    /// ⌃: 끄는 동안 잠깐 스냅을 끈다.
    var control = false
    var clicks = 1
}

/// 마우스를 눌러서 뗄 때까지의 동작 하나.
/// 드래그하는 동안은 상태만 바꾸고, 끝날 때 실행 취소에 한 번 기록한다.
@MainActor
protocol Gesture: AnyObject {
    /// 화면에 보여 줄 주석 선택 상자
    var marquee: CGRect? { get }
    func drag(to p: Pointer)
    func end()
    /// 끄는 동안의 마우스 모양. nil 이면 누르기 전 모양을 그대로 둔다.
    var cursor: CursorShape? { get }
    /// 붙은 정렬선
    var guides: [SnapGuide] { get }
}

extension Gesture {
    var marquee: CGRect? { nil }
    var cursor: CursorShape? { nil }
    var guides: [SnapGuide] { [] }
    func end() {}
}

/// 동작이 캔버스에 부탁하는 일
@MainActor
protocol GestureHost: AnyObject {
    var model: EditorModel { get }
    /// 확대 배율과 관계없이 화면에서 같은 크기로 보이는 길이(이미지 좌표)
    func screenLength(_ points: CGFloat) -> CGFloat
    func beginText(_ a: Annotation, undoingTo old: EditState)
}

/// 작은 주석에서는 변 가운데 손잡이가 모서리 손잡이나 이동을 가로막지 않게 뺀다.
@MainActor
func visibleHandles(of a: Annotation, in host: GestureHost) -> [Annotation.Handle] {
    let handles = a.handles(scale: host.model.scale).filter { ($0.sideLength ?? .infinity) >= host.screenLength(40) }
    guard a.kind == .text || a.kind == .freehand else { return handles }
    // 몸통을 잡아 옮길 자리가 남게 조금 바깥에 둔다.
    let out = host.screenLength(6) + (a.kind == .freehand ? a.style.lineWidth(scale: host.model.scale) / 2 : 0)
    return handles.map { handle in
        guard case .box(let x, let y) = handle.role else { return handle }
        func shift(_ e: Annotation.Handle.Edge?) -> CGFloat { e == nil ? 0 : e == .start ? -out : out }
        return handle.moved(to: CGPoint(x: handle.position.x + shift(x), y: handle.position.y + shift(y)))
    }
}
