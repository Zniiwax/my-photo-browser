import Foundation

/// 把一堆导出文件算成一份可执行的归档计划。
///
/// 计划阶段完全不改动磁盘（只读），所以预览（dry run）和真正执行是同一套逻辑。
public enum OrganizerPlanner {

    /// 算出归档计划。
    ///
    /// - Parameters:
    ///   - sources: 来源目录 / 文件（相对路径会先转成绝对路径）。
    ///   - options: 归档规则。
    ///   - progress: 进度回调 `(已完成, 总数, 说明)`。
    public static func plan(
        sources: [URL],
        options: OrganizerOptions,
        progress: ((Int, Int, String) -> Void)? = nil
    ) -> OrganizerPlan {
        let dest = absoluteURL(options.dest)
        var resolved = options
        resolved.dest = dest
        let resolvedSources = sources.map { absoluteURL($0) }
        var errors: [String] = []

        let files = collectFiles(resolvedSources, dest: dest, recursive: resolved.recursive, errors: &errors)
        let total = files.count

        // 先分类：照片 / 视频进媒体表，附属文件和其它文件单独走。
        var mediaKinds: [URL: OrganizerKind] = [:]
        var sidecarFiles: [URL] = []
        var otherFiles: [URL] = []
        for (index, url) in files.enumerated() {
            let kind = OrganizerClassifier.kind(for: url)
            switch kind {
            case .photo, .video: mediaKinds[url] = kind
            case .sidecar: sidecarFiles.append(url)
            case .other: otherFiles.append(url)
            }
            if let progress, (index + 1) % 50 == 0 {
                progress(index + 1, total, "分类 \(url.lastPathComponent)")
            }
        }

        // 第一遍：先把每个媒体文件的日期和照片子类算出来。
        // 照片子类要「同一天横向比较」才能决定要不要多一层目录，所以得先全部算完。
        let sortedMedia = mediaKinds.keys.sorted { $0.path.lowercased() < $1.path.lowercased() }
        var infoOf: [URL: OrganizerDateInfo] = [:]
        var variantOf: [URL: OrganizerPhotoVariant] = [:]
        for (index, url) in sortedMedia.enumerated() {
            guard let kind = mediaKinds[url] else { continue }
            let info = OrganizerDateResolver.resolve(url: url, kind: kind)
            infoOf[url] = info
            if kind == .photo {
                variantOf[url] = OrganizerClassifier.photoVariant(for: url, cameraMake: info.cameraMake)
            }
            if let progress, (index + 1) % 50 == 0 {
                progress(index + 1, total, "读取日期 \(url.lastPathComponent)")
            }
        }

        // 同一天的照片有几种类型 —— 只有一种就不用多一层目录（用户要的就是「同一天不区分」）。
        var variantsByDate: [Date: Set<OrganizerPhotoVariant>] = [:]
        if resolved.splitPhotos {
            let calendar = OrganizerDateResolver.calendar
            for url in sortedMedia where mediaKinds[url] == .photo {
                guard let info = infoOf[url], let variant = variantOf[url] else { continue }
                variantsByDate[calendar.startOfDay(for: info.date), default: []].insert(variant)
            }
        }

        // 实况照片的 .MOV 要跟同名照片待在一起，先把照片的信息按配对键备好。
        var photoMaster: [String: (OrganizerDateInfo, OrganizerPhotoVariant)] = [:]
        for url in sortedMedia where mediaKinds[url] == .photo {
            guard let info = infoOf[url], let variant = variantOf[url] else { continue }
            photoMaster[OrganizerClassifier.pairKey(for: url)] = (info, variant)
        }

        // 第二遍：定每个文件的目标目录。
        var dirOf: [URL: URL] = [:]
        for url in sortedMedia {
            guard let kind = mediaKinds[url], let info = infoOf[url] else { continue }
            let variant = variantOf[url]
            if resolved.keepLivePairs, kind == .video,
               let master = photoMaster[OrganizerClassifier.pairKey(for: url)] {
                dirOf[url] = targetDir(
                    kind: .photo,
                    variant: master.1,
                    date: master.0.date,
                    options: resolved,
                    variantsByDate: variantsByDate)
                continue
            }
            dirOf[url] = targetDir(
                kind: kind,
                variant: variant,
                date: info.date,
                options: resolved,
                variantsByDate: variantsByDate)
        }

        var entries: [OrganizerPlanEntry] = []
        var skipped: [OrganizerPlanEntry] = []
        var used: Set<String> = []
        let photoKeys = Set(photoMaster.keys)
        var byKey: [String: OrganizerPlanEntry] = [:]

        for url in sortedMedia {
            guard let kind = mediaKinds[url], let info = infoOf[url] else { continue }
            let folder = dirOf[url] ?? resolved.dest
            let entry = planMedia(
                url: url,
                kind: kind,
                info: info,
                variant: variantOf[url],
                folder: folder,
                photoKeys: photoKeys,
                options: resolved,
                used: &used)
            if entry.status == .planned {
                entries.append(entry)
                if byKey[OrganizerClassifier.pairKey(for: url)] == nil {
                    byKey[OrganizerClassifier.pairKey(for: url)] = entry
                }
            } else {
                skipped.append(entry)
            }
        }

        for url in sidecarFiles.sorted(by: byLowercasedPath) {
            planSidecar(url: url, byKey: byKey, options: resolved, used: &used, entries: &entries, skipped: &skipped)
        }

        for url in otherFiles.sorted(by: byLowercasedPath) {
            planOther(url: url, options: resolved, used: &used, entries: &entries, skipped: &skipped)
        }

        entries.sort { left, right in
            if left.date != right.date { return left.date < right.date }
            if left.kind.rawValue != right.kind.rawValue { return left.kind.rawValue < right.kind.rawValue }
            return (left.target?.path ?? "").lowercased() < (right.target?.path ?? "").lowercased()
        }

        return OrganizerPlan(
            entries: entries,
            skipped: skipped,
            sources: resolvedSources,
            dest: dest,
            options: resolved,
            errors: errors)
    }

