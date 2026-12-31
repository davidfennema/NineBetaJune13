import Foundation

/// Only this staging directory is shared. The roll library stays in Nine's sandbox.
struct ShareInbox: Sendable {
    static let group = "group.com.afterimage.camera"
    static let type = "com.ninecamapp.nineroll"
    static let limit = 256 * 1024 * 1024
    let directory: URL

    static func shared() throws -> ShareInbox {
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw Failure.unavailable }
        return ShareInbox(directory: base.appendingPathComponent("Incoming", isDirectory: true))
    }

    enum Failure: LocalizedError {
        case unavailable, invalid, tooLarge
        var errorDescription: String? {
            switch self {
            case .unavailable: return "Nine’s shared inbox is unavailable."
            case .invalid: return "Choose one fully downloaded .nineroll file."
            case .tooLarge: return "This roll is too large to open in Nine."
            }
        }
    }

    // Each writer has a unique file. Publish only after closing it, via a
    // same-directory rename. Never rely on the lifetime of a provider URL.
    func stage(_ source: URL) throws {
        let fm = FileManager.default
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard source.isFileURL, info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size >= 8 else { throw Failure.invalid }
        guard size <= Self.limit else { throw Failure.tooLarge }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard try input.read(upToCount: 8) == Data("bplist00".utf8) else { throw Failure.invalid }
        try input.seek(toOffset: 0)
        var folder = directory
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        let base = directory.appendingPathComponent(UUID().uuidString)
        let temp = base.appendingPathExtension("partial")
        guard fm.createFile(atPath: temp.path, contents: nil,
                            attributes: [.protectionKey: FileProtectionType.complete]) else { throw Failure.unavailable }
        defer { try? fm.removeItem(at: temp) }
        let output = try FileHandle(forWritingTo: temp)
        do {
            var count = 0
            while try autoreleasepool(invoking: { () throws -> Bool in
                guard let chunk = try input.read(upToCount: 512 * 1024), !chunk.isEmpty else { return false }
                count += chunk.count
                guard count <= size else { throw Failure.invalid }
                try output.write(contentsOf: chunk)
                return true
            }) {}
            guard count == size else { throw Failure.invalid }
            try output.close()
        } catch {
            try? output.close()
            throw error
        }
        try fm.moveItem(at: temp, to: base.appendingPathExtension("nineroll"))
    }

    func waiting() throws -> [URL] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return [] }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        return try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)).filter { url in
            guard UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                  let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true,
                  info.isSymbolicLink != true else { return false }
            if url.pathExtension == "partial", let modified = info.contentModificationDate,
               modified.timeIntervalSinceNow < -86400 { try? fm.removeItem(at: url) }
            return url.pathExtension == "nineroll"
        }
    }
}
