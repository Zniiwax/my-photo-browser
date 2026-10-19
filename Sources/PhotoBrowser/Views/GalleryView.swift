import SwiftUI
import AppKit
import PhotoBrowserCore

/// 滚动偏移的偏好值。
private struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// 读取内容顶边相对视口的位置（不影响布局，仅作为背景存在）。
private struct ScrollOffsetReader: View {
    let coordinateSpace: String

    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: ScrollOffsetKey.self,
                value: -proxy.frame(in: .named(coordinateSpace)).minY)
        }
    }
}

/// 记录顶部条目的轻量对象：写在滚动热路径上，不触发 SwiftUI 重绘。
private final class ScrollReporter {
    var onTopItemChange: ((String?) -> Void)?
    private var lastID: String?

    func report(offset: CGFloat, layout: MasonryLayout, items: [MediaItem]) {
        guard !items.isEmpty else { return }
        let index = MasonryLayoutEngine.itemIndex(atOffset: offset, in: layout)
        guard items.indices.contains(index) else { return }
        let id = items[index].id
        guard id != lastID else { return }
        lastID = id
        onTopItemChange?(id)
    }
}

private struct GalleryCell: Identifiable {
    let item: MediaItem
    let height: CGFloat
    var id: String { item.id }
}

/// Masonry 瀑布流照片墙。
///
/// 采用“每列一个 LazyVStack”的经典实现：布局与顺序由 MasonryLayoutEngine 决定，
/// 懒加载则由 SwiftUI 负责，因此只会为视口附近的照片请求缩略图。
///
/// 列数与列宽直接由当前视口宽度算出来（不缓存宽度状态），
/// 避免窗口尺寸变化或元数据补齐时出现“布局停在旧值”的问题。
struct GalleryView: View {
    @ObservedObject var state: AppState

    @State private var reporter = ScrollReporter()
    @State private var didAttemptRestore = false

    private let coordinateSpace = "gallery.scroll"

