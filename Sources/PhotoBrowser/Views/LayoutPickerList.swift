import SwiftUI
import PhotoBrowserCore

/// 挑排版的浮层。瀑布流顶栏和查看器顶栏共用一份。
///
/// 这里用浮层而不是 `Menu`：`Menu` 走 `.borderlessButton` 样式时不会绘制 label
/// 的背景，在查看器那排圆按钮里会显得没底座、而且和邻居不在一条线上。
struct LayoutPickerList: View {
    /// 当前有多少张可用素材，用来判断每个排版能不能选。
    let availableCount: Int
    let onPick: (LayoutKind) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("排版")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)

            ForEach(LayoutKind.allCases) { kind in
                row(kind)
            }
        }
        .padding(10)
        .frame(width: 272)
    }

    private func row(_ kind: LayoutKind) -> some View {
        let enabled = kind.inputRule.canSelect(count: availableCount)
        let shortfall = kind.inputRule.shortfall(count: availableCount)
        return Button {
            onPick(kind)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title)
                        .font(.system(size: 12))
                    Text(kind.subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Text(enabled ? kind.requirementText : "还需 \(shortfall) 张")
                    .font(.system(size: 10))
                    .foregroundStyle(enabled ? Color.secondary : Color.orange)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .help(enabled ? kind.subtitle : "还需要 \(shortfall) 张素材")
    }
}
