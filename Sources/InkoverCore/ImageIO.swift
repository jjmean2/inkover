import AppKit

public struct LoadedImage {
    public let image: CGImage
    /// 포인트당 픽셀 수. Retina 스크린샷은 2
    public let scale: CGFloat

    public init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
    }

    public init?(data: Data) {
        guard let rep = NSBitmapImageRep(data: data), let image = rep.cgImage else { return nil }
        let ratio = rep.size.width > 0 ? CGFloat(rep.pixelsWide) / rep.size.width : 1
        self.init(image: image, scale: (1...3).contains(ratio) ? ratio : 1)
    }

    public init?(pasteboard: NSPasteboard) {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: ["public.image"],
        ]
        if let url = pasteboard.readObjects(forClasses: [NSURL.self], options: options)?.first as? URL,
           let data = try? Data(contentsOf: url), let loaded = LoadedImage(data: data) {
            self = loaded
            return
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type), let loaded = LoadedImage(data: data) {
                self = loaded
                return
            }
        }
        return nil
    }

    /// 픽셀 수는 그대로 두고 DPI 로 배율을 남긴다.
    private var rep: NSBitmapImageRep {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        return rep
    }

    public var pngData: Data? { rep.representation(using: .png, properties: [:]) }

    @discardableResult
    public func write(to pasteboard: NSPasteboard) -> Bool {
        guard let png = pngData else { return false }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = rep.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }
}
