import Foundation
import PhotoBrowserCore

extension MCPContext {
    static func catalogTools() -> [MCPTool] {
        let path: [String: Any] = ["type": "string", "description": "Absolute local media path in an authorized root."]
        let folder: [String: Any] = ["type": "string", "description": "Absolute local folder in an authorized root."]
        let paths: [String: Any] = ["type": "array", "items": path, "minItems": 1, "maxItems": 100]
        let smallBatch: [String: Any] = ["type": "array", "items": path, "minItems": 1, "maxItems": 32]
        let confirmed: [String: Any] = ["type": "boolean", "description": "Set true only after the user approved this exact update."]
        let rating: [String: Any] = ["type": "integer", "minimum": 0, "maximum": 5]
        let flag: [String: Any] = ["type": "string", "enum": ["none", "pick", "reject"]]
        let limit: [String: Any] = ["type": "integer", "minimum": 1, "maximum": 500]
        return [
            MCPTool(name: "library_roots", description: "List the accessible PhotoBrowser workspace folders, or folders explicitly configured at launch. Does not read their contents.",
                    properties: [:], required: [], readOnly: true) { c, _ in
                ["roots": c.roots.map(c.reference), "catalogWritesEnabled": c.allowWrites,
                 "scope": c.usesAppWorkspace ? "app-workspace" : "explicit-roots",
                 "unavailableWorkspaceRoots": c.unavailableWorkspaceRoots]
            },
            MCPTool(name: "media_find", description: "Find photos/RAW/videos using filename, indexed content labels, stars or flags. If folder is omitted, searches only the accessible PhotoBrowser workspace folders (or explicit roots). Does not classify new photos.",
                    properties: ["folder": folder, "query": ["type": "string"], "minimumRating": rating,
                                 "exactRating": rating, "flag": flag, "includeRejected": ["type": "boolean"],
                                 "kind": ["type": "string", "enum": MediaKind.allCases.map(\.rawValue)],
                                 "recursive": ["type": "boolean"], "limit": limit,
                                 "offset": ["type": "integer", "minimum": 0, "maximum": 20000]],
                    required: [], readOnly: true) { c, a in
                try await c.findMedia(a)
            },
            MCPTool(name: "media_metadata", description: "Read a photo or video's technical details and catalog stars, flags and tags. Does not expose GPS coordinates or modify the file.",
                    properties: ["path": path], required: ["path"], readOnly: true) { c, a in
                let url = try c.file(a["path"] as! String)
                let kind = try c.mediaKind(url)
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let info = await MediaMetadataReader.loadDetails(url: url, kind: kind,
                    fileSize: Int64(values.fileSize ?? 0), fileDate: values.contentModificationDate)
                let record = try c.catalog()?.record(for: url.path)
                var result = c.reference(url)
                result["kind"] = kind.rawValue
                result["bytes"] = values.fileSize
                result["rating"] = record?.rating ?? 0
                result["flag"] = record?.flag.rawValue ?? PhotoFlag.none.rawValue
                result["labels"] = record?.labels ?? []
                result["cameraMake"] = info.cameraMake
                result["cameraModel"] = info.cameraModel
                result["lensModel"] = info.lensModel
                result["focalLength"] = info.focalLength
                result["aperture"] = info.aperture
                result["exposureTime"] = info.exposureTime
                result["iso"] = info.iso
                result["duration"] = info.duration
                result["frameRate"] = info.frameRate
                result["codec"] = info.codec
                result["audioChannels"] = info.audioChannels
                if let size = info.pixelSize {
                    result["width"] = Int(size.width)
                    result["height"] = Int(size.height)
                }
                if let date = info.captureDate { result["captureDate"] = ISO8601DateFormatter().string(from: date) }
                return result
            },
            MCPTool(name: "media_classify", description: "Analyze selected still photos with local Apple Vision; return content labels without saving or uploading anything.",
                    properties: ["paths": smallBatch], required: ["paths"], readOnly: true) { c, a in
                let entries = try c.mediaPaths(a["paths"] as! [String], stillOnly: true)
                let output: [[String: Any]] = entries.map { url in
                    var result = c.reference(url)
                    if let analysis = PhotoClassifier.classify(url: url) {
                        result["labels"] = analysis.labels
                        result["hasSimilarityFeature"] = analysis.feature != nil
                    } else { result["error"] = "Local Vision did not return a result." }
                    return result
                }
                return ["results": output]
            },
            MCPTool(name: "catalog_index_content", description: "Analyze explicitly selected still photos and save the labels and similarity index locally. Requires write mode and confirmation; doesn't change originals or upload them.",
                    properties: ["paths": smallBatch, "confirmed": confirmed],
                    required: ["paths", "confirmed"], readOnly: false) { c, a in
                try c.checkConfirmation(a)
                let entries = try c.mediaPaths(a["paths"] as! [String], stillOnly: true)
                let db = try c.catalog(write: true)!
                var results: [[String: Any]] = []
                for url in entries {
                    var item = c.reference(url)
                    do {
                        guard let labels = PhotoClassifier.classify(url: url) else {
                            throw MCPError("Local Vision did not return a result.")
                        }
                        try db.setLabels(labels.labels, feature: labels.feature, for: url.path)
                        item["labels"] = labels.labels
                    } catch { item["error"] = error.localizedDescription }
                    results.append(item)
                }
                c.notifyCatalogChanged()
                return ["results": results]
            },
            MCPTool(name: "media_similar", description: "Find similar photos within a folder using already indexed local visual features. Returns nearby matches, not a duplicate verdict.",
                    properties: ["path": path, "folder": folder, "limit": limit],
                    required: ["path", "folder"], readOnly: true) { c, a in
                let url = try c.file(a["path"] as! String)
                guard try c.mediaKind(url).isStill else { throw MCPError("Similarity requires a still photo.") }
                guard let db = try c.catalog() else { return ["matches": [], "indexed": 0] }
                guard let feature = db.feature(for: url.path) ?? PhotoClassifier.classify(url: url)?.feature else {
                    throw MCPError("The reference photo has no local visual feature.")
                }
                let folder = try c.folder(a["folder"] as! String)
                let found = try await c.scan(folder: folder, recursive: true)
                let candidates = found.items.filter { $0.kind.isStill && $0.id != url.path }.map(\.id)
                let features = db.features(for: candidates)
                let hits = SimilaritySearch.nearest(to: ImageFeature.decode(feature),
                    among: features, limit: a["limit"] as? Int ?? 20)
                return ["matches": hits.filter { $0.distance.isFinite }.map {
                    c.reference(URL(fileURLWithPath: $0.path)).merging(["distance": $0.distance]) { x, _ in x }
                }, "indexed": features.count, "scanLimitReached": found.capped]
            },
            MCPTool(name: "catalog_set_rating", description: "Set selected photo/video ratings from zero (clear) to five. Updates only PhotoBrowser's catalog, with explicit confirmation.",
                    properties: ["paths": paths, "rating": rating, "confirmed": confirmed],
                    required: ["paths", "rating", "confirmed"], readOnly: false) { c, a in
                try c.checkConfirmation(a)
                let entries = try c.mediaPaths(a["paths"] as! [String])
                let number = a["rating"] as! Int
                let db = try c.catalog(write: true)!
                try db.setRating(number, for: entries.map(\.path))
                c.notifyCatalogChanged()
                return ["updated": entries.count, "rating": number, "files": entries.map(c.reference)]
            },
            MCPTool(name: "catalog_set_flag", description: "Set selected photo/video flags to pick, reject, or none. No originals are moved or deleted.",
                    properties: ["paths": paths, "flag": flag, "confirmed": confirmed],
                    required: ["paths", "flag", "confirmed"], readOnly: false) { c, a in
                try c.checkConfirmation(a)
                let entries = try c.mediaPaths(a["paths"] as! [String])
                let value = PhotoFlag(rawValue: a["flag"] as! String)!
                let db = try c.catalog(write: true)!
                try db.setFlag(value, for: entries.map(\.path))
                c.notifyCatalogChanged()
                return ["updated": entries.count, "flag": value.rawValue, "files": entries.map(c.reference)]
            }
        ]
    }

