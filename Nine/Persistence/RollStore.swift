import Foundation
import UIKit
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

struct RollLoadResult {
    let rolls: [Roll]
    let unavailableRollCount: Int
    let repairedRollCount: Int
}

enum ResumeRollCache {
    private static let key = "nine.resumeRollState"
    private static let legacyKey = "afterimage.resumeRollState"

    static func load(defaults: UserDefaults = .standard) -> ResumeRollState? {
        migrateLegacyStateIfNeeded(defaults: defaults)
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder.nine.decode(ResumeRollState.self, from: data)
    }

    static func save(_ state: ResumeRollState?, defaults: UserDefaults = .standard) {
        if let state,
           let data = try? JSONEncoder.nine.encode(state) {
            defaults.set(data, forKey: key)
            defaults.removeObject(forKey: legacyKey)
        } else {
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: legacyKey)
        }
    }

    static func clear(defaults: UserDefaults = .standard) {
        save(nil, defaults: defaults)
    }

    private static func migrateLegacyStateIfNeeded(defaults: UserDefaults) {
        guard defaults.data(forKey: key) == nil,
              let legacyData = defaults.data(forKey: legacyKey) else {
            return
        }

        defaults.set(legacyData, forKey: key)
        defaults.removeObject(forKey: legacyKey)
    }
}

