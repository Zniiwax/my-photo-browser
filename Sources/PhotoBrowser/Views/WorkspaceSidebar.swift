import SwiftUI
import PhotoBrowserCore

/// 左侧的工作区栏：`全部素材` + 每个根文件夹，以及它下面的子目录。
///
/// 工作区是一组文件夹，不是「当前打开的那一个」—— 所以这里列出来的每一行都能点，
/// 点一下就把网格筛到那个文件夹（含它下面的所有子目录）。目录结构和访达里一致，
/// 子目录可以展开收起；空文件夹也在（结构是磁盘的事实，不是「有没有素材」）。
/// 根那行悬停会出现 ✕，只从工作区移除，不动磁盘。
struct WorkspaceSidebar: View {
    @ObservedObject var state: AppState

    static let width: CGFloat = 216

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollerFitted {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        allItemsRow
                        folderSection
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                }
            }
            Divider()
            footer
        }
        .frame(width: Self.width)
        .background(DS.Surface.panel)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("工作区")
                .font(DS.Text.secondaryEmphasis)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text("\(state.roots.count) 个文件夹")
                .font(DS.Text.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var allItemsRow: some View {
        SidebarRow(
            title: "全部素材",
            symbol: "square.grid.2x2",
            count: state.workspaceItemCount,
            isSelected: state.selectedPath == nil,
            onSelect: { state.selectPath(nil) },
            help: "工作区里所有文件夹的素材")
    }

    @ViewBuilder
    private var folderSection: some View {
        if !state.roots.isEmpty {
            Text("文件夹")
                .font(DS.Text.caption)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 2)
        }
        ForEach(state.workspaceTree) { node in
            WorkspaceTreeRow(state: state, node: node, depth: 0)
        }
    }

    private var footer: some View {
        Button {
            state.chooseFolder()
        } label: {
            Label("添加文件夹", systemImage: "plus")
                .font(DS.Text.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .help("再加一个文件夹到工作区（⌘O）")
    }
}

/// 一个文件夹（一行）+ 展开时的子文件夹。
///
/// 单独一个类型，是因为要递归：`nodes` 直接递归会让编译器推不出不透明的返回类型。
private struct WorkspaceTreeRow: View {
    @ObservedObject var state: AppState
    let node: WorkspaceNode
    let depth: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            SidebarRow(
                title: node.name,
                symbol: "folder",
                count: node.totalCount,
                depth: depth,
                isSelected: state.selectedPath == node.id,
                isExpanded: state.isExpanded(node.id),
                onToggleExpand: node.hasChildren ? { state.toggleExpanded(node.id) } : nil,
                onSelect: { state.selectPath(node.id) },
                // 只有根能「移出工作区」；子目录是它的一部分，单独移除没有意义。
                onRemove: depth == 0 ? { state.removeRoot(node.id) } : nil,
                help: helpText)

            if node.hasChildren, state.isExpanded(node.id) {
                ForEach(node.children) { child in
                    WorkspaceTreeRow(state: state, node: child, depth: depth + 1)
                }
            }
        }
    }

    /// 悬停提示：完整路径 + 这层的构成（本层 / 含子目录）。
    private var helpText: String {
        // 只有一层时不必分「本层 / 含子目录」——那两个数是一样的。
        guard node.hasChildren else { return "\(node.url.path)\n\(node.counts.describingText)" }

        var lines = [node.url.path, "含子目录：\(node.counts.describingText)"]
        if node.directCounts.total > 0 {
            lines.append("本层直接放在这里的：\(node.directCounts.describingText)")
        } else {
            lines.append("本层没有文件，都在子目录里")
        }
        return lines.joined(separator: "\n")
    }
}

/// 侧栏里的一行。悬停才露出「移除」—— 平时保持安静。
private struct SidebarRow: View {
    let title: String
    let symbol: String
    var count: Int?
    var depth: Int = 0
    let isSelected: Bool
    var isExpanded: Bool = false
    var onToggleExpand: (() -> Void)?
    let onSelect: () -> Void
    var onRemove: (() -> Void)?
    var help: String?

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            disclosure

            Image(systemName: symbol)
                .font(DS.Text.icon)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .frame(width: 16)

            Text(title)
                .font(DS.Text.primary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 4)

            if hovering, let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(DS.Text.glyph)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("从工作区移除（不动磁盘上的文件）")
            } else if let count {
                Text("\(count)")
                    .font(DS.Text.captionNumber)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 6 + CGFloat(depth) * 12)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                .fill(isSelected ? DS.Surface.selected
                      : (hovering ? DS.Surface.hover : Color.clear)))
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { hovering = $0 }
        .help(help ?? title)
    }

    /// 展开箭头。叶子节点也占同样的宽度，这样同一层的图标能对齐。
    @ViewBuilder
    private var disclosure: some View {
        if let onToggleExpand {
            Button(action: onToggleExpand) {
                Image(systemName: "chevron.right")
                    .font(DS.Text.glyph)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(.secondary)
                    .frame(width: 12, height: 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "收起" : "展开")
        } else {
            Color.clear.frame(width: 12, height: 12)
        }
    }
}
