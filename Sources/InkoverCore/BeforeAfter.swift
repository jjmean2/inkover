import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension Renderer {
    /// 마지막에 얹은 이미지가 있으면 얹기 전과 얹은 뒤를 번갈아 보여 주는 GIF. 얹은 이미지는 반투명이어도 불투명하게 넣는다.
    public func beforeAfterGIF(_ state: EditState, delay: Double = 1) -> Data? {
        guard let index = state.annotations.lastIndex(where: { $0.kind == .image }),
              case .image(let id, let frame, _, let turns) = state.annotations[index].content else { return nil }
        var after = state
        after.annotations[index].content = .image(id, frame: frame, opacity: 1, turns: turns)
        var before = state
        before.annotations.remove(at: index)
        // 두 장면의 크기가 같아야 하므로 얹은 뒤의 범위로 둘 다 그린다.
        let area = outputRect(for: after)
        guard let first = render(before, area: area, outputScale: state.outputScale),
              let second = render(after, area: area, outputScale: state.outputScale) else { return nil }
        let data = NSMutableData()
        guard let gif = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 2, nil) else { return nil }
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for frame in [first, second] {
            CGImageDestinationAddImage(gif, frame, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
        }
        return CGImageDestinationFinalize(gif) ? data as Data : nil
    }
}
