import AppKit
import InkoverCore
import SwiftUI
import UniformTypeIdentifiers

/// ⌘ 와 함께 휠을 굴리면 마우스 위치를 중심으로 확대한다. 캔버스 밖에서도 받도록 스크롤 뷰에서 처리한다.
final class ZoomingScrollView: NSScrollView {
    weak var canvas: CanvasView?
    /// 트랙패드 동작이 ⌘ 와 함께 시작했는지. 도중에 ⌘ 를 떼거나 관성으로 이어져도 확대와 이동이 섞이지 않게 한다.
    private var isZooming = false

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began { isZooming = event.modifierFlags.contains(.command) }
        let isGesture = !event.phase.isEmpty || !event.momentumPhase.isEmpty
        let zooms = isGesture ? isZooming : event.modifierFlags.contains(.command)
        guard zooms, let canvas else { return super.scrollWheel(with: event) }
        if !event.momentumPhase.isEmpty { return }
        // 기기 방향을 기준으로, 위로 굴리면 확대한다.
        let delta = event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1)
        let factor = event.hasPreciseScrollingDeltas ? exp(delta * 0.01) : pow(1.1, delta)
        canvas.zoom(by: factor, at: canvas.convert(event.locationInWindow, from: nil))
    }
}

/// 많이 축소해 캔버스가 창보다 작아지면 가운데에 둔다.
/// 캔버스 크기를 정수로 내려서 생기는 1pt 미만의 틈은 무시해야 화면이 미세하게 움직이지 않는다.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let doc = documentView?.frame else { return r }
        if r.width - doc.width >= 1 { r.origin.x = (doc.width - r.width) / 2 }
        if r.height - doc.height >= 1 { r.origin.y = (doc.height - r.height) / 2 }
        return r
    }
}

final class EditorWindowController: NSWindowController, NSWindowDelegate {
    static let toolbarHeight: CGFloat = 80

    let model: EditorModel
    let canvas: CanvasView
    /// 이 창의 내용과 같은 클립보드의 changeCount
    var pasteboardChangeCount: Int?
    var onClose: ((EditorWindowController) -> Void)?

    let title: String
    /// 최근 작업에 저장했는지. 앱을 끝낼 때 두 번 저장하지 않게 한다.
    var isSaved = false

    /// 처음 열었을 때의 편집. 이것과 같으면 최근 작업에 저장하지 않는다.
    let initialState: EditState
    /// 최근 작업에서 열었으면 그 항목
    let restoredFrom: SessionStore.Entry?

    init(image: LoadedImage, title: String, restoring restored: SessionStore.Restored? = nil) {
        self.title = title
        initialState = restored?.state ?? EditState()
        restoredFrom = restored?.entry
        model = EditorModel(image: image, restoring: restored)
        canvas = CanvasView(model: model)

        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1280, height: 800)
        let margin = CanvasView.gutter * 2
        let image = NSSize(width: model.displayRect.width / model.scale, height: model.displayRect.height / model.scale)
        let size = NSSize(width: min(max(image.width + margin, 980), screen.width * 0.9),
                          height: min(max(image.height + margin + Self.toolbarHeight, 420), screen.height * 0.9))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.contentMinSize = NSSize(width: 960, height: 300)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        super.init(window: window)
        window.delegate = self

        let content = NSView(frame: NSRect(origin: .zero, size: size))
        let toolbar = NSHostingView(rootView: ToolbarView(
            model: model,
            choose: { [weak self] in self?.canvas.choose($0) },
            chooseCover: { [weak self] in self?.canvas.chooseCover($0) },
            copyAverageColor: { [weak self] in self?.canvas.copyAverageColor() },
            crop: { [weak self] in self?.canvas.cropToRegion() },
            fit: { [weak self] in self?.canvas.fitToContent() },
            save: { [weak self] in self?.saveDocument(nil) },
            saveGIF: { [weak self] in self?.saveBeforeAfterGIF(nil) },
            copy: { [weak self] in self?.canvas.copy(nil) }))
        toolbar.sizingOptions = []
        toolbar.frame = NSRect(x: 0, y: size.height - Self.toolbarHeight, width: size.width, height: Self.toolbarHeight)
        toolbar.autoresizingMask = [.width, .minYMargin]

        let scroll = ZoomingScrollView(frame: NSRect(x: 0, y: 0, width: size.width, height: size.height - Self.toolbarHeight))
        scroll.autoresizingMask = [.width, .height]
        scroll.contentView = CenteringClipView()
        scroll.documentView = canvas
        scroll.canvas = canvas
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        // 이미지를 옮길 여백 때문에 스크롤 막대가 늘 자리를 차지하지 않게 한다.
        scroll.scrollerStyle = .overlay
        scroll.usesPredominantAxisScrolling = false
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.1
        scroll.maxMagnification = 8
        scroll.backgroundColor = .underPageBackgroundColor
        content.addSubview(scroll)
        content.addSubview(toolbar)
        window.contentView = content

        canvas.observe(scroll)
        canvas.fitToWindow(nil)
        window.center()
        window.makeFirstResponder(canvas)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// 얹은 이미지를 얹기 전과 뒤로 번갈아 보여 주는 GIF 로 저장한다.
    @objc func saveBeforeAfterGIF(_ sender: Any?) {
        canvas.commitText()
        guard let window, let data = model.renderer.beforeAfterGIF(model.state) else {
            return model.show("⌘V 로 이미지를 얹으면 얹기 전과 뒤를 비교하는 GIF 를 만들 수 있습니다")
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.gif]
        panel.nameFieldStringValue = "전후 비교.gif"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do { try data.write(to: url) } catch { NSAlert(error: error).beginSheetModal(for: window) }
        }
    }

    @objc func saveDocument(_ sender: Any?) {
        canvas.commitText()
        guard let window, let data = model.exportImage()?.pngData else { return NSSound.beep() }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        panel.nameFieldStringValue = "주석 \(format.string(from: Date())).png"
        panel.beginSheetModal(for: window) { [model] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
                model.markExported()
            } catch {
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas.commitText()
        guard model.hasUnexportedEdits else { return true }
        let alert = NSAlert()
        alert.messageText = "복사하거나 저장하지 않은 주석이 있습니다."
        alert.informativeText = RecentWork.isEnabled ? "메뉴 막대의 최근 작업에서 다시 열 수 있습니다." : "창을 닫으면 주석이 사라집니다."
        alert.addButton(withTitle: "복사하고 닫기")
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "버리기").hasDestructiveAction = true
        alert.beginSheetModal(for: sender) { [weak self] response in
            switch response {
            case .alertFirstButtonReturn:
                self?.canvas.copy(nil)
                if self?.model.hasUnexportedEdits == false { sender.close() }
            case .alertThirdButtonReturn:
                sender.close()
            default:
                break
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() }
        onClose?(self)
    }
}
