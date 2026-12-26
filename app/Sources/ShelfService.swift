import AppKit
import QuickLookThumbnailing

/// Die Dateien der Ablage: nur ansehen und öffnen, nie ändern oder löschen.
enum ShelfService {
    static func stat(_ paths: [String]) -> [[String: Any]] {
        paths.map { path in
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &dir) else {
                return ["path": path, "missing": true]
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.uint64Value ?? 0
            return ["path": path, "dir": dir.boolValue, "size": size]
        }
    }

    static func thumbnail(_ path: String, px: Int, _ done: @escaping (CGImage) -> Void) {
        let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path),
                                                   size: CGSize(width: px, height: px), scale: 1, representationTypes: .all)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
            guard let image = rep?.cgImage else { return }
            DispatchQueue.main.async { done(image) }
        }
    }
}
