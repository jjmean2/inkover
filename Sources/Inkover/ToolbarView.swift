import InkoverCore
import SwiftUI

struct ToolbarView: View {
    @ObservedObject var model: EditorModel
    let choose: (Tool) -> Void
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
                ForEach(InkColor.allCases, id: \.self) { color in
                    Button { model.setColor(color) } label: {
                        Circle().fill(Color(nsColor: color.nsColor))
                            .overlay(Circle().strokeBorder(.gray.opacity(0.5)))
                            .frame(width: 16, height: 16)
                            .padding(3)
                            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: model.color == color ? 2 : 0))
                    }
                    .help("\(color.name) (\(color.rawValue + 1))")
                    .accessibilityLabel(color.name)
                }
            }
            Divider().frame(height: 20)
            HStack(spacing: 2) {
                ForEach(0..<Annotation.levelCount, id: \.self) { level in
                    Button { model.setLevel(level) } label: {
                        Circle().fill(model.level == level ? Color.accentColor : Color.secondary)
                            .frame(width: CGFloat(5 + level * 3), height: CGFloat(5 + level * 3))
                            .frame(width: 20, height: 26)
                            .contentShape(Rectangle())
                    }
                    .help("크기 \(level + 1)  ([ 작게, ] 크게)")
                    .accessibilityLabel("크기 \(level + 1)")
                }
            }
            Spacer(minLength: 8)
            if model.pendingCrop != nil {
                Text("↩ 자르기").font(.callout).foregroundStyle(.secondary).fixedSize()
            }
            if model.canFit {
                Button("맞춤", action: fit).buttonStyle(.bordered).help("영역을 내용에 맞추기 (F)")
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
