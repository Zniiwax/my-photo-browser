import XCTest
@testable import PhotoBrowserCore

final class WorkspaceTests: XCTestCase {

    private func root(_ path: String) -> WorkspaceRoot {
        WorkspaceRoot(url: URL(fileURLWithPath: path))
    }

    private func item(_ path: String) -> MediaItem {
        MediaItem(url: URL(fileURLWithPath: path), kind: .photo, fileSize: 1000)
    }

    private func video(_ path: String) -> MediaItem {
        MediaItem(url: URL(fileURLWithPath: path), kind: .video, fileSize: 1000)
    }

    func testOwnerUsesLongestPrefix() {
        let roots = [root("/Users/w/Photos"), root("/Users/w/Photos/2024")]
        // 整块目录下的照片
        XCTAssertEqual(
            WorkspaceFiltering.owner(of: "/Users/w/Photos/2023/a.jpg", in: roots),
            "/Users/w/Photos")
        // 套在里面的那个项目文件夹，照片算在更具体的根下
        XCTAssertEqual(
            WorkspaceFiltering.owner(of: "/Users/w/Photos/2024/b.jpg", in: roots),
            "/Users/w/Photos/2024")
    }

    /// 前缀要按「目录」比，不能把 `/Photos2` 算进 `/Photos`。
    func testOwnerDoesNotMatchSiblingFolder() {
        let roots = [root("/Users/w/Photos")]
        XCTAssertNil(WorkspaceFiltering.owner(of: "/Users/w/Photos2/a.jpg", in: roots))
        XCTAssertEqual(
            WorkspaceFiltering.owner(of: "/Users/w/Photos/a.jpg", in: roots),
            "/Users/w/Photos")
    }

    func testFilterByRootAndCounts() {
        let roots = [root("/A"), root("/B")]
        let items = [
            item("/A/1.jpg"), item("/A/2.jpg"), item("/B/3.jpg"), item("/C/4.jpg")
        ]
        XCTAssertEqual(WorkspaceFiltering.items(items, in: nil, roots: roots).count, 4)
        XCTAssertEqual(
            WorkspaceFiltering.items(items, in: "/A", roots: roots).map(\.fileName),
            ["1.jpg", "2.jpg"])
        XCTAssertEqual(
            WorkspaceFiltering.counts(items, roots: roots), ["/A": 2, "/B": 1])
    }

    /// 两个根扫到同一个文件时只留一份（嵌套根一定会遇到）。
    func testDeduplicateKeepsFirstOccurrence() {
        let items = [
            item("/A/1.jpg"), item("/A/2.jpg"), item("/A/1.jpg"), item("/B/3.jpg")
        ]
        XCTAssertEqual(
            WorkspaceFiltering.deduplicated(items).map(\.fileName),
            ["1.jpg", "2.jpg", "3.jpg"])
    }

    func testFilterBySubfolderPath() {
        let items = [
            item("/A/成片/禾木/1.jpg"),
            item("/A/成片/赛里木湖/2.jpg"),
            item("/A/footage/3.jpg"),
            item("/A/4.jpg"),
        ]
        XCTAssertEqual(
            WorkspaceFiltering.items(items, under: "/A/成片").map(\.fileName),
            ["1.jpg", "2.jpg"])
        XCTAssertEqual(
            WorkspaceFiltering.items(items, under: "/A").count, 4)
        XCTAssertEqual(
            WorkspaceFiltering.items(items, under: nil).count, 4)
        // 目录边界：`/A/成` 不能把 `/A/成片` 算进去
        XCTAssertTrue(WorkspaceFiltering.items(items, under: "/A/成").isEmpty)
    }

    func testChainToDeepFolder() {
        let roots = [root("/A"), root("/A/成片")]
        // 套在里面的根要算得更具体，链从它开始
        XCTAssertEqual(
            WorkspaceFiltering.chain(to: "/A/成片/禾木", in: roots),
            ["/A/成片", "/A/成片/禾木"])
        XCTAssertEqual(WorkspaceFiltering.chain(to: "/A", in: roots), ["/A"])
        // 不在任何根下面
        XCTAssertTrue(WorkspaceFiltering.chain(to: "/B/禾木", in: roots).isEmpty)
    }