    // MARK: - 扫描

    /// 收集要处理的文件（跳过隐藏文件、归档目录本身和符号链接目录）。
    static func collectFiles(
        _ sources: [URL],
        dest: URL,
        recursive: Bool,
        errors: inout [String]
    ) -> [URL] {
        var collected: [URL] = []
        var seen: Set<String> = []
        let excluded = normalizedPath(dest)

        for source in sources {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory) else {
                errors.append("来源不存在：\(source.path)")
                continue
            }
            let candidates = isDirectory.boolValue
                ? walk(source, recursive: recursive, excluded: excluded, errors: &errors)
                : [source]
            for url in candidates {
                let key = resolvedPath(url)
                if seen.contains(key) { continue }
                seen.insert(key)
                collected.append(url)
            }
        }
        return collected
    }

    /// 递归收集目录里的文件。
    ///
    /// 跳过隐藏文件（`.DS_Store`、隐藏的归档目录）、跳过符号链接目录（避免环路），
    /// 也跳过归档目录本身 —— 否则整理完再扫一次会把自己的成果再整理一遍。
    static func walk(_ root: URL, recursive: Bool, excluded: String, errors: inout [String]) -> [URL] {
        var found: [URL] = []
        var stack: [URL] = [root]
        while let current = stack.popLast() {
            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(
                    at: current,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: []).sorted(by: byLowercasedPath)
            } catch {
                errors.append("无法读取目录 \(current.path)：\(error.localizedDescription)")
                continue
            }
            for child in children {
                if child.lastPathComponent.hasPrefix(".") { continue }
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                let isSymlink = values?.isSymbolicLink ?? false
                let isDirectory = values?.isDirectory ?? false
                if isDirectory {
                    if isSymlink { continue }
                    if normalizedPath(child) == excluded { continue }
                    if recursive { stack.append(child) }
                } else {
                    // 排版成品写在素材目录里，别当成待整理的文件搬走。
                    if ExportNaming.isExportProduct(child.lastPathComponent) { continue }
                    found.append(child)
                }
            }
        }
        return found
    }

    // MARK: - 单个文件

    /// 给一个媒体文件定目标路径。
    static func planMedia(
        url: URL,
        kind: OrganizerKind,
        info: OrganizerDateInfo,
        variant: OrganizerPhotoVariant?,
        folder: URL,
        photoKeys: Set<String>,
        options: OrganizerOptions,
        used: inout Set<String>
    ) -> OrganizerPlanEntry {
        guard let size = fileSize(url) else {
            return skip(url: url, kind: kind, info: info, reason: "无法读取文件大小")
        }
        if size == 0 {
            return skip(url: url, kind: kind, info: info, reason: "文件为空（可能仍在写入），已跳过")
        }

        var note: String? = nil
        if options.keepLivePairs, kind == .video,
           photoKeys.contains(OrganizerClassifier.pairKey(for: url)) {
            note = "与同名照片配对（实况照片），放在一起"
        }

        let base = folder.appendingPathComponent(url.lastPathComponent)
        let resolution = resolveTarget(base: base, used: &used, options: options, size: size)
        guard let target = resolution.target else {
            return skip(url: url, kind: kind, info: info, reason: resolution.reason ?? "冲突策略要求跳过")
        }

        return OrganizerPlanEntry(
            source: url,
            kind: kind,
            variant: variant,
            date: info.date,
            dateSource: info.source,
            dateDetail: info.detail,
            target: target,
            note: note,
            conflict: resolution.conflict,
            size: size)
    }

    /// 附属文件（AAE / XMP / THM / SRT）跟着同名照片 / 视频走。
    static func planSidecar(
        url: URL,
        byKey: [String: OrganizerPlanEntry],
        options: OrganizerOptions,
        used: inout Set<String>,
        entries: inout [OrganizerPlanEntry],
        skipped: inout [OrganizerPlanEntry]
    ) {
        let info = OrganizerDateResolver.resolve(url: url, kind: .other)
        guard let size = fileSize(url) else {
            skipped.append(skip(url: url, kind: .sidecar, info: info, reason: "无法读取文件大小"))
            return
        }

        let master = byKey[OrganizerClassifier.pairKey(for: url)]
        guard let master, let masterTarget = master.target else {
            if options.includeOthers {
                planOther(url: url, options: options, used: &used, entries: &entries, skipped: &skipped)
            } else {
                skipped.append(skip(url: url, kind: .sidecar, info: info, reason: "没有找到同名照片/视频，留在原地"))
            }
            return
        }

        let base = masterTarget.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent)
        let resolution = resolveTarget(base: base, used: &used, options: options, size: size)
        guard let target = resolution.target else {
            skipped.append(skip(url: url, kind: .sidecar, info: info, reason: resolution.reason ?? "冲突策略要求跳过"))
            return
        }

        entries.append(OrganizerPlanEntry(
            source: url,
            kind: .sidecar,
            variant: nil,
            date: master.date,
            dateSource: info.source,
            dateDetail: info.detail,
            target: target,
            note: "跟随 \(master.source.lastPathComponent)",
            conflict: resolution.conflict,
            size: size))
    }

    /// 其它文件（非照片 / 视频 / 附属文件）。
    static func planOther(
        url: URL,
        options: OrganizerOptions,
        used: inout Set<String>,
        entries: inout [OrganizerPlanEntry],
        skipped: inout [OrganizerPlanEntry]
    ) {
        let info = OrganizerDateResolver.resolve(url: url, kind: .other)
        guard let size = fileSize(url) else {
            skipped.append(skip(url: url, kind: .other, info: info, reason: "无法读取文件大小"))
            return
        }
        guard options.includeOthers else {
            skipped.append(skip(url: url, kind: .other, info: info, reason: "不是照片/视频（可在设置里一并归档）"))
            return
        }

        var folder = options.dest.appendingPathComponent(options.otherDir)
        let datePart = dateDirectory(for: info.date, layout: options.layout)
        if !datePart.isEmpty {
            folder.appendPathComponent(datePart)
        }
        let base = folder.appendingPathComponent(url.lastPathComponent)
        let resolution = resolveTarget(base: base, used: &used, options: options, size: size)
        guard let target = resolution.target else {
            skipped.append(skip(url: url, kind: .other, info: info, reason: resolution.reason ?? "冲突策略要求跳过"))
            return
        }

        entries.append(OrganizerPlanEntry(
            source: url,
            kind: .other,
            variant: nil,
            date: info.date,
            dateSource: info.source,
            dateDetail: info.detail,
            target: target,
            conflict: resolution.conflict,
            size: size))
    }

    /// 跳过的条目。
    static func skip(url: URL, kind: OrganizerKind, info: OrganizerDateInfo, reason: String) -> OrganizerPlanEntry {
        OrganizerPlanEntry(
            source: url,
            kind: kind,
            variant: nil,
            date: info.date,
            dateSource: info.source,
            dateDetail: info.detail,
            target: nil,
            status: .skipped,
            skipReason: reason)
    }

    // MARK: - 目标路径

    /// 算出这个文件该待的目录。
    ///
    /// 结构是「照片 / 视频 → 日期 → [照片子类]」：
    ///
    /// - 照片子类这一层**只在当天有不止一种类型时**才加 ——
    ///   一天里只有一种类型时，多一层目录纯属添乱（用户要的就是「同一天不区分」）。
    /// - 子类目录必须**在日期之后**：要不要加这一层，本来就是「按天」决定的。
    static func targetDir(
        kind: OrganizerKind,
        variant: OrganizerPhotoVariant?,
        date: Date,
        options: OrganizerOptions,
        variantsByDate: [Date: Set<OrganizerPhotoVariant>]
    ) -> URL {
        var parts: [String] = []
        if options.split {
            parts.append(kind == .video ? options.videoDir : options.photoDir)
        }
        let datePart = dateDirectory(for: date, layout: options.layout)
        if !datePart.isEmpty {
            parts.append(datePart)
        }
        if kind == .photo, options.splitPhotos, let variant = variant {
            let day = OrganizerDateResolver.calendar.startOfDay(for: date)
            if let variants = variantsByDate[day], variants.count > 1 {
                parts.append(variantDirectory(variant, options: options))
            }
        }
        var url = options.dest
        for part in parts {
            url.appendPathComponent(part)
        }
        return url
    }

    /// 照片子类的目录名。
    static func variantDirectory(_ variant: OrganizerPhotoVariant, options: OrganizerOptions) -> String {
        switch variant {
        case .hif: return options.hifDir
        case .raw: return options.rawDir
        case .iphone: return options.iphoneDir
        case .other: return options.otherPhotoDir
        }
    }

    /// 日期目录名；`flat` 不加日期目录。
    static func dateDirectory(for date: Date, layout: OrganizerLayout) -> String {
        let components = OrganizerDateResolver.calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year, let month = components.month, let day = components.day else { return "" }
        switch layout {
        case .day: return String(format: "%04d-%02d-%02d", year, month, day)
        case .month: return String(format: "%04d-%02d", year, month)
        case .year: return String(format: "%04d", year)
        case .flat: return ""
        }
    }

    /// 目标冲突的处理。
    ///
    /// - `used` 是本次计划里已经占用的目标路径，用来发现「计划内部」的重名
    ///   （两个源文件映射到同一个目标名时，光看磁盘是发现不了的）。
    static func resolveTarget(
        base: URL,
        used: inout Set<String>,
        options: OrganizerOptions,
        size: Int64
    ) -> (target: URL?, conflict: OrganizerConflictKind, reason: String?) {
        let key = normalizedPath(base)
        let claimed = used.contains(key)
        let exists = FileManager.default.fileExists(atPath: base.path)
        if !claimed && !exists {
            used.insert(key)
            return (base, .new, nil)
        }

        if options.skipSameFile, exists, isRegularFile(base), fileSize(base) == size {
            return (nil, .skip, "目标已有同名同大小文件，视为已归档")
        }

        switch options.onConflict {
        case .skip:
            return (nil, .skip, "目标已存在：\(base.lastPathComponent)")
        case .overwrite:
            used.insert(key)
            return (base, .overwrite, nil)
        case .rename:
            for index in 1..<10000 {
                let candidate = renamedURL(base, index: index)
                let candidateKey = normalizedPath(candidate)
                if !used.contains(candidateKey), !FileManager.default.fileExists(atPath: candidate.path) {
                    used.insert(candidateKey)
                    return (candidate, .renamed, nil)
                }
            }
            return (nil, .skip, "同名文件过多，已跳过")
        }
    }

    /// 冲突时自动改名：`名字_1.扩展名`、`名字_2.扩展名` …
    static func renamedURL(_ base: URL, index: Int) -> URL {
        let stem = base.deletingPathExtension().lastPathComponent
        let ext = base.pathExtension
        let name = ext.isEmpty ? "\(stem)_\(index)" : "\(stem)_\(index).\(ext)"
        return base.deletingLastPathComponent().appendingPathComponent(name)
    }

    // MARK: - 工具

    /// 绝对路径（展开 ~、去掉 `.` / `..`）。
    static func absoluteURL(_ url: URL) -> URL {
        let expanded = (url.path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL
    }

    /// 路径比较用的键（Python 版用 `os.path.normcase`，macOS 上等于原样）。
    static func normalizedPath(_ url: URL) -> String {
        url.standardizedFileURL.path
    }

    /// 跟随符号链接后的路径（用来去重）。
    static func resolvedPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// 文件大小（字节）。
    static func fileSize(_ url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        guard let size = values?.fileSize else { return nil }
        return Int64(size)
    }

    /// 是不是普通文件（目录、符号链接都不算）。
    static func isRegularFile(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
        return values?.isRegularFile ?? false
    }

    /// 按路径排序（不区分大小写），和 Python 版的 `str(path).lower()` 一致。
    static func byLowercasedPath(_ left: URL, _ right: URL) -> Bool {
        left.path.lowercased() < right.path.lowercased()
    }
}
