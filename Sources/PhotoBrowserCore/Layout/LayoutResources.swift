import Foundation

/// SwiftPM and bundled App helpers share the same deployed resource bundle.
enum LayoutResources {
    // App and bundled stdio executable share the same files. Do not use
    // Bundle.module here: its generated fallback traps if a build cache is gone.
    private static let directories: [URL] = {
        let name = "PhotoBrowser_PhotoBrowserCore.bundle"
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let containingDirectory = executable.deletingLastPathComponent()
        let contents = containingDirectory.deletingLastPathComponent()
        let appBundle = Bundle.main.bundleURL
        var roots = [
            containingDirectory,
            contents.appendingPathComponent("Resources", isDirectory: true),
            appBundle,
            appBundle.appendingPathComponent("Contents/Resources", isDirectory: true)
        ]
        if let resources = Bundle.main.resourceURL { roots.insert(resources, at: 0) }
        for bundle in Bundle.allBundles where bundle.bundleURL.pathExtension == "xctest" {
            roots.append(bundle.bundleURL.deletingLastPathComponent())
        }
        return roots.map { $0.appendingPathComponent(name, isDirectory: true) }
    }()

    static func url(name: String, extension suffix: String, subdirectory: String? = nil) -> URL? {
        for root in directories {
            let directory = subdirectory.map { root.appendingPathComponent($0, isDirectory: true) } ?? root
            let url = directory.appendingPathComponent(name).appendingPathExtension(suffix)
            if FileManager.default.isReadableFile(atPath: url.path) { return url }
        }
        return nil
    }

    static var bundle: Bundle? {
        directories.lazy.compactMap { Bundle(url: $0) }.first
    }

}
