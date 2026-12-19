import Foundation
import InkoverCore

/// 이미지 좌표로 바꾼 마우스 입력
struct Pointer {
    var point: CGPoint
    var shift = false
    var command = false
    var option = false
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
}

extension Gesture {
    var marquee: CGRect? { nil }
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
    a.handles.filter { ($0.sideLength ?? .infinity) >= host.screenLength(40) }
}

/// 누른 곳과 지금 도구에 맞는 동작을 시작한다.
@MainActor
func startGesture(_ p: Pointer, in host: GestureHost) -> Gesture? {
    let model = host.model
    if let a = model.selected,
       let handle = visibleHandles(of: a, in: host).first(where: { $0.position.distance(to: p.point) <= host.screenLength(8) }) {
        return HandleGesture(model, a, handle)
    }
    // 다른 도구를 쓰는 중에도 ⌘ 를 누르면 선택 도구처럼 동작한다.
    guard !p.command, case .draw(let kind) = model.tool else { return startSelecting(p, in: host) }
    return startDrawing(kind, p, in: host)
}
