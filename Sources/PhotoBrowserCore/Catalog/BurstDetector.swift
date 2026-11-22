import Foundation

/// 一组连拍。
public struct BurstGroup: Sendable {
    /// 组内的**拍摄单元**（每个单元 = 同一张的若干个格式）。
    public let shots: [ShotIndex.Shot]
    /// 建议留下的那一「张」。
    public let keeperShot: ShotIndex.Shot

    public init(shots: [ShotIndex.Shot], keeperShot: ShotIndex.Shot) {
        self.shots = shots
        self.keeperShot = keeperShot
    }

    /// 组里的所有文件（单元的成员全算上）。
    public var items: [MediaItem] {
        shots.flatMap(\.members)
    }

    /// 建议留下的那个**代表文件**（单元里有特征值的那个）。
    public var keeper: MediaItem {
        keeperShot.members.first ?? keeperShot.members[0]
    }

    /// 除 keeper 之外的那几个文件 —— 界面上标成「淘汰」的就是这些。
    ///
    /// 注意是**整个单元**都算：同一张照片的 RAW 和 JPEG 要留就一起留，
    /// 只留一半才是「半张」。
    public var others: [MediaItem] {
        let keeperIDs = Set(keeperShot.members.map(\.id))
        return items.filter { !keeperIDs.contains($0.id) }
    }
}

/// 一个参与比较的拍摄单元。
private struct BurstCandidate {
    let shot: ShotIndex.Shot
    /// 单元里有特征值的那个文件（比相似度时用它）。
    let representative: MediaItem
    let feature: [Float]
    let date: Date
    let rating: Int
}

/// 连拍检测。
///
/// **主信号是时间，不是特征值。** 同一个景点不同天拍的片子，特征距离也可能很近 ——
/// 只按特征聚类会把它们凑成一组提示"重复"，那是最气人的误报。
/// 连拍本来就是时间上的概念：同一台相机、几秒内连着按的几张。
/// 特征值只用来**校验**（防止把"同一秒里拍的另一件事"混进来）。
public enum BurstDetector {

    public struct Options: Sendable {
        /// 相邻两张的拍摄时间差不超过这个值，就算同一串。
        ///
        /// 3 秒是**连拍（驱动模式）**的口径：同一构图里连着按的那几张。
        /// 它不是"同一场景的重复"的口径 —— 实测这个 451 张的库里，
        /// 画面距离 < 0.5 的近重复有 140 对，其中只有 4 对落在 3 秒内，
        /// 剩下 136 对的间隔是 0–1 分钟（`我/IMG_4417…4439` 那串同机位九张就是典型）。
        /// 想连"一分钟内反复拍同一场景"一起收，窗口要开到 30–60 秒：
        /// 60 秒会变成 75 组、标掉 122 张、最大一组 12 张。要不要收是口味问题，默认先按连拍算。
        public var timeWindow: TimeInterval = 3
        /// 相邻两张的特征距离上限。
        ///
        /// **这是拿真实素材校准出来的**（`--selftest-burst`），不是拍的脑袋：
        /// 实测 451 张的库里，时间相邻（≤3 秒）的成对距离是 0.2–0.7（中位 0.4），
        /// 无关照片是 0.8–1.3（中位 0.9）—— 两堆分得很开，0.75 上下就是分界线。
        /// 取 0.8 还有个好处：0.8 / 0.9 / 1.0 三个值跑出来的结果完全一样，
        /// 说明这个数不在悬崖边上。
        public var maxDistance: Float = 0.8
        /// 两张就算一组。
        ///
        /// 一开始我写的是 3（"两张连拍没必要兴师动众"），但实测这个库里
        /// 3 秒内连拍 3 张的一次都没有 —— 那样功能等于不存在。
        /// （注意这是**窗口窄**的结果，不是"库里没有重复"：见 `timeWindow`。
        /// 真实原因是你更多是在同一机位隔十几秒到一分钟补几张，而不是开着连拍按。）
        /// 而"两张隔两三秒、文件名连号、画面几乎一样"恰恰是最典型的"删一张"场景。
        public var minimumCount = 2

        public init() {}
    }

    /// 找出连拍组。
    ///
    /// **判重是在「拍摄单元」之间做的，不是在文件之间。**
    /// 同一张照片的 RAW / 压缩 RAW / JPEG 折叠成一个单元（`ShotIndex`），
    /// 单元之间再比时间和画面 —— 否则每一组「同一张的两个格式」都会被当成重复，
    /// 结果就是 RAW 全被标成「淘汰」。
    ///
    /// - Parameters:
    ///   - items: 候选照片（视频会被忽略；没有拍摄时间或没有特征值的也会被忽略）。
    ///   - features: 特征值，键是 `MediaItem.id`。
    ///   - ratings: 已有的星级，用来挑"这组建议留哪张"。
    ///   - shots: 拍摄单元。不给就按 `items` 现算一份。
    public static func groups(
        among items: [MediaItem],
        features: [String: [Float]],
        ratings: [String: Int] = [:],
        shots: ShotIndex? = nil,
        options: Options = Options()
    ) -> [BurstGroup] {
        let shotIndex = shots ?? ShotIndex(items: items)

        var candidates: [BurstCandidate] = []
        for shot in shotIndex.shots {
            guard let representative = shot.representative(with: features) else { continue }
            // 拍摄时间取成员里最早的那个 —— 同一张的各格式 EXIF 时间一般一致，
            // 真有出入时取早的那个，符合「按拍摄时间挑 keeper」的口径。
            guard let date = shot.members.compactMap(\.captureDate).min() else { continue }
            candidates.append(BurstCandidate(
                shot: shot,
                representative: representative,
                feature: features[representative.id] ?? [],
                date: date,
                rating: shot.bestRating(ratings)))
        }

        candidates.sort { left, right in
            left.date == right.date ? left.shot.id < right.shot.id : left.date < right.date
        }
        guard candidates.count >= options.minimumCount else { return [] }

        var groups: [BurstGroup] = []
        var current: [BurstCandidate] = []

        func flush() {
            defer { current = [] }
            guard current.count >= options.minimumCount else { return }
            let keeper = keeper(of: current)
            groups.append(BurstGroup(
                shots: current.map(\.shot),
                keeperShot: keeper.shot))
        }

        for candidate in candidates {
            guard let previous = current.last else {
                current = [candidate]
                continue
            }
            let gap = candidate.date.timeIntervalSince(previous.date)
            // 和**上一张**比，不是和第一张比：连拍里机位会轻微移动，
            // 一路和第一张比会在长串中间断掉。时间窗口本身已经把漂移兜住了。
            let distance = ImageFeature.distance(previous.feature, candidate.feature)
            if gap <= options.timeWindow, distance <= options.maxDistance {
                current.append(candidate)
            } else {
                flush()
                current = [candidate]
            }
        }
        flush()
        return groups
    }

    /// 这一组里建议留哪一「张」。没有评分信号时不假装能判断"哪张更好"（清晰度、闭眼都没算过），
    /// 所以只按 评分 → 时间 → 路径 这个确定的顺序挑。
    private static func keeper(of candidates: [BurstCandidate]) -> BurstCandidate {
        candidates.max { left, right in
            if left.rating != right.rating { return left.rating < right.rating }
            if left.date != right.date { return left.date > right.date }
            return left.shot.id > right.shot.id
        } ?? candidates[0]
    }
}
