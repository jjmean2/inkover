import AppKit
import Combine
import InkoverCore

/// 이미지와 주석을 보여 주고 마우스·키보드 편집을 처리한다. 뷰 좌표 1 은 이미지의 1 포인트다.
final class CanvasView: NSView, NSTextViewDelegate, GestureHost {
    let model: EditorModel
    var pasteboard = NSPasteboard.general
    var onCopy: (() -> Void)?
    var onOpenPasteboard: ((NSPasteboard) -> Void)?

    private var gesture: Gesture?
    /// 뷰 좌표를 정할 때 쓰는 작업 영역. 드래그 중에 영역이 넓어져도 좌표가 흔들리지 않게 고정해 둔다.
    private var layoutRect = CGRect.zero
    /// 작업 영역의 왼쪽 위가 놓인 뷰 좌표
    private(set) var contentOrigin = CGPoint.zero
    /// 처음 열 때 이미지 둘레에 보이는 여백
    static let gutter: CGFloat = 32
    /// 선택한 주석에 손잡이와 함께 상자도 그리는 설정
    static let selectionBoxKey = "showsSelectionBox"
    private var textEditor: InlineTextView?
    private var editingID: Annotation.ID?
    private var textEditOld = EditState()
    private var subscription: AnyCancellable?

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL, .png, .tiff])
        layoutCanvas()
        subscription = model.objectWillChange.sink { [weak self] in
            // objectWillChange 는 값이 바뀌기 전에 오므로 다음 차례에 반영한다.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.modelChanged() } }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func modelChanged() {
        layoutCanvas()
        styleTextEditor()
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    /// 이미지가 창보다 작아도 옮길 수 있도록, 끝까지 밀었을 때 이미지가 조금 남을 만큼 둘레에 여백을 둔다.
    @objc func layoutCanvas() {
        guard gesture == nil, editingID == nil else { return }
        let r = model.visibleRect
        let size = CGSize(width: r.width / model.scale, height: r.height / model.scale)
        let clip = superview as? NSClipView
        let viewport = clip?.bounds.size ?? .zero
        let kept = 48 / (enclosingScrollView?.magnification ?? 1)
        let origin = CGPoint(x: max(Self.gutter, viewport.width - kept).rounded(.down),
                             y: max(Self.gutter, viewport.height - kept).rounded(.down))
        let newSize = NSSize(width: size.width + origin.x * 2, height: size.height + origin.y * 2)
        guard newSize != frame.size || origin != contentOrigin || r != layoutRect else { return }

        // 화면 가운데에 보이던 곳이 그대로 가운데에 남게 한다.
        let middle = clip.map { CGPoint(x: $0.bounds.midX, y: $0.bounds.midY) } ?? .zero
        let anchor = imagePoint(inView: middle)
        setFrameSize(newSize)
        contentOrigin = origin
        layoutRect = r
        center(on: anchor)
        needsDisplay = true
    }

    /// 이미지의 `p` 가 화면 가운데에 오게 스크롤한다.
    private func center(on p: CGPoint) {
        guard let clip = superview as? NSClipView else { return }
        let middle = viewPoint(p), viewport = clip.bounds.size
        let target = NSRect(x: middle.x - viewport.width / 2, y: middle.y - viewport.height / 2,
                            width: viewport.width, height: viewport.height)
        // 화면 픽셀에 맞추지 않으면 AppKit 이 나중에 맞추면서 마우스 위치와 그림이 어긋난다.
        let aligned = clip.backingAlignedRect(clip.constrainBoundsRect(target), options: .alignAllEdgesNearest)
        clip.scroll(to: aligned.origin)
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    /// 이미지 전체가 보이게 하고 가운데에 둔다. 작은 이미지는 키우지 않는다.
    @objc func fitToWindow(_ sender: Any?) {
        guard let scroll = enclosingScrollView else { return }
        let r = model.visibleRect, margin = Self.gutter * 2
        scroll.magnification = min(scroll.frame.width / (r.width / model.scale + margin),
                                   scroll.frame.height / (r.height / model.scale + margin), 1)
        layoutCanvas()
        center(on: CGPoint(x: r.midX, y: r.midY))
        needsDisplay = true
    }

    /// 창 크기나 배율이 바뀔 때도 다시 배치한다.
    func observe(_ scroll: NSScrollView) {
        scroll.contentView.postsFrameChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(layoutCanvas), name: NSView.frameDidChangeNotification, object: scroll.contentView)
        center.addObserver(self, selector: #selector(layoutCanvas), name: NSScrollView.didEndLiveMagnifyNotification, object: scroll)
    }

    // MARK: 좌표

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        imagePoint(inView: convert(event.locationInWindow, from: nil))
    }

    private func imagePoint(inView p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - contentOrigin.x) * model.scale + layoutRect.minX,
                y: (p.y - contentOrigin.y) * model.scale + layoutRect.minY)
    }

    private func viewPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - layoutRect.minX) / model.scale + contentOrigin.x,
                y: (p.y - layoutRect.minY) / model.scale + contentOrigin.y)
    }

    /// 확대 배율과 관계없이 화면에서 같은 크기로 보이는 길이(픽셀 좌표)
    func screenLength(_ points: CGFloat) -> CGFloat {
        points * model.scale / (enclosingScrollView?.magnification ?? 1)
    }

    // MARK: 그리기

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.clip(to: bounds)
        ctx.translateBy(x: contentOrigin.x, y: contentOrigin.y)
        ctx.scaleBy(x: 1 / model.scale, y: 1 / model.scale)
        ctx.translateBy(x: -layoutRect.minX, y: -layoutRect.minY)
        model.renderer.draw(model.state, in: ctx, hiding: editingID)
        if editingID == nil { drawSelection(ctx) }
        drawRegion(ctx, model.visibleRect)
        if let marquee = gesture?.marquee {
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor)
            ctx.fill(marquee)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(screenLength(1))
            ctx.stroke(marquee)
        }
        ctx.restoreGState()
    }

    private func drawSelection(_ ctx: CGContext) {
        ctx.setLineWidth(screenLength(1.5))
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        let r = screenLength(4.5), showsBox = UserDefaults.standard.bool(forKey: Self.selectionBoxKey)
        for a in model.selectedAll {
            let handles = visibleHandles(of: a, in: self)
            // 손잡이가 없으면 무엇이 선택되었는지 알 수 없으므로 상자를 그린다.
            if showsBox || handles.isEmpty {
                let pad = screenLength(3)
                ctx.stroke(a.paintBounds(scale: model.scale).insetBy(dx: -pad, dy: -pad))
            }
            for h in handles {
                let box = CGRect(x: h.position.x - r, y: h.position.y - r, width: r * 2, height: r * 2)
                ctx.setFillColor(.white)
                ctx.fillEllipse(in: box)
                ctx.strokeEllipse(in: box)
            }
        }
    }

    private func drawRegion(_ ctx: CGContext, _ area: CGRect) {
        guard let region = model.region else { return }
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.addRect(area)
        ctx.addRect(region)
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(.white)
        ctx.setLineWidth(screenLength(1))
        ctx.stroke(region)
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: model.tool == .select ? .arrow : model.tool == .draw(.text) ? .iBeam : .crosshair)
    }

    // MARK: 마우스

    override func mouseDown(with event: NSEvent) {
        if editingID != nil {
            // 편집 중 바깥을 누르면 입력만 끝낸다.
            commitText()
            return
        }
        window?.makeFirstResponder(self)
        gesture = startGesture(pointer(event), in: self)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        gesture?.drag(to: pointer(event))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        gesture?.end()
        gesture = nil
        needsDisplay = true
        // 드래그 동안 미뤄 둔 영역 변경을 반영한다.
        DispatchQueue.main.async { MainActor.assumeIsolated { self.modelChanged() } }
    }

    private func pointer(_ event: NSEvent) -> Pointer {
        Pointer(point: imagePoint(event), shift: event.modifierFlags.contains(.shift),
                command: event.modifierFlags.contains(.command),
                option: event.modifierFlags.contains(.option), clicks: event.clickCount)
    }

    // MARK: 키보드

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        guard flags.isEmpty, gesture == nil,
              let command = KeyMap.command(for: event.keyCode, shift: event.modifierFlags.contains(.shift),
                                           hasRegion: model.region != nil, selected: model.selected?.kind)
        else { return super.keyDown(with: event) }
        perform(command)
    }

    private func perform(_ command: KeyCommand) {
        switch command {
        case .cancel:
            if model.region != nil { model.region = nil }
            else if !model.selection.isEmpty { model.selection = [] }
            else { model.tool = .select }
        case .crop: cropToRegion()
        case .fit: fitToContent()
        case .delete: model.deleteSelection()
        case .move(let dx, let dy): model.moveSelection(dx: dx * model.scale, dy: dy * model.scale)
        case .resize(let step): model.setSize(model.style.size + step)
        case .color(let color): model.setColor(color)
        case .number(let digit): model.typeNumber(digit)
        case .dim(let dim): model.setSpotlightDim(dim)
        case .choose(.draw(let kind)) where kind.isCover && canConvert: model.convertSelection(toCover: kind)
        case .choose(let tool): choose(tool)
        }
    }

    /// 선택 도구에서 가리기를 골라 둔 상태면 가리기 키는 도구가 아니라 종류를 바꾼다.
    /// 그리기 도구를 쓰는 중에는 방금 그린 것이 선택되어 있어도 다음에 그릴 도구를 고르려는 것으로 본다.
    private var canConvert: Bool {
        model.tool == .select && !model.selection.isEmpty && model.selectedAll.allSatisfy(\.kind.isCover)
    }

    /// 속성 막대에서 가리기 종류를 바꾼다. 다음에 그릴 종류도 함께 바뀐다.
    func chooseCover(_ kind: Annotation.Kind) {
        commitText()
        model.convertSelection(toCover: kind)
        if case .draw(let current) = model.tool, current.isCover { model.tool = .draw(kind) }
        window?.makeFirstResponder(self)
    }

    /// 영역이 있으면 가리는 도구는 바꾸는 대신 영역에 바로 적용한다.
    func choose(_ tool: Tool) {
        commitText()
        if model.region != nil, case .draw(let kind) = tool, kind.isCover {
            model.cover(with: kind)
        } else {
            model.selection = []
            model.tool = tool
        }
        window?.makeFirstResponder(self)
    }

    func cropToRegion() {
        model.cropToRegion()
        window?.makeFirstResponder(self)
    }

    func fitToContent() {
        if !model.fitToContent() { NSSound.beep() }
        window?.makeFirstResponder(self)
    }

    override func selectAll(_ sender: Any?) { model.selectAll() }

    @objc func duplicate(_ sender: Any?) {
        commitText()
        guard !model.selection.isEmpty else { return NSSound.beep() }
        let old = model.state
        model.duplicateSelection(dx: 10 * model.scale, dy: 10 * model.scale)
        model.record(since: old)
    }

    // MARK: 텍스트 입력

    func beginText(_ a: Annotation, undoingTo old: EditState) {
        textEditOld = old
        editingID = a.id
        let tv = InlineTextView(frame: .zero)
        tv.delegate = self
        let text = a.text ?? ""
        tv.string = text
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        tv.isHorizontallyResizable = true
        tv.onCopyAll = { [weak self] in self?.copy(nil) }
        textEditor = tv
        addSubview(tv)
        styleTextEditor()
        window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        needsDisplay = true
    }

    /// 편집 중에 색이나 크기를 바꾸면 바로 반영한다.
    private func styleTextEditor() {
        guard let tv = textEditor, let editingID, let a = model.state[editingID] else { return }
        let font = a.style.font(scale: 1)
        if tv.font != font { tv.font = font }
        if tv.textColor != a.style.color.nsColor { tv.textColor = a.style.color.nsColor }
        tv.insertionPointColor = a.style.color.nsColor
        layoutTextEditor()
    }

    private func layoutTextEditor() {
        guard let tv = textEditor, let editingID, let a = model.state[editingID],
              let manager = tv.layoutManager, let container = tv.textContainer else { return }
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container).size
        let origin = viewPoint(a.bounds(scale: model.scale).origin)
        tv.frame = NSRect(x: origin.x, y: origin.y,
                          width: used.width + 4, height: max(used.height, a.style.fontSize(scale: 1) * 1.2))
    }

    func textDidChange(_ notification: Notification) { layoutTextEditor() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)) else { return false }
        commitText()
        return true
    }

    func commitText() {
        guard let tv = textEditor, let id = editingID else { return }
        let text = tv.string
        // 먼저 비워야 뷰를 떼면서 다시 불려도 안전하다.
        textEditor = nil
        editingID = nil
        tv.removeFromSuperview()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.updateLive { $0.annotations.removeAll { $0.id == id } }
            model.selection = []
        } else {
            model.update(id) {
                if $0.text != text { $0.isClipped = false }
                $0.text = text
            }
        }
        model.record(since: textEditOld)
        window?.makeFirstResponder(self)
        needsDisplay = true
        DispatchQueue.main.async { MainActor.assumeIsolated { self.modelChanged() } }
    }

    // MARK: 메뉴 명령

    @objc func copy(_ sender: Any?) {
        commitText()
        guard let image = model.exportImage(), image.write(to: pasteboard) else { return NSSound.beep() }
        model.markExported()
        onCopy?()
    }

    @objc func paste(_ sender: Any?) { onOpenPasteboard?(pasteboard) }

    @objc func undo(_ sender: Any?) {
        if let tv = textEditor { tv.undoManager?.undo() } else if gesture == nil { model.undo() }
    }

    @objc func redo(_ sender: Any?) {
        if let tv = textEditor { tv.undoManager?.redo() } else if gesture == nil { model.redo() }
    }

    @objc func resetCrop(_ sender: Any?) {
        commitText()
        model.resetCrop()
    }

    @objc func zoomIn(_ sender: Any?) { zoom(by: 1.25) }
    @objc func zoomOut(_ sender: Any?) { zoom(by: 0.8) }
    @objc func actualSize(_ sender: Any?) { enclosingScrollView?.magnification = 1; layoutCanvas(); needsDisplay = true }

    private func zoom(by factor: CGFloat) {
        guard let scroll = enclosingScrollView else { return }
        scroll.magnification *= factor
        layoutCanvas()
        needsDisplay = true
    }

    // MARK: 파일 끌어 놓기

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let onOpenPasteboard else { return false }
        onOpenPasteboard(sender.draggingPasteboard)
        return true
    }
}

/// 선택한 글자가 없을 때 ⌘C 를 누르면 글자 대신 이미지 전체를 복사한다.
final class InlineTextView: NSTextView {
    var onCopyAll: (() -> Void)?

    override func copy(_ sender: Any?) {
        if selectedRange().length == 0 { onCopyAll?() } else { super.copy(sender) }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(copy(_:)) || super.validateUserInterfaceItem(item)
    }
}