    private func checkConfirmation(_ args: [String: Any]) throws {
        guard allowWrites, args["confirmed"] as? Bool == true else {
            throw MCPError("Disabled without --allow-writes and confirmed:true after user approval.")
        }
    }

    private func mediaKind(_ url: URL) throws -> MediaKind {
        guard let kind = SupportedFormats.kind(for: url) else { throw MCPError("Unsupported media: \(url.lastPathComponent)") }
        return kind
    }

    private func mediaPaths(_ items: [String], stillOnly: Bool = false) throws -> [URL] {
        var seen = Set<String>()
        var files: [URL] = []
        for raw in items {
            let url = try file(raw)
            let kind = try mediaKind(url)
            guard !stillOnly || kind.isStill else { throw MCPError("Not a still photo: \(url.lastPathComponent)") }
            if seen.insert(url.path).inserted { files.append(url) }
        }
        return files
    }

    private func scan(folder: URL, recursive: Bool) async throws -> (items: [MediaItem], capped: Bool, issues: Int) {
        try await scan(folders: [folder], recursive: recursive, skipUnavailable: false)
    }

    private func scan(folders: [URL], recursive: Bool,
                      skipUnavailable: Bool) async throws -> (items: [MediaItem], capped: Bool, issues: Int) {
        let scanner = MediaScanner(includeVideos: true, batchSize: 64, maxDepth: recursive ? 32 : 0)
        var issues = 0
        var items: [MediaItem] = []
        var seen = Set<String>()
        for candidate in folders {
            try Task.checkCancellation()
            let folder: URL
            do { folder = try self.folder(candidate.path) }
            catch {
                if !skipUnavailable { throw error }
                issues += 1
                continue
            }
            for await event in scanner.scan(folder: folder) {
                switch event {
                case .batch(let batch):
                    for i in batch where !seen.contains(i.id) && (try? file(i.id)) != nil {
                        seen.insert(i.id)
                        items.append(i)
                        if items.count >= 20000 { return (items, true, issues) }
                    }
                case .failed(let reason):
                    if !skipUnavailable { throw MCPError(reason) }
                    issues += 1
                case .issue: issues += 1
                default: break
                }
            }
        }
        return (items, false, issues)
    }

