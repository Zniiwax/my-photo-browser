import Foundation
import PhotoBrowserCore

/// 打开 AI 编辑工作台的一次请求。
struct AIStudioRequest: Identifiable {
    let id = UUID()
    /// 待处理的照片，按用户选中的顺序 —— 队列顺序就是处理顺序。
    let items: [MediaItem]
    /// 打开时预选的玩法。没指定就用第一个单图玩法。
    let presetID: String?
    /// 自建玩法存在索引库里，工作台要读它、也要往里写，所以这里带一份。
    /// 它是 App 级的那个 `MediaCatalog`，不是工作台自己开的。
    let catalog: MediaCatalog?
    /// 玩法分组展开了哪几组要记住，存在偏好里。
    let persistence: AppPersistence
}
