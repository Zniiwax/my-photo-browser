import Foundation
import CoreFoundation
import Darwin
import PhotoBrowserCore

extension MCPContext {
    static func organizationTools() -> [MCPTool] {
        // The server owns this pair for a single, serial stdio session.
        let session = OrganizationSession()
        return [
            MCPTool(
                name: "organize_preview",
                description: """
                Plan a local media archive without changing files. Supply absolute file/folder paths \
                and a separate existing destination in authorized roots. Includes matching sidecars; \
                skips exports, hidden items, packages, links and conflicts. Limit 500 files per batch. \
                Default copy keeps originals; move removes originals from their current paths. \
                Show the user the mode and manifest before applying. Token expires in 10 minutes.
                """,
                properties: [
                    "sources": ["type": "array", "items": ["type": "string"],
                                "minItems": 1, "maxItems": OrganizationSession.maxCount] as [String: Any],
                    "destination": ["type": "string", "description": "Existing archive folder."],
                    "mode": ["type": "string", "enum": ["copy", "move"], "default": "copy"] as [String: Any],
                    "layout": ["type": "string", "enum": ["day", "month", "year", "flat"], "default": "day"] as [String: Any],
                    "recursive": ["type": "boolean", "default": true] as [String: Any],
                    "split": ["type": "boolean", "default": true, "description": "Separate photos and videos."] as [String: Any],
                    "splitPhotos": ["type": "boolean", "default": true, "description": "Group mixed photo variants by type."] as [String: Any],
                    "keepLivePairs": ["type": "boolean", "default": true, "description": "Keep matching photo/video pairs together."] as [String: Any]
                ],
                required: ["sources", "destination"], readOnly: true
            ) { context, args in
                try session.preview(context, args)
            },
            MCPTool(
                name: "organize_apply",
                description: """
                Apply an unchanged organize_preview exactly once in this session. Requires --allow-writes \
                and confirmed=true ONLY after the user approves the specific operation, including any moves. \
                Does not overwrite or delete conflicts. Inspect failed and reportWritten before retrying.
                """,
                properties: ["token": ["type": "string"], "confirmed": ["type": "boolean"]],
                required: ["token", "confirmed"], readOnly: false
            ) { context, args in
                try session.apply(context, args)
            }
        ]
    }
}

private final class OrganizationSession {
    static let maxCount = 500
    private let lifetime: TimeInterval = 600
    private var pending: [String: Ticket] = [:]

    private struct Ticket {
        let owner: ObjectIdentifier
        let expires: TimeInterval
        let args: [String: Any]
        let snapshot: Snapshot
    }

    private struct Snapshot: Equatable {
        let destination: String
        let destinationID: Stamp
        let sources: [String: Stamp]
        let targets: [String: String]
    }

    // A replacement with the same filename and length must also invalidate the token.
    private struct Stamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modifiedSeconds, modifiedNanos, changedSeconds, changedNanos: Int