    var body: some View {
        // 外面这层只负责给常显滚动条让出位置（见 ScrollerFit.swift）。
        ScrollerFitted {
            GeometryReader { geometry in
                let layout = makeLayout(width: geometry.size.width)
                let columns = makeColumns(layout: layout)

                ScrollViewReader { proxy in
                    // 滚动条常显：照片墙这种长列表，用户得随时能拖。
                    //
                    // 这里只负责「别淡出」；滚动条**画在哪儿**是外面 ScrollerFitted 的事 ——
                    // 系统用常显滚动条时 SwiftUI 会把平台视图撑宽一条滚动条，
                    // 那条会溢出到隔壁面板上（抓不住）或者窗口外面（看不见）。
                    let scrollView = ScrollView(.vertical, showsIndicators: true) {
                        VStack(spacing: 0) {
                            // 零高度、参与正常布局的探针：随内容滚动而改变位置，
                            // 是 SwiftUI 里追踪滚动偏移最稳定的做法。
                            ScrollOffsetReader(coordinateSpace: coordinateSpace)
                                .frame(height: 0)

                            HStack(alignment: .top, spacing: layout.spacing) {
                                ForEach(columns.indices, id: \.self) { columnIndex in
                                    LazyVStack(alignment: .center, spacing: layout.spacing) {
                                        ForEach(columns[columnIndex]) { cell in
                                            PhotoCell(
                                                item: cell.item,
                                                width: layout.columnWidth,
                                                height: cell.height,
                                                isSelected: state.selectedIDs.contains(cell.item.id),
                                                onDelete: { state.moveToTrash([cell.item.id]) },
                                                onReveal: { state.revealInFinder(cell.item.url) },
                                                onFindSimilar: { state.findSimilar(to: cell.item) },
                                                onToggleSelection: { state.toggleSelection(cell.item.id) },
                                                rating: state.rating(for: cell.item.id),
                                                flag: state.flag(for: cell.item.id))
                                            .id(cell.item.id)
                                            // 格子滚进屏幕时才去取它的评分 / 旗标（只读看得见的那些）。
                                            .onAppear { state.requestRecord(for: cell.item.id) }
                                            // 只挂**一个**单击手势：单击立刻选中，第二下由 AppState
                                            // 自己按系统双击间隔认出来（见 `handleCellTap`）。
                                            //
                                            // 不能用 `.onTapGesture(count: 2)` + 单击两件套：同一个格子上
                                            // 挂两个手势时，SwiftUI 必须等双击间隔过完、确认没有第二下，
                                            // 才敢把第一下当单击交出来 —— 于是每次单击选中都慢半拍
                                            // （0.3–0.5s，且随系统「双击速度」变长）。回车/空格走的是
                                            // 键盘通道，不经过这层判定，所以那两个一直是即时的。
                                            .onTapGesture {
                                                // ⌘ 加减选、⇧ 连选，普通点击选中。
                                                let flags = NSEvent.modifierFlags
                                                state.handleCellTap(
                                                    itemID: cell.item.id,
                                                    command: flags.contains(.command),
                                                    shift: flags.contains(.shift))
                                            }
                                        }
                                    }
                                    .frame(width: layout.columnWidth, alignment: .top)
                                }
                            }
                            .padding(.horizontal, layout.pageMargin)
                            .padding(.top, layout.spacing)
                            .padding(.bottom, 48)
                            .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                    .coordinateSpace(.named(coordinateSpace))
                    .scrollIndicators(.visible)

                    Group {
                        if #available(macOS 15.0, *) {
                            // macOS 15+：直接读取滚动几何，最稳。
                            scrollView.onScrollGeometryChange(for: CGFloat.self) { geometry in
                                geometry.contentOffset.y + geometry.contentInsets.top
                            } action: { _, newValue in
                                handleScrollOffset(newValue, layout: layout)
                            }
                        } else {
                            scrollView.onPreferenceChange(ScrollOffsetKey.self) { offset in
                                handleScrollOffset(offset, layout: layout)
                            }
                        }
                    }
                    .onChange(of: state.displayItems) { _, _ in
                        attemptRestore(proxy: proxy, layout: layout)
                    }
                    // 从查看器退回来：滚到刚才那张，接着挑。
                    .onChange(of: state.revealRequestID) { _, id in
                        guard let id else { return }
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                        state.consumeRevealRequest()
                    }
                    .onAppear {
                        reporter.onTopItemChange = { [weak state] id in
                            state?.recordTopItem(id)
                        }
                        attemptRestore(proxy: proxy, layout: layout)
                    }
                    // 方向键的 ↑↓ 要知道「一行几张」，列数只有这里算得出来。
                    .task(id: layout.columnCount) {
                        state.gridColumnCount = layout.columnCount
                    }
                }
            }
        }
    }

    /// 滚动是热路径：只更新轻量对象，不触发照片墙重绘。
    private func handleScrollOffset(_ offset: CGFloat, layout: MasonryLayout) {
        MainActor.assumeIsolated {
            state.recordScrollOffset(offset)
            reporter.report(offset: offset, layout: layout, items: state.displayItems)
        }
    }

    // MARK: - 布局

    private func makeLayout(width: CGFloat) -> MasonryLayout {
        MasonryLayoutEngine.layout(
            items: state.displayItems,
            width: max(width, 320),
            minColumnWidth: state.density.minColumnWidth,
            spacing: state.density.spacing)
    }

    private func makeColumns(layout: MasonryLayout) -> [[GalleryCell]] {
        let items = state.displayItems
        return layout.columns.map { indices in
            indices.compactMap { index in
                guard items.indices.contains(index),
                      layout.itemHeights.indices.contains(index) else { return nil }
                return GalleryCell(item: items[index], height: layout.itemHeights[index])
            }
        }
    }

    // MARK: - 恢复浏览位置

    private func attemptRestore(proxy: ScrollViewProxy, layout: MasonryLayout) {
        guard !didAttemptRestore, !state.displayItems.isEmpty else { return }
        didAttemptRestore = true

        let targetID = state.restoreTargetItemID() ?? fallbackTargetID(layout: layout)
        state.markRestoreHandled()
        guard let targetID else { return }

        // 等布局稳定后再滚动，并补一次重试，避免懒加载尚未展开导致落空。
        DispatchQueue.main.async {
            withAnimation(.none) {
                proxy.scrollTo(targetID, anchor: .top)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            withAnimation(.none) {
                proxy.scrollTo(targetID, anchor: .top)
            }
        }
    }

    /// 上次记录的照片 id 已经失效时，用滚动偏移兜底。
    private func fallbackTargetID(layout: MasonryLayout) -> String? {
        let offset = state.restoreFallbackOffset()
        guard offset > 1, !state.displayItems.isEmpty else { return nil }
        let index = MasonryLayoutEngine.itemIndex(atOffset: offset, in: layout)
        guard state.displayItems.indices.contains(index) else { return nil }
        return state.displayItems[index].id
    }
}
