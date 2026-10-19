import Foundation
import CryptoKit

/// 照片的**内容指纹**：用来在文件被改名 / 移动之后，把标注认回来。
///
/// 为什么需要：`photo` 表以路径为主键，照片一改名，评分 / 旗标 / 标签 / 768 维特征值
/// 就全丢了 —— 而重跑分析是有实际成本的（一万张要几分钟）。
///
/// 为什么不是"整个文件的哈希"：25MB × 一万张 = 几分钟纯 I/O。这里取
/// **文件大小 + 头 64KB + 尾 64KB**，同样能区分照片，代价只有几百微秒。
///
/// 注意它认的是"同一个文件"，不是"同一张照片"：在 Lightroom 里重新导出一遍，
/// 字节变了就是另一个文件，标注不跟过去 —— 那是对的。
public enum MediaFingerprint {

    /// 头尾各取多少字节参与哈希。
    static let sampleSize = 64 * 1024

    /// 算不出来就返回 nil（文件读不了、没权限），调用方**退回今天的行为**（按路径记账），
    /// 而不是把记录删掉。
    public static func compute(for url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }

        var hasher = SHA256()
        withUnsafeBytes(of: size.bigEndian) { hasher.update(bufferPointer: $0) }

        func sample(at offset: UInt64) {
            try? handle.seek(toOffset: offset)
            if let data = try? handle.read(upToCount: sampleSize), !data.isEmpty {
                hasher.update(data: data)
            }
        }
        sample(at: 0)
        // 文件比两个采样段还长才取尾巴；短文件取头就够区分了。
        if size > UInt64(sampleSize * 2) {
            sample(at: size - UInt64(sampleSize))
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