actor RollStore {
    private let fileManager: FileManager
    private let directoryURL: URL
    private let legacyDirectoryURL: URL?
    private let shouldUpdateResumeCache: Bool
    private let resumeDefaults: UserDefaults
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var didMigrateLegacyStorage = false

    init(fileManager: FileManager = .default, directoryURL: URL? = nil, shouldUpdateResumeCache: Bool = true,
         resumeDefaults: UserDefaults = .standard) {
        self.fileManager = fileManager
        self.shouldUpdateResumeCache = shouldUpdateResumeCache
        self.resumeDefaults = resumeDefaults
        if let directoryURL {
            self.directoryURL = directoryURL
            legacyDirectoryURL = nil
        } else {
            let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.directoryURL = applicationSupport
                .appendingPathComponent("Nine", isDirectory: true)
                .appendingPathComponent("Rolls", isDirectory: true)
            let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            legacyDirectoryURL = documents.appendingPathComponent("Rolls", isDirectory: true)
        }
        print("[Nine] RollStore initialized · \(self.directoryURL.path)")

        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    func loadRolls() throws -> RollLoadResult {
        try createDirectoryIfNeeded()
        try migrateLegacyStorageIfNeeded()

        let entries = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        print("[Nine] RollStore scanning · entries: \(entries.count)")
        var rolls: [Roll] = []
        var restoredIDs = Set<UUID>()
        var unavailableCount = 0
        var repairedCount = 0

        for entry in entries {
            guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  fileManager.fileExists(atPath: manifestURL(in: entry).path) else { continue }
            do {
                let restoration = try restoreRoll(from: entry)
                if restoration.wasRepaired {
                    repairedCount += 1
                    try save(restoration.roll)
                }
                rolls.append(restoration.roll)
                restoredIDs.insert(restoration.roll.id)
            } catch {
                unavailableCount += 1
            }
        }

        // Earlier versions stored each roll as one top-level JSON file.
        for entry in entries where entry.pathExtension == "json" {
            do {
                let data = try Data(contentsOf: entry)
                var roll = try decoder.decode(Roll.self, from: data)
                guard !restoredIDs.contains(roll.id) else { continue }
                if roll.phase == .complete, roll.gridImage == nil {
                    roll.gridImage = GridRenderer.render(images: roll.blendedImages)
                    repairedCount += 1
                }
                try save(roll)
                rolls.append(roll)
                restoredIDs.insert(roll.id)
            } catch {
                unavailableCount += 1
            }
        }

        let sortedRolls = rolls.sorted { $0.updatedAt > $1.updatedAt }
        print("[Nine] RollStore scan completed · rolls: \(sortedRolls.count) · active: \(sortedRolls.contains { $0.requiresCaptureInput }) · completed: \(sortedRolls.filter { $0.phase == .complete }.count)")

        return RollLoadResult(
            rolls: sortedRolls,
            unavailableRollCount: unavailableCount,
            repairedRollCount: repairedCount
        )
    }

    func save(_ roll: Roll) throws {
        // Never remove source exposures for an incomplete completed result,
        // including a damaged legacy archive being migrated.
        guard roll.phase != .complete || roll.blendedImages.count == Roll.frameCount else {
            throw RollError.storedRollDamaged
        }
        try createDirectoryIfNeeded()
        try migrateLegacyStorageIfNeeded()
        let rollDirectory = directoryURL.appendingPathComponent(roll.id.uuidString, isDirectory: true)
        try createRollDirectories(in: rollDirectory)

        let storesCapturedSources = roll.phase != .complete
        let first = storesCapturedSources
            ? try persistCapturedFrames(roll.firstPassImages, folder: "first", in: rollDirectory)
            : []
        let second = storesCapturedSources
            ? try persistCapturedFrames(roll.secondPassImages, folder: "second", in: rollDirectory)
            : []
        let blendedPaths = try persistDevelopedFrames(roll.blendedImages, in: rollDirectory)
        let gridPath = try persistGridImage(roll.gridImage, in: rollDirectory)
        let manifest = RollManifest(
            id: roll.id,
            createdAt: roll.createdAt,
            updatedAt: roll.updatedAt,
            mode: roll.mode,
            title: roll.title,
            phase: roll.phase,
            currentFrameIndex: roll.capturedFrameCount,
            firstPassFrames: first,
            secondPassFrames: second,
            blendedFramePaths: blendedPaths,
            gridPath: gridPath,
            isSavedFirstPassRoll: roll.isSavedFirstPassRoll,
            isSharedRoll: roll.isSharedRoll,
            importFingerprint: roll.importFingerprint,
            receivedFirstPass: roll.receivedFirstPass
        )
        let data = try encoder.encode(manifest)
        try data.write(to: manifestURL(in: rollDirectory), options: .atomic)
        if roll.phase == .complete {
            try removeCapturedFrameDirectories(in: rollDirectory)
        }
        guard shouldUpdateResumeCache else { return }
        if let state = ResumeRollState(roll: roll) {
            ResumeRollCache.save(state, defaults: resumeDefaults)
        } else if ResumeRollCache.load(defaults: resumeDefaults)?.rollID == roll.id {
            ResumeRollCache.clear(defaults: resumeDefaults)
        }
    }

    func resumeToken() -> ResumeRollState? {
        shouldUpdateResumeCache ? ResumeRollCache.load(defaults: resumeDefaults) : nil
    }

    func clearResumeToken() {
        if shouldUpdateResumeCache { ResumeRollCache.clear(defaults: resumeDefaults) }
    }

    func loadRoll(id: UUID) throws -> Roll? {
        try createDirectoryIfNeeded()
        try migrateLegacyStorageIfNeeded()
        let rollDirectory = directoryURL.appendingPathComponent(id.uuidString, isDirectory: true)
        if fileManager.fileExists(atPath: manifestURL(in: rollDirectory).path) {
            return try restoreRoll(from: rollDirectory).roll
        }

        let legacyURL = directoryURL.appendingPathComponent(id.uuidString).appendingPathExtension("json")
        guard fileManager.fileExists(atPath: legacyURL.path) else { return nil }
        let data = try Data(contentsOf: legacyURL)
        return try decoder.decode(Roll.self, from: data)
    }

    func discard(_ roll: Roll) throws {
        try discardRoll(id: roll.id)
    }

    func discardRoll(id: UUID) throws {
        try migrateLegacyStorageIfNeeded()
        let rollDirectory = directoryURL.appendingPathComponent(id.uuidString, isDirectory: true)
        if fileManager.fileExists(atPath: rollDirectory.path) {
            try fileManager.removeItem(at: rollDirectory)
        }

        let legacyURL = directoryURL.appendingPathComponent(id.uuidString).appendingPathExtension("json")
        if fileManager.fileExists(atPath: legacyURL.path) {
            try fileManager.removeItem(at: legacyURL)
        }
        if shouldUpdateResumeCache, ResumeRollCache.load(defaults: resumeDefaults)?.rollID == id {
            ResumeRollCache.clear(defaults: resumeDefaults)
        }
    }

    private func restoreRoll(from rollDirectory: URL) throws -> (roll: Roll, wasRepaired: Bool) {
        let data = try Data(contentsOf: manifestURL(in: rollDirectory))
        let manifest = try decoder.decode(RollManifest.self, from: data)
        let blended = restoreDevelopedFrames(in: rollDirectory)
        // Completed archives no longer have source exposures. A missing output
        // is damage, not evidence that this is a new first pass. Do not move or
        // rewrite any of the remaining files in this case.
        guard manifest.phase != .complete || blended.count == Roll.frameCount else {
            throw RollError.storedRollDamaged
        }
        let first = try restoreCapturedFrames(
            from: "first",
            references: manifest.firstPassFrames,
            in: rollDirectory
        )
        let second = first.count == Roll.frameCount
            ? try restoreCapturedFrames(from: "second", references: manifest.secondPassFrames, in: rollDirectory)
            : []
        let movedOrphanedFirst = try quarantineFiles(after: first.count, in: "first", under: rollDirectory)
        let movedOrphanedSecond = try quarantineFiles(after: second.count, in: "second", under: rollDirectory)
        let movedOrphanedBlended = try quarantineFiles(after: blended.count, in: "blended", under: rollDirectory)

        let safePhase: RollPhase
        if blended.count == Roll.frameCount {
            safePhase = .complete
        } else if first.count < Roll.frameCount {
            safePhase = .firstPass
        } else if manifest.phase == .awaitingSecondPass, second.isEmpty {
            safePhase = .awaitingSecondPass
        } else if second.count < Roll.frameCount {
            safePhase = .secondPass
        } else {
            safePhase = .developing
        }

        let savedGridImage = safePhase == .complete ? restoreGridImage(in: rollDirectory) : nil
        let gridImage = safePhase == .complete
            ? savedGridImage ?? GridRenderer.render(images: blended)
            : nil
        let roll = Roll(
            id: manifest.id,
            createdAt: manifest.createdAt,
            updatedAt: manifest.updatedAt,
            mode: manifest.mode,
            title: manifest.title,
            phase: safePhase,
            firstPassImages: first,
            secondPassImages: second,
            blendedImages: safePhase == .complete ? blended : [],
            gridImage: gridImage,
            isSavedFirstPassRoll: safePhase == .complete ? false : manifest.isSavedFirstPassRoll,
            isSharedRoll: manifest.isSharedRoll,
            importFingerprint: manifest.importFingerprint,
            receivedFirstPass: manifest.receivedFirstPass
        )
        let expectedFrameIndex = roll.capturedFrameCount
        let wasRepaired = manifest.phase != safePhase
            || manifest.currentFrameIndex != expectedFrameIndex
            || manifest.firstPassFrames.count != first.count
            || manifest.secondPassFrames.count != second.count
            || manifest.blendedFramePaths.count != roll.blendedImages.count
            || movedOrphanedFirst
            || movedOrphanedSecond
            || movedOrphanedBlended
            || (safePhase == .complete && savedGridImage == nil && gridImage != nil)
        return (roll, wasRepaired)
    }

    private func persistCapturedFrames(
        _ frames: [CapturedFrame],
        folder: String,
        in rollDirectory: URL
    ) throws -> [RollManifest.FrameReference] {
        try frames.prefix(Roll.frameCount).enumerated().map { index, frame in
            let relativePath = "\(folder)/\(filename(for: index))"
            try frame.imageData.write(
                to: rollDirectory.appendingPathComponent(relativePath),
                options: .atomic
            )
            return RollManifest.FrameReference(
                id: frame.id,
                relativePath: relativePath,
                timestamp: frame.timestamp,
                metadata: frame.metadata
            )
        }
    }

    private func persistDevelopedFrames(_ images: [UIImage], in rollDirectory: URL) throws -> [String] {
        try images.prefix(Roll.frameCount).enumerated().map { index, image in
            let relativePath = "blended/\(filename(for: index))"
            guard let data = GridRenderer.squareImage(image).jpegData(compressionQuality: 0.96) else {
                throw RollError.imageEncodingFailed
            }
            try data.write(to: rollDirectory.appendingPathComponent(relativePath), options: .atomic)
            return relativePath
        }
    }

    private func persistGridImage(_ image: UIImage?, in rollDirectory: URL) throws -> String? {
        guard let image,
              let data = GridRenderer.squareImage(image).jpegData(compressionQuality: 0.96) else {
            return nil
        }
        let relativePath = "grid.jpg"
        try data.write(to: rollDirectory.appendingPathComponent(relativePath), options: .atomic)
        return relativePath
    }

    private func restoreCapturedFrames(
        from folder: String,
        references: [RollManifest.FrameReference],
        in rollDirectory: URL
    ) throws -> [CapturedFrame] {
        var referencesByPath: [String: RollManifest.FrameReference] = [:]
        for reference in references {
            guard referencesByPath.updateValue(reference, forKey: reference.relativePath) == nil else {
                throw RollError.storedRollDamaged
            }
        }
        var frames: [CapturedFrame] = []
        for index in 0..<Roll.frameCount {
            let relativePath = "\(folder)/\(filename(for: index))"
            let url = rollDirectory.appendingPathComponent(relativePath)
            guard fileManager.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url),
                  UIImage(data: data) != nil else { break }
            let reference = referencesByPath[relativePath]
            frames.append(CapturedFrame(
                id: reference?.id ?? UUID(),
                imageData: data,
                timestamp: reference?.timestamp ?? modificationDate(for: url),
                metadata: reference?.metadata
            ))
        }
        return frames
    }

    private func restoreDevelopedFrames(in rollDirectory: URL) -> [UIImage] {
        var images: [UIImage] = []
        for index in 0..<Roll.frameCount {
            guard let image = UIImage(
                contentsOfFile: rollDirectory.appendingPathComponent("blended/\(filename(for: index))").path
            ) else { break }
            images.append(image)
        }
        return images
    }

    private func restoreGridImage(in rollDirectory: URL) -> UIImage? {
        UIImage(contentsOfFile: rollDirectory.appendingPathComponent("grid.jpg").path)
    }

    private func quarantineFiles(after validCount: Int, in folder: String, under rollDirectory: URL) throws -> Bool {
        var movedFile = false
        let orphanedDirectory = rollDirectory.appendingPathComponent("orphaned", isDirectory: true)
        for index in validCount..<Roll.frameCount {
            let source = rollDirectory.appendingPathComponent("\(folder)/\(filename(for: index))")
            guard fileManager.fileExists(atPath: source.path) else { continue }
            try fileManager.createDirectory(at: orphanedDirectory, withIntermediateDirectories: true)
            let destination = orphanedDirectory.appendingPathComponent(
                "\(folder)-\(filename(for: index).replacingOccurrences(of: ".jpg", with: ""))-\(UUID().uuidString).jpg"
            )
            try fileManager.moveItem(at: source, to: destination)
            movedFile = true
        }
        return movedFile
    }

    private func modificationDate(for url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
    }

    private func createDirectoryIfNeeded() throws {
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    private func createRollDirectories(in rollDirectory: URL) throws {
        try fileManager.createDirectory(at: rollDirectory, withIntermediateDirectories: true)
        for folder in ["first", "second", "blended"] {
            try fileManager.createDirectory(
                at: rollDirectory.appendingPathComponent(folder, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
    }

    private func removeCapturedFrameDirectories(in rollDirectory: URL) throws {
        for folder in ["first", "second"] {
            let url = rollDirectory.appendingPathComponent(folder, isDirectory: true)
            if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private func migrateLegacyStorageIfNeeded() throws {
        guard !didMigrateLegacyStorage else { return }
        guard let legacyDirectoryURL,
              legacyDirectoryURL.standardizedFileURL != directoryURL.standardizedFileURL,
              fileManager.fileExists(atPath: legacyDirectoryURL.path) else {
            didMigrateLegacyStorage = true
            return
        }

        try createDirectoryIfNeeded()
        let entries = try fileManager.contentsOfDirectory(
            at: legacyDirectoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        for entry in entries where isMigratableLegacyRollEntry(entry) {
            let destination = directoryURL.appendingPathComponent(entry.lastPathComponent, isDirectory: entry.hasDirectoryPath)
            guard !fileManager.fileExists(atPath: destination.path) else { continue }
            try fileManager.copyItem(at: entry, to: destination)
            try fileManager.removeItem(at: entry)
        }
        didMigrateLegacyStorage = true
    }

    private func isMigratableLegacyRollEntry(_ entry: URL) -> Bool {
        if entry.pathExtension == "json" { return true }
        guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            return false
        }
        return fileManager.fileExists(atPath: manifestURL(in: entry).path)
    }

    private func manifestURL(in rollDirectory: URL) -> URL {
        rollDirectory.appendingPathComponent("roll.json")
    }

    private func filename(for index: Int) -> String {
        String(format: "%03d.jpg", index + 1)
    }
}

private extension JSONEncoder {
    static var nine: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var nine: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

// Portable exchange format, separate from private on-device manifests. Never
// encode Roll directly: it contains capture dates and camera metadata.
struct NineRollDocument: Codable {
    let format: String
    let version: Int
    let kind: Kind
    let rollID: UUID
    let title: String
    let mode: String
    let images: [Data]

    enum Kind: String, Codable { case firstPass, completed }
}

struct NineRollShareItem: Identifiable {
    let id = UUID()
    let url: URL
    let rollID: UUID
    let kind: NineRollDocument.Kind
}

enum NineRollFileError: LocalizedError {
    case invalid, unsupportedVersion, tooLarge, unavailable, unreadable

    var errorDescription: String? {
        switch self {
        case .invalid: return "This file is not a complete, valid Nine roll. Your existing rolls have not been changed."
        case .unsupportedVersion: return "This roll was made with a newer version of Nine. Update Nine and try again."
        case .tooLarge: return "This roll is too large to open safely on this device."
        case .unavailable: return "Share a completed first pass or a fully developed roll."
        case .unreadable: return "Nine couldn’t read the attachment. Wait for it to download, then choose Share → Save to Files. In Nine, tap “Or Import Shared Roll” and select the saved file."
        }
    }
}

extension UTType {
    static let nineRoll = UTType(exportedAs: "com.ninecamapp.nineroll", conformingTo: .data)
}

// Serial background worker keeps file coordination and image encoding off the UI.
actor NineRollTransfer {
    static let shared = NineRollTransfer()
    static let maximumFileBytes = 256 * 1024 * 1024
    private static let maximumImageBytes = 24 * 1024 * 1024
    private let exportDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("NineRollSharing", isDirectory: true)

    func export(_ roll: Roll) throws -> NineRollShareItem {
        let kind: NineRollDocument.Kind
        let images: [Data]
        if roll.phase == .awaitingSecondPass,
           roll.firstPassImages.count == Roll.frameCount, roll.secondPassImages.isEmpty {
            kind = .firstPass
            images = try roll.firstPassImages.map { frame in
                try autoreleasepool { try Self.cleanJPEG(frame.imageData) }
            }
        } else if roll.canShareCompletedRoll, roll.blendedImages.count == Roll.frameCount {
            kind = .completed
            images = try roll.blendedImages.map { image in
                try autoreleasepool {
                    guard let cg = image.cgImage else { throw NineRollFileError.invalid }
                    return try Self.encodeJPEG(cg)
                }
            }
        } else {
            throw NineRollFileError.unavailable
        }
        let document = NineRollDocument(format: "Nine Camera Roll", version: 1,
                                       kind: kind, rollID: roll.id,
                                       title: Self.safeTitle(roll.title), mode: roll.mode.rawValue,
                                       images: images)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(document)
        guard data.count <= Self.maximumFileBytes else { throw NineRollFileError.tooLarge }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        // Old interrupted share sessions are expendable. Never touch roll storage.
        let oldFiles = (try? FileManager.default.contentsOfDirectory(at: exportDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in oldFiles {
            let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let date, date < Date().addingTimeInterval(-86_400) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let session = exportDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        // Use a fixed filename; never turn an untrusted/user-entered title into a path.
        let url = session.appendingPathComponent(kind == .firstPass ? "First-Pass.nineroll" : "Completed-Roll.nineroll")
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            try? FileManager.default.removeItem(at: session)
            throw error
        }
        return NineRollShareItem(url: url, rollID: roll.id, kind: kind)
    }

    func removeExport(_ item: NineRollShareItem) {
        guard item.url.deletingLastPathComponent().deletingLastPathComponent() == exportDirectory else { return }
        try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent())
    }

    // The provider owns the temporary file only until its callback returns.
    // Read bounded bytes there, then validate and decode on the transfer actor.
    nonisolated static func loadDrop(_ provider: NSItemProvider,
                                    completion: @escaping (Result<Data, Error>) -> Void) {
        provider.loadFileRepresentation(forTypeIdentifier: "com.ninecamapp.nineroll") { url, _ in
            guard let url else {
                completion(.failure(NineRollFileError.unreadable))
                return
            }
            completion(Result { try readBytes(url) })
        }
    }

    func readDrop(_ bytes: Data) throws -> Roll {
        try Self.decode(bytes)
    }

    static func isInboxCopy(_ url: URL, documents: URL = .documentsDirectory) -> Bool {
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true)
        return url.isFileURL && url.pathExtension.lowercased() == "nineroll"
            && url.deletingLastPathComponent().resolvingSymlinksInPath().path == inbox.resolvingSymlinksInPath().path
    }

    func read(_ url: URL) throws -> Roll {
        guard url.isFileURL, url.pathExtension.lowercased() == "nineroll" else {
            throw NineRollFileError.invalid
        }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        // Files we created in our own temporary directory have no provider to
        // coordinate with. External Files/Mail/AirDrop URLs are coordinated.
        let localPath = url.resolvingSymlinksInPath().path
        let temporaryPath = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/"
        if localPath.hasPrefix(temporaryPath) || Self.isInboxCopy(url) {
            return try Self.decode(Self.readBytes(url))
        }
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readableURL in
            result = Result { try Self.readBytes(readableURL) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw NineRollFileError.invalid }
        return try Self.decode(result.get())
    }

    private static func readBytes(_ url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw NineRollFileError.invalid }
        guard let size = values.fileSize, size > 0 else { throw NineRollFileError.unreadable }
        guard size <= maximumFileBytes else {
            throw NineRollFileError.tooLarge
        }
        // Bounded read protects against files growing after the size check.
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            guard data.count + chunk.count <= maximumFileBytes else { throw NineRollFileError.tooLarge }
            data.append(chunk)
        }
        guard data.count == size else { throw NineRollFileError.unreadable }
        return data
    }

    static func decode(_ data: Data) throws -> Roll {
        guard data.count <= maximumFileBytes else { throw NineRollFileError.tooLarge }
        let document: NineRollDocument
        do { document = try PropertyListDecoder().decode(NineRollDocument.self, from: data) }
        catch { throw NineRollFileError.invalid }
        guard document.format == "Nine Camera Roll" else { throw NineRollFileError.invalid }
        guard document.version == 1 else { throw NineRollFileError.unsupportedVersion }
        guard document.images.count == Roll.frameCount,
              let mode = RollMode.allCases.first(where: { $0.rawValue == document.mode }),
              document.title.utf8.count <= 1024 else { throw NineRollFileError.invalid }
        // Inspect every image before decoding any pixels. No paths, archives,
        // scripts, URLs, or per-frame metadata are accepted by this format.
        for bytes in document.images { _ = try imageSource(bytes) }
        var digest = SHA256()
        digest.update(data: Data((document.rollID.uuidString + document.kind.rawValue).utf8))
        for bytes in document.images { digest.update(data: bytes) }
        var roll = Roll(mode: mode, title: safeTitle(document.title))
        roll.isSharedRoll = true
        roll.importFingerprint = digest.finalize().map { String(format: "%02x", $0) }.joined()
        let cleaned = try document.images.map { bytes in
            try autoreleasepool { try cleanJPEG(bytes) }
        }
        switch document.kind {
        case .firstPass:
            roll.receivedFirstPass = true
            roll.firstPassImages = cleaned.map { CapturedFrame(imageData: $0) }
            roll.phase = .awaitingSecondPass
            roll.isSavedFirstPassRoll = true
        case .completed:
            roll.blendedImages = try cleaned.map {
                guard let image = UIImage(data: $0) else { throw NineRollFileError.invalid }
                return image
            }
            guard let grid = GridRenderer.render(images: roll.blendedImages) else { throw NineRollFileError.invalid }
            roll.gridImage = grid
            roll.phase = .complete
        }
        return roll
    }

    private static func imageSource(_ data: Data) throws -> CGImageSource {
        guard !data.isEmpty, data.count <= maximumImageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width == height,
              width <= 6000, height <= 6000, width * height <= 25_000_000,
              (properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1 else {
            throw NineRollFileError.invalid
        }
        return source
    }

    private static func cleanJPEG(_ data: Data) throws -> Data {
        let source = try imageSource(data)
        guard let cg = CGImageSourceCreateImageAtIndex(source, 0, nil),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw NineRollFileError.invalid }
        return try encodeJPEG(cg)
    }

    private static func encodeJPEG(_ image: CGImage) throws -> Data {
        guard image.width == image.height, image.width > 0, image.width <= 6000,
              image.width * image.height <= 25_000_000 else { throw NineRollFileError.tooLarge }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw NineRollFileError.invalid
        }
        // Encode pixels only. Do not copy EXIF, GPS, TIFF, IPTC, capture time,
        // device make/model, or metadata dictionaries from the source image.
        CGImageDestinationAddImage(destination, image,
            [kCGImageDestinationLossyCompressionQuality: 0.98] as CFDictionary)
        guard CGImageDestinationFinalize(destination), output.length <= maximumImageBytes else {
            throw NineRollFileError.tooLarge
        }
        return output as Data
    }

    private static func safeTitle(_ value: String) -> String {
        let text = String(value.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "Shared Roll" : String(text.prefix(120))
    }
}