        init(_ url: URL, directory: Bool = false) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0,
                  (info.st_mode & S_IFMT) == (directory ? S_IFDIR : S_IFREG) else {
                throw MCPError("Missing or unsafe archive item: \(url.lastPathComponent)")
            }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanos = info.st_mtimespec.tv_nsec
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanos = info.st_ctimespec.tv_nsec
        }
    }

    func preview(_ context: MCPContext, _ args: [String: Any]) throws -> [String: Any] {
        let (plan, snapshot) = try prepare(context, args)
        let now = ProcessInfo.processInfo.systemUptime
        pending = pending.filter { $0.value.expires > now }
        if pending.count >= 8, let first = pending.min(by: { $0.value.expires < $1.value.expires }) {
            pending.removeValue(forKey: first.key)
        }
        var result: [String: Any] = [
            "mode": args["mode"] as? String ?? "copy",
            "destination": plan.dest.path, "layout": plan.options.layout.rawValue,
            "count": plan.entries.count, "bytes": plan.totalSize,
            "entries": plan.entries.map { item -> [String: Any] in
                var row: [String: Any] = [
                    "source": item.source.path, "target": item.target?.path ?? "",
                    "bytes": item.size, "kind": item.kind.rawValue, "dateSource": item.dateSource.rawValue
                ]
                row["variant"] = item.variant?.rawValue
                row["note"] = item.note
                return row
            },
            "skipped": plan.skipped.map { ["source": $0.source.path, "reason": $0.skipReason ?? "Skipped"] },
            "writesEnabled": context.allowWrites
        ]
        if !plan.entries.isEmpty {
            let token = UUID().uuidString
            pending[token] = Ticket(owner: ObjectIdentifier(context), expires: now + lifetime,
                                    args: args, snapshot: snapshot)
            result["token"] = token
            result["expiresInSeconds"] = Int(lifetime)
        }
        return result
    }

    func apply(_ context: MCPContext, _ args: [String: Any]) throws -> [String: Any] {
        guard context.allowWrites else { throw MCPError("Organizing files requires --allow-writes.") }
        guard let confirmed = args["confirmed"] as? NSNumber,
              CFGetTypeID(confirmed) == CFBooleanGetTypeID(), confirmed.boolValue else {
            throw MCPError("Get explicit approval of the preview before applying.")
        }
        guard let token = args["token"] as? String, let ticket = pending.removeValue(forKey: token),
              ticket.owner == ObjectIdentifier(context), ticket.expires > ProcessInfo.processInfo.systemUptime else {
            throw MCPError("Unknown, expired or used token. Run organize_preview again.")
        }
        let (plan, snapshot) = try prepare(context, ticket.args)
        guard snapshot == ticket.snapshot, ticket.expires > ProcessInfo.processInfo.systemUptime else {
            throw MCPError("Archive plan expired or changed. Run organize_preview again.")
        }
        let mode: OrganizerMoveMode = ticket.args["mode"] as? String == "move" ? .move : .copy
        let exports = try context.outputFolder()
        let report = exports.appendingPathComponent("organize-\(UUID().uuidString).json")
        guard FileManager.default.isWritableFile(atPath: exports.path) else {
            throw MCPError("The report folder is not writable.")
        }
        try checkNewTarget(report, under: exports)
        let run = OrganizerRunner.execute(plan: plan, mode: mode, reportURL: report)
        // Do not throw away partial results: the caller must know which originals already moved.
        var result: [String: Any] = [
            "mode": mode.rawValue, "destination": plan.dest.path,
            "copied": run.copiedCount, "moved": run.movedCount, "failed": run.failedCount,
            "skipped": run.skippedCount, "bytes": run.totalBytes,
            "reportWritten": run.reportURL != nil,
            "files": run.results.filter { $0.status == .ok }.compactMap { $0.target }.map(context.reference),
            "failures": run.results.filter { $0.status == .failed }.map {
                ["source": $0.source.path, "error": $0.error ?? "Failed"]
            }
        ]
        if let url = run.reportURL { result["report"] = context.reference(url) }
        else { result["warning"] = "Could not write the archive log. Check completed files before retrying." }
        return result
    }

    private func prepare(_ context: MCPContext, _ args: [String: Any]) throws -> (OrganizerPlan, Snapshot) {
        guard let sources = args["sources"] as? [String], (1...Self.maxCount).contains(sources.count),
              let destination = args["destination"] as? String,
              let layout = OrganizerLayout(rawValue: args["layout"] as? String ?? "day"),
              OrganizerMoveMode(rawValue: args["mode"] as? String ?? "copy") != nil else {
            throw MCPError("Expected sources, destination and a supported archive layout/mode.")
        }
        let dest = try context.folder(destination)
        let destID = try Stamp(dest, directory: true)
        let options = OrganizerOptions(
            dest: dest, layout: layout, split: args["split"] as? Bool ?? true,
            splitPhotos: args["splitPhotos"] as? Bool ?? true,
            keepLivePairs: args["keepLivePairs"] as? Bool ?? true,
            includeOthers: false, recursive: args["recursive"] as? Bool ?? true,
            onConflict: .skip, skipSameFile: false)
        let files = try collect(sources, options, context)
        let stamps = try files.map { try Stamp($0) }
        let plan = OrganizerPlanner.plan(sources: files, options: options)
        guard plan.errors.isEmpty, plan.entries.count + plan.skipped.count == files.count else {
            throw MCPError("Some inputs could not be scanned; retry the preview.")
        }
        var targets: [String: String] = [:]
        var used = Set<String>()
        for item in plan.entries {
            guard let target = item.target, item.conflict == .new, used.insert(target.path.lowercased()).inserted else {
                throw MCPError("Conflicting archive names; select separate batches.")
            }
            try checkNewTarget(target, under: dest)
            targets[item.source.path] = target.path
        }
        for (file, before) in zip(files, stamps) {
            guard try Stamp(context.file(file.path)) == before else {
                throw MCPError("A source changed during planning. Run organize_preview again.")
            }
        }
        let snapshot = Snapshot(destination: dest.path, destinationID: destID,
                                sources: Dictionary(uniqueKeysWithValues: zip(files.map(\.path), stamps)),
                                targets: targets)
        return (plan, snapshot)
    }

    // The core planner also accepts directories, but symlinked files must be excluded
    // BEFORE any EXIF reads. Feed it an allow-listed, bounded set of regular files.
    private func collect(_ paths: [String], _ options: OrganizerOptions, _ context: MCPContext) throws -> [URL] {
        var seen = Set<String>()
        var files: [URL] = []
        var folders: [URL] = []
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isPackageKey, .isRegularFileKey]
        func consider(_ url: URL, explicit: Bool) throws {
            guard seen.insert(url.path).inserted else { return }
            if url.path == options.dest.path {
                if explicit { throw MCPError("Use a destination separate from the source.") }
                return
            }
            let values = try url.resourceValues(forKeys: keys)
            guard values.isSymbolicLink != true, values.isPackage != true,
                  !url.lastPathComponent.hasPrefix(".") else { return }
            if values.isDirectory == true {
                if (explicit || options.recursive) && url.lastPathComponent != ExportDirectory.folderName {
                    folders.append(try context.folder(url.path))
                }
            } else if values.isRegularFile == true, OrganizerClassifier.kind(for: url) != .other,
                      !ExportNaming.isExportProduct(url.lastPathComponent) {
                guard files.count < Self.maxCount else {
                    throw MCPError("Organize at most \(Self.maxCount) files at once; choose smaller batches.")
                }
                files.append(try context.file(url.path))
            }
        }
        for path in paths {
            let source: URL
            if let folder = try? context.folder(path) { source = folder }
            else { source = try context.file(path) }
            try consider(source, explicit: true)
        }
        while let folder = folders.popLast() {
            let items = try FileManager.default.contentsOfDirectory(
                at: context.folder(folder.path), includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
            for item in items { try consider(item, explicit: false) }
        }
        return files
    }

    // lstat also catches dangling links that fileExists and resolvingSymlinks can miss.
    private func checkNewTarget(_ target: URL, under root: URL) throws {
        let components = target.pathComponents
        let prefix = root.pathComponents
        guard components.starts(with: prefix), components.count > prefix.count else {
            throw MCPError("Archive target is outside its destination.")
        }
        var path = root
        for (index, part) in components.dropFirst(prefix.count).enumerated() {
            guard part != ".", part != ".." else { throw MCPError("Unsafe target component.") }
            path.appendPathComponent(part)
            var info = stat()
            if lstat(path.path, &info) == 0 {
                guard prefix.count + index < components.count - 1, info.st_mode & S_IFMT == S_IFDIR else {
                    throw MCPError("Target exists or has an unsafe ancestor: \(part)")
                }
            } else if errno != ENOENT {
                throw MCPError("Cannot verify archive target: \(part)")
            }
        }
    }
}
