import InkoverCore
import SwiftUI

struct ToolbarView: View {
    @ObservedObject var model: EditorModel
    let choose: (Tool) -> Void
    let crop: () -> Void
    let fit: () -> Void
    let save: () -> Void
    let copy: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(Tool.allCases, id: \.self) { tool in
                    Button { choose(tool) } label: {
                        Image(systemName: tool.symbol)
                            .frame(width: 28, height: 26)
                            .foregroundStyle(model.tool == tool ? Color.white : Color.primary)
                            .background(model.tool == tool ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .help("\(tool.name) (\(tool.key.label))")
                    .accessibilityLabel(tool.name)
                }
            }
            Divider().frame(height: 20)
            HStack(spacing: 5) {
                ForEach(Array(InkColor.presets.enumerated()), id: \.offset) { index, preset in
                    Button { model.setColor(preset.color) } label: {
                        Circle().fill(Color(nsColor: preset.color.nsColor))
                            .overlay(Circle().strokeBorder(.gray.opacity(0.5)))
                            .frame(width: 16, height: 16)
                            .padding(3)
                            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: model.style.color == preset.color ? 2 : 0))
                    }
                    .help("\(preset.name) (\(index + 1))")
                    .accessibilityLabel(preset.name)
                }
            }
            Divider().frame(height: 20)
            HStack(spacing: 2) {
                ForEach(0...Int(Style.sizes.upperBound), id: \.self) { level in
                    Button { model.setSize(CGFloat(level)) } label: {
                        Circle().fill(Int(model.style.size.rounded()) == level ? Color.accentColor : Color.secondary)
                            .frame(width: CGFloat(5 + level * 3), height: CGFloat(5 + level * 3))
                            .frame(width: 20, height: 26)
                            .contentShape(Rectangle())
                    }
                    .help("크기 \(level + 1)  ([ 작게, ] 크게)")
                    .accessibilityLabel("크기 \(level + 1)")
                }
            }
            Spacer(minLength: 8)
            if model.region != nil {
                Button("자르기", action: crop).buttonStyle(.bordered).help("영역만 남기기 (↩)")
            }
            if model.canFit {
                Button("맞춤", action: fit).buttonStyle(.bordered).help("영역을 내용에 맞추기 (\(model.region == nil ? "F" : "A"))")
            }
            Button("저장", action: save).buttonStyle(.bordered).help("PNG 로 저장 (⌘S)")
            Button("복사", action: copy).buttonStyle(.borderedProminent).help("이미지 복사 (⌘C)")
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.bar)
    }
}
