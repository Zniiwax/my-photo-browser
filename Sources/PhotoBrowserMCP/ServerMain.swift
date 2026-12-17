import Foundation
import CoreFoundation
import PhotoBrowserCore

struct MCPError: Error, LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct MCPTool {
    let name: String
    let description: String
    let properties: [String: Any]
    let required: [String]
    let readOnly: Bool
    let run: (MCPContext, [String: Any]) async throws -> [String: Any]

    var schema: [String: Any] {
        let destructive = name == "organize_apply"
        return ["name": name, "description": description,
                "inputSchema": ["type": "object", "properties": properties,
                                "required": required, "additionalProperties": false],
                "annotations": ["readOnlyHint": readOnly, "destructiveHint": destructive,
                                "openWorldHint": false]]
    }

    private func matches(_ value: Any, schema: [String: Any]) -> Bool {
        switch schema["type"] as? String {
        case "string": if !(value is String) { return false }
        case "boolean":
            guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return false }
        case "number", "integer":
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
            let v = n.doubleValue
            guard v.isFinite, schema["type"] as? String != "integer" || v.rounded() == v else { return false }
            if let minimum = schema["minimum"] as? NSNumber, v < minimum.doubleValue { return false }
            if let maximum = schema["maximum"] as? NSNumber, v > maximum.doubleValue { return false }
        case "array":
            guard let values = value as? [Any] else { return false }
            if let min = schema["minItems"] as? Int, values.count < min { return false }
            if let max = schema["maxItems"] as? Int, values.count > max { return false }
            if let member = schema["items"] as? [String: Any],
               !values.allSatisfy({ matches($0, schema: member) }) { return false }
        case "object": if !(value is [String: Any]) { return false }
        default: break
        }
        if let options = schema["enum"] as? [AnyHashable],
           let entry = value as? AnyHashable, !options.contains(entry) { return false }
        return true
    }

    func validate(_ args: [String: Any]) throws {
        for key in args.keys where properties[key] == nil {
            throw MCPError("Unknown argument: \(key)")
        }
        for key in required where args[key] == nil {
            throw MCPError("Missing argument: \(key)")
        }
        for (key, value) in args {
            if let spec = properties[key] as? [String: Any], !matches(value, schema: spec) {
                throw MCPError("Invalid value for \(key)")
            }
        }
    }
}

final class MCPContext {
    private(set) var roots: [URL] = []
    private(set) var unavailableWorkspaceRoots = 0
    let allowWrites: Bool
    let sharesAppCatalog: Bool
    private let explicitRoots: [URL]?
    private let workspacePaths: () -> [String]
    private let exportOverride: URL?
    private let catalogURL: URL
    private var readingCatalog: MediaCatalog?
    private var writingCatalog: MediaCatalog?

    var usesAppWorkspace: Bool { explicitRoots == nil }

