import InkoverCore
import SwiftUI

@MainActor
final class EditorModel: ObservableObject {
    let renderer: Renderer
    var scale: CGFloat { renderer.scale }

    @Published private(set) var state = EditState()
    @Published var tool: Tool = .draw(.arrow) {
        didSet { region = nil }
    }
    /// 새로 그릴 주석의 모양
    @Published private(set) var style = Style()
    // 영역과 주석은 동시에 선택되지 않는다.
    @Published var selection: Set<Annotation.ID> = [] {
        didSet { if !selection.isEmpty, region != nil { region = nil } }
    }
    /// 자르기·가리기·맞춤이 함께 쓰는 선택 영역
    @Published var region: CGRect? {
        didSet { if region != nil, !selection.isEmpty { selection = [] } }
    }

    private var undoStack: [EditState] = []
    private var redoStack: [EditState] = []
    private var exported = EditState()

    init(image: LoadedImage) {
        renderer = Renderer(base: image.image, scale: image.scale)
    }

    /// 주석이 넘친 만큼 넓어진 작업 영역
    var visibleRect: CGRect { renderer.canvasRect(for: state) }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    /// 복사하거나 저장하지 않은 편집이 있는지
    var hasUnexportedEdits: Bool { state != exported }

    var selectedAll: [Annotation] { state.annotations.filter { selection.contains($0.id) } }

    /// 하나만 선택했을 때의 그 주석
    var selected: Annotation? { selection.count == 1 ? selectedAll.first : nil }

    // MARK: 편집

    /// 실행 취소 기록 없이 바꾼다. 드래그 중에 쓰고, 끝나면 `record(since:)` 를 부른다.
    func updateLive(_ change: (inout EditState) -> Void) { change(&state) }

    func record(since old: EditState) {
        guard old != state else { return }
        undoStack.append(old)
        redoStack.removeAll()
    }

    func edit(_ change: (inout EditState) -> Void) {
        let old = state
        change(&state)
        record(since: old)
    }

    func update(_ id: Annotation.ID, _ change: (inout Annotation) -> Void) {
        updateLive { state in
            guard let i = state.annotations.firstIndex(where: { $0.id == id }) else { return }
            change(&state.annotations[i])
        }
    }

    func updateSelected(_ change: (inout Annotation) -> Void) {
        updateLive { state in
            for i in state.annotations.indices where selection.contains(state.annotations[i].id) {
                change(&state.annotations[i])
            }
        }
    }

    func undo() {
        guard let old = undoStack.popLast() else { return }
        redoStack.append(state)
        restore(old)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(state)
        restore(next)
    }

    private func restore(_ new: EditState) {
        state = new
        region = nil
        selection = Set(selectedAll.map(\.id))
    }

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        edit { $0.annotations.removeAll { selection.contains($0.id) } }
        selection = []
    }

    func setColor(_ new: InkColor) {
        style.color = new
        changeSelected { $0.style.color = new }
    }

    func setSize(_ new: CGFloat) {
        style.size = min(max(new, Style.sizes.lowerBound), Style.sizes.upperBound)
        changeSelected {
            $0.style.size = self.style.size
            $0.isClipped = false
        }
    }

    func moveSelection(dx: CGFloat, dy: CGFloat) {
        changeSelected { $0.translate(dx: dx, dy: dy) }
    }

    private func changeSelected(_ change: (inout Annotation) -> Void) {
        let old = state
        updateSelected(change)
        record(since: old)
    }

    func select(_ a: Annotation?) {
        selection = a.map { [$0.id] } ?? []
        if let a { style = a.style }
    }

    /// 선택 상자에 닿은 주석. 잘려서 안 보이는 것은 뺀다.
    func touching(_ box: CGRect) -> Set<Annotation.ID> {
        let visible = box.intersection(visibleRect)
        guard !visible.isNull else { return [] }
        return Set(state.annotations.filter { $0.touches(visible, scale: scale) }.map(\.id))
    }

    func selectAll() {
        tool = .select
        selection = Set(state.annotations.filter { $0.paintBounds(scale: scale).intersects(visibleRect) }.map(\.id))
    }

    func hit(_ p: CGPoint) -> Annotation? {
        // 화면에서 위에 보이는 것부터 찾는다. 픽셀화·블러는 항상 아래에 그려진다.
        let ordered = state.annotations.filter(\.kind.isPixelEffect) + state.annotations.filter { !$0.kind.isPixelEffect }
        guard !ordered.isEmpty else { return nil }
        let visible = visibleRect
        // 잘려서 안 보이는 주석은 잡히지 않게 한다.
        return ordered.last { $0.hitTest(p, scale: scale) && $0.paintBounds(scale: scale).intersects(visible) }
    }

    var nextNumber: Int {
        (state.annotations.compactMap(\.number).max() ?? 0) + 1
    }

    // MARK: 영역 명령

    func cropToRegion() {
        guard let rect = region else { return }
        edit { state in
            state.crop = rect
            for i in state.annotations.indices {
                state.annotations[i].isClipped = !rect.contains(state.annotations[i].paintBounds(scale: scale))
            }
        }
        tool = .select
    }

    /// 블러·픽셀화·단색으로 영역을 덮는다.
    func cover(with kind: Annotation.Kind) {
        guard let rect = region else { return }
        let a = Annotation(kind, Span(rect), style: style)
        edit { $0.annotations.append(a) }
        tool = .select
        selection = [a.id]
    }

    func resetCrop() {
        edit { state in
            state.crop = nil
            for i in state.annotations.indices { state.annotations[i].isClipped = false }
        }
    }

    // MARK: 내용에 맞춤

    /// 선택 영역이나 하나만 선택한 사각형 계열 주석을 맞출 수 있다.
    var canFit: Bool {
        if region != nil { return true }
        switch selected?.kind {
        case .rectangle, .highlight, .pixelate, .blur, .redact: return true
        default: return false
        }
    }

    /// 맞출 내용을 찾지 못하면 false
    func fitToContent() -> Bool {
        guard canFit else { return false }
        if let region {
            guard let r = renderer.fit(region, state: state, composite: true, padding: 8 * scale) else { return false }
            self.region = r.integral.intersection(visibleRect)
            return true
        }
        guard let a = selected, let span = a.span else { return false }
        // 테두리는 내용에 닿지 않게, 가리기는 글자 가장자리까지 덮이게 여유를 둔다.
        let stroke = a.kind == .rectangle ? a.style.lineWidth(scale: scale) : 0
        let padding = stroke > 0 ? stroke + 4 * scale : 2 * scale
        guard let r = renderer.fit(span.rect, state: state, composite: false, padding: padding, minimum: stroke)
        else { return false }
        let box = r.insetBy(dx: stroke / 2, dy: stroke / 2)
        changeSelected {
            $0.span = Span(box)
            $0.isClipped = false
        }
        return true
    }

    // MARK: 내보내기

    func exportImage() -> LoadedImage? {
        renderer.export(state).map { LoadedImage(image: $0, scale: scale) }
    }

    func markExported() { exported = state }
}