    private func findMedia(_ args: [String: Any]) async throws -> [String: Any] {
        let selected = try (args["folder"] as? String).map { try folder($0) }
        let folders = selected.map { [$0] } ?? roots
        let found = try await scan(folders: folders, recursive: args["recursive"] as? Bool ?? true,
                                   skipUnavailable: selected == nil)
        let entries = try catalog()?.records(for: found.items.map(\.id)) ?? [:]
        let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let labels = Set(SearchQuery.labels(for: query))
        let minimum = args["minimumRating"] as? Int ?? 0
        let exact = args["exactRating"] as? Int
        let flag = (args["flag"] as? String).flatMap(PhotoFlag.init(rawValue:))
        let includeRejected = args["includeRejected"] as? Bool ?? true
        let kind = args["kind"] as? String
        let result = found.items.filter { item in
            let record = entries[item.id], stars = record?.rating ?? 0, mark = record?.flag ?? .none
            return stars >= minimum && (exact == nil || stars == exact)
                && (flag == nil || mark == flag) && (includeRejected || mark != .reject)
                && (kind == nil || item.kind.rawValue == kind)
                && (query.isEmpty || item.fileName.localizedCaseInsensitiveContains(query)
                    || (record?.labels ?? []).contains(where: { labels.contains($0) }))
        }
        let limit = args["limit"] as? Int ?? 100
        let offset = args["offset"] as? Int ?? 0
        let page = result.dropFirst(offset).prefix(limit)
        var output: [String: Any] = [
            "files": page.map { item -> [String: Any] in
                var value = reference(item.url)
                value["name"] = item.fileName
                value["kind"] = item.kind.rawValue
                value["bytes"] = item.fileSize
                value["rating"] = entries[item.id]?.rating ?? 0
                value["flag"] = entries[item.id]?.flag.rawValue ?? PhotoFlag.none.rawValue
                value["labels"] = entries[item.id]?.labels ?? []
                return value
            }, "returned": page.count, "matchesScanned": result.count, "scanned": found.items.count,
            "scanLimitReached": found.capped, "issues": found.issues, "contentSearchUsesExistingIndex": true,
            "scope": selected == nil ? (usesAppWorkspace ? "app-workspace" : "explicit-roots") : "folder",
            "unavailableWorkspaceRoots": selected == nil ? unavailableWorkspaceRoots : 0
        ]
        if offset + page.count < result.count { output["nextOffset"] = offset + page.count }
        return output
    }

    private func notifyCatalogChanged() {
        guard sharesAppCatalog else { return }
        DistributedNotificationCenter.default().post(name: MediaCatalog.localChangeNotification, object: nil)
    }
}