    init(arguments: [String], workspacePaths: @escaping () -> [String] = MCPContext.persistedWorkspacePaths) throws {
        var roots: [URL] = []
        var exports: URL?
        var catalog: URL?
        var writes = false
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--allow-writes" { writes = true; index += 1; continue }
            guard ["--root", "--exports", "--catalog"].contains(argument),
                  arguments.indices.contains(index + 1) else {
                throw MCPError("Unknown or incomplete option: \(argument)")
            }
            let raw = arguments[index + 1]
            guard Self.isAbsolutePath(raw) else { throw MCPError("\(argument) requires an absolute path.") }
            let url = Self.canonical(URL(fileURLWithPath: raw))
            if argument == "--root" { roots.append(url) }
            else if argument == "--exports" { exports = url }
            else { catalog = url }
            index += 2
        }
        for root in roots {
            guard root.path != "/", (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                throw MCPError("--root must be an existing directory other than /.") }
        }
        self.explicitRoots = roots.isEmpty ? nil : roots
        self.workspacePaths = workspacePaths
        self.allowWrites = writes
        let appCatalog = try MediaCatalog.defaultURL()
        self.catalogURL = catalog ?? appCatalog
        self.sharesAppCatalog = Self.canonical(catalogURL).path == Self.canonical(appCatalog).path
        self.exportOverride = exports
        guard exports?.path != "/" else { throw MCPError("--exports may not be /.") }
        refreshRoots()
    }

    private static func persistedWorkspacePaths() -> [String] {
        let domain = "local.photobrowser.app"
        return UserDefaults.standard.persistentDomain(forName: domain)?["workspaceRootPaths"] as? [String] ?? []
    }

    private static func canonical(_ url: URL) -> URL {
        MediaPath.canonical(url.standardizedFileURL.resolvingSymlinksInPath())
    }

    private static func isAbsolutePath(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("\0") && path.utf8.count <= 4096
    }

    /// Take one authorization snapshot per call. Detached volumes are not searched; newly
    /// added or removed folders follow the App's saved sidebar, not catalog history.
    func refreshRoots() {
        let candidates: [String] = explicitRoots?.map(\.path) ?? workspacePaths()
        var seen = Set<String>()
        unavailableWorkspaceRoots = 0
        roots = candidates.compactMap { path in
            guard Self.isAbsolutePath(path) else {
                if usesAppWorkspace { unavailableWorkspaceRoots += 1 }
                return nil
            }
            let original = MediaPath.canonical(URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL)
            let current = Self.canonical(original)
            guard current.path == original.path, current.path != "/",
                  (!usesAppWorkspace || Self.isWorkspaceVolumeAccessible(current)),
                  (try? current.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  FileManager.default.isReadableFile(atPath: current.path)
            else {
                if usesAppWorkspace { unavailableWorkspaceRoots += 1 }
                return nil
            }
            return seen.insert(current.path).inserted ? current : nil
        }
    }

    private static func isWorkspaceVolumeAccessible(_ folder: URL) -> Bool {
        let path = folder.pathComponents
        guard path.count > 1, path[1] == "Volumes" else { return true }
        guard path.count > 2 else { return false }
        let mount = URL(fileURLWithPath: "/Volumes", isDirectory: true)
            .appendingPathComponent(path[2], isDirectory: true)
        return (try? mount.resourceValues(forKeys: [.isVolumeKey]).isVolume) == true
    }

    private func checked(_ raw: String, directory: Bool) throws -> URL {
        guard Self.isAbsolutePath(raw) else {
            throw MCPError("Provide an absolute local path.")
        }
        let url = Self.canonical(URL(fileURLWithPath: raw))
        guard roots.contains(where: { WorkspaceFiltering.isUnder(url.path, $0.path) }) else {
            if roots.isEmpty && usesAppWorkspace {
                throw MCPError("No accessible PhotoBrowser workspace folders. Add a folder in PhotoBrowser or reconnect the drive.")
            }
            throw MCPError("Path is outside the authorized roots or the drive is disconnected.")
        }
        let original = MediaPath.canonical(URL(fileURLWithPath: raw).standardizedFileURL)
        guard original.path == url.path else { throw MCPError("Symbolic link paths are not accepted.") }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true, (directory ? values.isDirectory : values.isRegularFile) == true else {
            throw MCPError(directory ? "Not a directory." : "Not a regular file.")
        }
        return url
    }

    func folder(_ raw: String) throws -> URL { try checked(raw, directory: true) }
    func file(_ raw: String) throws -> URL { try checked(raw, directory: false) }

    func outputFolder() throws -> URL {
        let exportURL = exportOverride ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/PhotoBrowserMCP/Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: exportURL, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let resolved = Self.canonical(exportURL)
        guard resolved.path == MediaPath.canonical(exportURL.path),
              resolved.path != "/", (try? resolved.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            throw MCPError("The export directory changed; refusing to write.")
        }
        return resolved
    }

    func reference(_ url: URL) -> [String: Any] {
        ["path": url.path, "uri": url.absoluteString]
    }

    func catalog(write: Bool = false) throws -> MediaCatalog? {
        if write {
            guard allowWrites else { throw MCPError("Catalog writes are disabled at launch.") }
            if let c = writingCatalog { return c }
            let c = try MediaCatalog(url: catalogURL)
            writingCatalog = c
            return c
        }
        if let c = writingCatalog ?? readingCatalog { return c }
        guard FileManager.default.fileExists(atPath: catalogURL.path) else { return nil }
        let c = try MediaCatalog(url: catalogURL, readOnly: true)
        readingCatalog = c
        return c
    }
}

