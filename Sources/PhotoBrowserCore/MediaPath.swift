import Foundation

/// 文件路径的规范化。
///
/// macOS 上同一个地方有两种写法：`/var/x`、`/tmp/x` 这些其实是指向 `/private/var/x`、
/// `/private/tmp/x` 的符号链接。用户选文件夹时拿到的是不带前缀的那种，而 Foundation
/// **枚举目录时给的是带 `/private` 的那种** —— 于是同一棵树被劈成两种路径。
///
/// 后果很实在：前缀比较（「这张照片属于哪个根」）会对不上，素材会从目录树和侧栏数量里
/// 凭空消失，只剩网格里还在。所以两边都过一遍这里，统一成不带 `/private` 的写法。
public enum MediaPath {

    /// 去掉 `/private` 前缀。`/private/...` 下面只挂着 `var` / `tmp` 这些系统目录，
    /// 它们在根上都有同名入口，所以去掉前缀不会指错地方。
    public static func canonical(_ path: String) -> String {
        guard path.hasPrefix("/private/") else { return path }
        return String(path.dropFirst("/private".count))
    }

    public static func canonical(_ url: URL) -> URL {
        URL(fileURLWithPath: canonical(url.path), isDirectory: url.hasDirectoryPath)
    }
}