    // MARK: - 目录树

    /// 结构来自「扫到过哪些目录」，所以空文件夹也在树里。
    func testTreeKeepsStructureIncludingEmptyFolders() {
        let roots = [root("/A")]
        let tree = WorkspaceTree.build(
            folders: ["/A", "/A/成片", "/A/成片/禾木", "/A/空目录"],
            items: [item("/A/成片/禾木/1.jpg"), item("/A/2.jpg")],
            roots: roots)

        XCTAssertEqual(tree.count, 1)
        let a = tree[0]
        XCTAssertEqual(a.name, "A")
        XCTAssertEqual(a.counts.total, 2)
        XCTAssertEqual(a.directCounts.total, 1)          // /A/2.jpg
        XCTAssertEqual(a.children.map(\.name), ["成片", "空目录"])

        let chengPian = a.children[0]
        XCTAssertEqual(chengPian.counts.total, 1)        // 含子目录
        XCTAssertEqual(chengPian.directCounts.total, 0)  // 本层没有文件
        XCTAssertEqual(chengPian.children.map(\.name), ["禾木"])
        XCTAssertEqual(chengPian.children[0].counts.total, 1)

        // 空目录：结构在、数量为 0
        XCTAssertEqual(a.children[1].counts.total, 0)
        XCTAssertFalse(a.children[1].hasChildren)
    }

    /// 视频也是素材：目录树的数量不能只看照片。
    func testTreeCountsVideos() {
        let tree = WorkspaceTree.build(
            folders: ["/A", "/A/视频"],
            items: [item("/A/1.jpg"), video("/A/视频/a.mov"), video("/A/视频/b.mov")],
            roots: [root("/A")])

        XCTAssertEqual(tree[0].counts.total, 3)
        XCTAssertEqual(tree[0].counts.video, 2)
        XCTAssertEqual(tree[0].children[0].counts.video, 2)
    }

    /// 子目录按 Finder 那种自然顺序排（`2` 在 `10` 前面）。
    func testTreeSortsChildrenNaturally() {
        let tree = WorkspaceTree.build(
            folders: ["/A", "/A/10月", "/A/2月", "/A/1月"],
            items: [],
            roots: [root("/A")])
        XCTAssertEqual(tree[0].children.map(\.name), ["1月", "2月", "10月"])
    }

    /// 嵌套根：里面的根自己一棵树，外层那边不该重复算。
    func testTreeGivesNestedRootItsOwnBranch() {
        let roots = [root("/A"), root("/A/成片")]
        let tree = WorkspaceTree.build(
            folders: ["/A", "/A/成片", "/A/其它"],
            items: [item("/A/成片/1.jpg"), item("/A/其它/2.jpg")],
            roots: roots)

        XCTAssertEqual(tree.count, 2)
        XCTAssertEqual(tree[0].counts.total, 1)                       // 只算 /A/其它/2.jpg
        XCTAssertEqual(tree[0].children.map(\.name), ["其它"])
        XCTAssertEqual(tree[1].counts.total, 1)                       // /A/成片/1.jpg
    }

    func testTreeContainsPath() {
        let tree = WorkspaceTree.build(
            folders: ["/A", "/A/成片"],
            items: [],
            roots: [root("/A")])
        XCTAssertTrue(WorkspaceTree.contains("/A/成片", in: tree))
        XCTAssertFalse(WorkspaceTree.contains("/A/别的", in: tree))
    }

    /// 刚加进工作区、还没扫出东西时，根也要在（不然侧栏会空一下）。
    func testTreeShowsRootBeforeAnyItem() {
        let tree = WorkspaceTree.build(folders: [], items: [], roots: [root("/A")])
        XCTAssertEqual(tree.map(\.name), ["A"])
        XCTAssertEqual(tree[0].counts.total, 0)
        XCTAssertFalse(tree[0].hasChildren)
    }

    func testCountsDescribingText() {
        XCTAssertEqual(MediaCounts(photo: 3, raw: 1, video: 2).describingText, "4 张照片 · 2 个视频")
        XCTAssertEqual(MediaCounts(video: 2).describingText, "2 个视频")
        XCTAssertEqual(MediaCounts().describingText, "空文件夹")
    }
}