@main
struct MCPServer {
    static func main() async {
        if CommandLine.arguments.contains("--help") {
            print("photobrowser-mcp [--root /absolute/media/folder ...] [--exports /output] [--catalog /catalog.sqlite] [--allow-writes]")
            return
        }
        let context: MCPContext
        do {
            context = try MCPContext(arguments: Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data(("PhotoBrowser MCP: " + error.localizedDescription + "\n").utf8))
            exit(2)
        }

        let allTools = MCPContext.catalogTools() + MCPContext.layoutTools() + MCPContext.organizationTools()
        let tools = Dictionary(uniqueKeysWithValues: allTools.map { ($0.name, $0) })
        let latest = "2025-11-25"
        let versions: Set<String> = [latest, "2025-06-18", "2025-03-26", "2024-11-05"]
        var version = latest
        var initialized = false
        var ready = false

        while let line = readLine() {
            if line.isEmpty { continue }
            guard line.utf8.count <= 1_048_576,
                  let bytes = line.data(using: .utf8),
                  let request = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] else {
                failure(NSNull(), -32700, "Invalid JSON-RPC request.")
                continue
            }
            let id = request["id"]
            guard request["jsonrpc"] as? String == "2.0", let method = request["method"] as? String else {
                failure(id ?? NSNull(), -32600, "Invalid JSON-RPC request.")
                continue
            }
            if method == "notifications/initialized", id == nil, initialized { ready = true; continue }
            guard let id else { continue } // Notifications do not have responses.
            guard id is String || (id is NSNumber && CFGetTypeID(id as! NSNumber) != CFBooleanGetTypeID()) else {
                failure(NSNull(), -32600, "Request ID must be a string or number.")
                continue
            }
            let params = request["params"] as? [String: Any]
            switch method {
            case "initialize":
                guard !initialized, let preferred = params?["protocolVersion"] as? String else {
                    failure(id, -32602, "Missing protocol version or session already initialized.")
                    continue
                }
                version = versions.contains(preferred) ? preferred : latest
                initialized = true
                send(id, result: ["protocolVersion": version,
                                  "capabilities": ["tools": ["listChanged": false]],
                                  "serverInfo": ["name": "photobrowser-mcp", "version": "0.1.0"],
                                  "instructions": "Without --root, only PhotoBrowser's saved workspace folders that are currently accessible are searched. Layouts go to the configured output folder. Open returned file URIs locally on the Mac. Organizer apply and catalog writes require opt-in plus explicit confirmation. No AirDrop, Adopt, or AI editing."])
            case "ping":
                send(id, result: [:])
            case "tools/list":
                guard ready else { failure(id, -32002, "Initialize the MCP session first."); continue }
                send(id, result: ["tools": allTools.map(\.schema)])
            case "tools/call":
                guard ready else { failure(id, -32002, "Initialize the MCP session first."); continue }
                guard let name = params?["name"] as? String, let tool = tools[name] else {
                    failure(id, -32602, "Unknown tool."); continue
                }
                let supplied = params?["arguments"]
                guard supplied == nil || supplied is [String: Any] else {
                    failure(id, -32602, "Tool arguments must be a JSON object."); continue
                }
                let arguments = supplied as? [String: Any] ?? [:]
                do {
                    try tool.validate(arguments)
                    context.refreshRoots()
                    let output = try await tool.run(context, arguments)
                    let data = try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .withoutEscapingSlashes])
                    let payload = String(decoding: data, as: UTF8.self)
                    var result: [String: Any] = ["content": [["type": "text", "text": payload]], "isError": false]
                    if version == latest || version == "2025-06-18" { result["structuredContent"] = output }
                    send(id, result: result)
                } catch {
                    send(id, result: ["content": [["type": "text", "text": error.localizedDescription]], "isError": true])
                }
            default:
                failure(id, -32601, "Method not found.")
            }
        }
    }

    static func send(_ id: Any, result: [String: Any]) {
        write(["jsonrpc": "2.0", "id": id, "result": result])
    }
    static func failure(_ id: Any, _ code: Int, _ message: String) {
        write(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }
    static func write(_ value: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]) else { return }
        data.append(10)
        FileHandle.standardOutput.write(data)
    }
}
