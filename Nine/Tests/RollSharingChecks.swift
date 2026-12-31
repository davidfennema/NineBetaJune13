// Standalone checks compiled with the production core sources by run-roll-sharing-checks.sh.
import Foundation
import UIKit
import ImageIO
import UniformTypeIdentifiers

@main
struct RollSharingChecks {
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw NSError(domain: "NineChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }

    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NineChecks-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32), format: format).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        let metadataImage = NSMutableData()
        let destination = CGImageDestinationCreateWithData(metadataImage, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image.cgImage!, [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 32.7, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2000:01:01 12:00:00"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Private camera"]
        ] as CFDictionary)
        try expect(CGImageDestinationFinalize(destination), "metadata fixture")
        let bytes = metadataImage as Data
        var source = Roll(mode: .blackAndWhite, title: "Test roll")
        for _ in 0..<9 {
            _ = try source.append(CapturedFrame(imageData: bytes, timestamp: Date(timeIntervalSince1970: 1000), metadata: ["cameraPosition": "front", "private": "do-not-share"]))
        }
        let share = try await NineRollTransfer.shared.export(source)
        let data = try Data(contentsOf: share.url)
        let document = try PropertyListDecoder().decode(NineRollDocument.self, from: data)
        try expect(document.kind == .firstPass && document.images.count == 9, "first-pass export")
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        try expect(Set(plist.keys) == Set(["format", "version", "kind", "rollID", "title", "mode", "images"]), "portable metadata allowlist")
        for bytes in document.images {
            let source = CGImageSourceCreateWithData(bytes as CFData, nil)!
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
            try expect(properties[kCGImagePropertyGPSDictionary] == nil, "GPS stripped")
            let exif = properties[kCGImagePropertyExifDictionary] as? NSDictionary
            let tiff = properties[kCGImagePropertyTIFFDictionary] as? NSDictionary
            try expect(exif?[kCGImagePropertyExifDateTimeOriginal] == nil && tiff?[kCGImagePropertyTIFFMake] == nil, "date and camera stripped")
        }
        let imported = try await NineRollTransfer.shared.read(share.url)
        try expect(imported.id != source.id && imported.isSharedRoll && imported.isSavedFirstPassRoll, "new local identity and shared status")
        try expect(imported.firstPassImages.count == 9 && imported.secondPassImages.isEmpty && imported.mode == .blackAndWhite, "first-pass contents")
        try expect(imported.firstPassImages.allSatisfy { $0.metadata == nil && $0.timestamp != source.firstPassImages[0].timestamp }, "no capture metadata")
        let store = RollStore(directoryURL: root, shouldUpdateResumeCache: false)
        try await store.save(imported)
        let restored = try await store.loadRoll(id: imported.id)!
        try expect(restored.isSharedRoll && restored.importFingerprint == imported.importFingerprint, "sharing metadata persists")
        try expect(restored.receivedFirstPass, "received first-pass origin persists")
        // Personal and received rolls can coexist without a count limit.
        for _ in 0..<3 {
            var personal = Roll(mode: .freeform)
            for _ in 0..<9 { _ = try personal.append(CapturedFrame(imageData: bytes)) }
            personal.isSavedFirstPassRoll = true
            try await store.save(personal)
        }
        let suite = "NineTrialTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func trial() -> RollAccess { RollAccess(defaults: defaults) }
        try expect(RollAccess.isPriorPurchase("13", production: true) == true, "old paid build")
        try expect(RollAccess.isPriorPurchase("100", production: true) == false, "first free build")
        try expect(RollAccess.isPriorPurchase("1.0", production: false) == false, "sandbox never grants legacy")
        try expect(RollAccess.isPriorPurchase("?", production: true) == nil, "unknown receipt cannot initiate sale")
        let vm = RollViewModel(store: store, access: trial(), photoSaver: { _ in })
        await vm.loadRolls()
        try expect(vm.savedFirstPassRolls.count == 4, "three personal plus received")
        let duplicate = await vm.importRollFile(share.url)
        try expect(!duplicate && vm.savedFirstPassRolls.count == 4, "duplicate import leaves existing roll")
        let inbox = root.appendingPathComponent("Inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let empty = inbox.appendingPathComponent("Waiting.nineroll")
        try Data().write(to: empty)
        try expect(NineRollTransfer.isInboxCopy(empty, documents: root), "private Inbox recognized")
        try expect(!NineRollTransfer.isInboxCopy(share.url, documents: root), "external file retained")
        let failed = await vm.importRollFile(empty)
        try expect(!failed && vm.transferNotice?.contains("Save to Files") == true && !vm.isTransferringRoll, "download retry guidance")
        try FileManager.default.removeItem(at: inbox)
        let provider = TemporaryRollProvider()
        provider.payload = data
        vm.transferNotice = nil
        try expect(vm.acceptRollDrop([provider]), "single-file drop")
        for _ in 0..<500 where vm.isTransferringRoll { try await Task.sleep(for: .milliseconds(10)) }
        try expect(vm.transferNotice?.contains("already in Nine") == true && !vm.isTransferringRoll, "drop uses same duplicate detection")
        try expect(FileManager.default.fileExists(atPath: share.url.path), "original retained")
        var another = Roll(mode: .freeform)
        for _ in 0..<9 { _ = try another.append(CapturedFrame(imageData: bytes)) }
        let secondShare = try await NineRollTransfer.shared.export(another)
        await vm.startRoll(mode: .desaturated)
        let activeID = vm.activeRoll?.id
        let added = await vm.importRollFile(secondShare.url)
        try expect(added && vm.savedFirstPassRolls.count == 5 && vm.activeRoll?.id == activeID, "import beyond cap preserves active roll")
        await vm.resumeSavedFirstPass(imported)
        _ = try await vm.recordCapture(image)
        _ = try await vm.recordCapture(image)
        vm.returnHome()
        await vm.flushPendingPersistence()
        let afterProgress = await vm.importRollFile(share.url)
        try expect(!afterProgress && vm.savedFirstPassRolls.first(where: { $0.id == imported.id })?.secondPassImages.count == 2, "duplicate preserves second-pass progress")
        try expect(trial().remaining == 3, "opening camera and shooting incoming rolls are free")
        let restarted = RollViewModel(store: store, access: trial(), photoSaver: { _ in })
        await restarted.loadRolls()
        try expect(restarted.savedFirstPassRolls.first(where: { $0.id == imported.id })?.secondPassImages.count == 2, "shared progress survives restart")
        try expect(restarted.savedFirstPassRolls.filter { $0.isSharedRoll }.count == 2, "shared rolls survive restart")
        // Cancel sharing: source remains normal and no extra saved roll appears.
        let senderStore = RollStore(directoryURL: root.appendingPathComponent("sender"), shouldUpdateResumeCache: false)
        try await senderStore.save(source)
        let sender = RollViewModel(store: senderStore, access: trial(), photoSaver: { _ in })
        await sender.loadRolls()
        sender.continueRoll()
        await sender.prepareRollShare(source)
        sender.recordShareCompletion(completed: false, error: nil)
        let cancelled = await sender.finishRollShare()
        try expect(!cancelled && sender.activeRoll?.id == source.id && sender.savedFirstPassRolls.isEmpty, "cancel preserves first pass")
        for _ in 0..<3 {
            var personal = Roll(mode: .freeform)
            for _ in 0..<9 { _ = try personal.append(CapturedFrame(imageData: bytes)) }
            personal.isSavedFirstPassRoll = true
            try await senderStore.save(personal)
        }
        await sender.loadRolls()
        await sender.prepareRollShare(source)
        sender.recordShareCompletion(completed: true, error: nil)
        let handedOff = await sender.finishRollShare()
        try expect(handedOff && sender.activeRoll?.id == source.id && sender.activeRoll?.isSharedRoll == true, "sharing keeps decision screen active")
        let savedShared = await sender.saveFirstPassForLater()
        try expect(savedShared && sender.activeRoll == nil && sender.savedFirstPassRolls.count == 4, "explicit Save after share")
        try expect(sender.savedFirstPassRolls.first?.isSharedRoll == true, "shared status is retained")
        // Save additional personal rolls through the production action, past
        // the former three-roll limit, then verify them after a restart.
        for index in 0..<3 {
            await sender.startRoll(mode: .freeform)
            for _ in 0..<8 { _ = try await sender.recordCapture(image) }
            try expect(sender.access.remaining == 3 - index, "partial pass stays free")
            _ = try await sender.recordCapture(image)
            sender.access.recordFirstPass(sender.activeRoll!.id)
            try expect(sender.access.remaining == 2 - index, "count once per roll")
            let savedPersonal = await sender.saveFirstPassForLater()
            try expect(savedPersonal, "personal Save succeeds beyond three rolls")
        }
        let reloadedSender = RollViewModel(store: senderStore, access: trial(), photoSaver: { _ in })
        await reloadedSender.loadRolls()
        try expect(reloadedSender.savedFirstPassRolls.count == 7, "all seven rolls survive restart")
        await reloadedSender.startRoll(mode: .freeform)
        try expect(reloadedSender.activeRoll == nil && reloadedSender.access.showingOffer, "fourth roll blocked after restart")
        let saved = reloadedSender.savedFirstPassRolls[0]
        await reloadedSender.resumeSavedFirstPass(saved)
        try expect(reloadedSender.activeRoll?.id == saved.id, "saved pass remains available")
        await reloadedSender.discardResumableAndStart(mode: .freeform)
        try expect(reloadedSender.activeRoll?.id == saved.id, "locked replacement preserves work")
        await reloadedSender.flushPendingPersistence()
        // Complete on recipient; export contains finished images only.
        var completed = imported
        try completed.beginSecondPass()
        for _ in 0..<9 { _ = try completed.append(CapturedFrame(imageData: bytes)) }
        // Image synthesis is tested separately; use known pixels for the transfer round trip.
        let output = Array(repeating: image, count: Roll.frameCount)
        try completed.finishDevelopment(images: output, gridImage: GridRenderer.render(images: output))
        try expect(completed.canShareCompletedRoll, "recipient can share completed roll back")
        var selfShot = source
        try selfShot.beginSecondPass()
        for _ in 0..<9 { _ = try selfShot.append(CapturedFrame(imageData: bytes)) }
        try selfShot.finishDevelopment(images: output, gridImage: GridRenderer.render(images: output))
        try expect(!selfShot.canShareCompletedRoll, "self-shot roll has no completed-roll sharing")
        selfShot.isSharedRoll = true
        try expect(!selfShot.canShareCompletedRoll, "sharing an outgoing first pass does not make it received")
        do {
            _ = try await NineRollTransfer.shared.export(selfShot)
            throw NSError(domain: "NineChecks", code: 3)
        } catch is NineRollFileError { }
        try await store.save(completed)
        let restoredCompleted = try await store.loadRoll(id: completed.id)!
        try expect(restoredCompleted.canShareCompletedRoll, "return-sharing survives restart")
        let completedShare = try await NineRollTransfer.shared.export(completed)
        let receivedCompleted = try await NineRollTransfer.shared.read(completedShare.url)
        try expect(receivedCompleted.phase == .complete && receivedCompleted.blendedImages.count == 9 && receivedCompleted.gridImage != nil, "completed return trip")
        try expect(receivedCompleted.firstPassImages.isEmpty && receivedCompleted.secondPassImages.isEmpty, "no raw exposures in completed file")
        try expect(!receivedCompleted.canShareCompletedRoll, "finished incoming archive has no return-sharing option")
        let returned = await sender.importRollFile(completedShare.url)
        try expect(returned && sender.storedRolls.count == 1 && sender.savedFirstPassRolls.count == 7, "return imports without overwriting sender")
        let inbox102 = ShareInbox(directory: root.appendingPathComponent("Incoming"))
        try inbox102.stage(share.url)
        try inbox102.stage(share.url)
        try inbox102.stage(completedShare.url)
        let partial = inbox102.directory.appendingPathComponent(UUID().uuidString + ".partial")
        try data.write(to: partial)
        let ready = try inbox102.waiting()
        try expect(ready.count == 3, "partial file ignored")
        let blocked = root.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        let broken = RollViewModel(store: RollStore(directoryURL: blocked, shouldUpdateResumeCache: false), access: trial(), photoSaver: { _ in })
        await broken.receiveStagedRolls(from: inbox102)
        let retry = try inbox102.waiting()
        try expect(retry.count == 3 && !broken.isTransferringRoll, "storage failure keeps inbox")
        let receivingStore = RollStore(directoryURL: root.appendingPathComponent("receiving"), shouldUpdateResumeCache: false)
        defaults.removePersistentDomain(forName: suite)
        let receiving = RollViewModel(store: receivingStore, access: trial(), photoSaver: { _ in })
        await receiving.startRoll(mode: .freeform)
        let working = receiving.activeRoll?.id
        await receiving.receiveStagedRolls(from: inbox102)
        let remaining = try inbox102.waiting()
        try expect(remaining.isEmpty && receiving.savedFirstPassRolls.count == 1 && receiving.storedRolls.count == 1, "staged duplicate and completed return")
        try expect(working != nil && receiving.activeRoll?.id == working && receiving.access.remaining == 3, "active work and allowance protected")
        try expect(FileManager.default.fileExists(atPath: share.url.path), "external source untouched")
        try expect(receiving.incomingRolls.count == 2, "only unique imports appear on arrival")
        receiving.dismissIncomingRolls()
        try expect(receiving.incomingRolls.isEmpty && receiving.savedFirstPassRolls.count == 1 && receiving.storedRolls.count == 1, "save for later preserves both rolls")
        try expect(receiving.activeRoll?.id == working && receiving.access.remaining == 3, "dismissal preserves work and allowance")
        print("PASS: private inbox, retry, partial, duplicate, completed, active roll")
        // Malformed/incompatible files fail before persistence.
        for (version, mode, images) in [(2, "freeform", document.images), (1, "bad-mode", document.images), (1, "freeform", Array(document.images.prefix(8))), (1, "freeform", Array(repeating: Data([1, 2, 3]), count: 9))] {
            let bad = NineRollDocument(format: "Nine Camera Roll", version: version, kind: .firstPass, rollID: UUID(), title: "Bad", mode: mode, images: images)
            do {
                _ = try NineRollTransfer.decode(PropertyListEncoder().encode(bad))
                throw NSError(domain: "NineChecks", code: 2, userInfo: [NSLocalizedDescriptionKey: "Accepted invalid document"])
            } catch is NineRollFileError { }
        }
        // Old manifests without new keys decode with safe defaults.
        let manifestURL = root.appendingPathComponent(imported.id.uuidString).appendingPathComponent("roll.json")
        var legacy = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as! [String: Any]
        legacy.removeValue(forKey: "isSharedRoll")
        legacy.removeValue(forKey: "importFingerprint")
        legacy.removeValue(forKey: "receivedFirstPass")
        try JSONSerialization.data(withJSONObject: legacy).write(to: manifestURL)
        let legacyRoll = try await store.loadRoll(id: imported.id)!
        try expect(!legacyRoll.isSharedRoll && legacyRoll.importFingerprint == nil, "legacy manifest migration")
        for item in [share, secondShare, completedShare] { await NineRollTransfer.shared.removeExport(item) }
        try expect(!FileManager.default.fileExists(atPath: share.url.path), "temporary export cleanup")
        print("PASS: roll round trips, privacy fields, unlimited saves, duplicates, active preservation, cancellation, completed return, invalid files, migration, cleanup")
    }
}

// Mimic iOS revoking access to the provider URL the instant its callback ends.
private final class TemporaryRollProvider: NSItemProvider, @unchecked Sendable {
    var payload = Data()
    override func loadFileRepresentation(forTypeIdentifier identifier: String,
        completionHandler: @escaping @Sendable (URL?, Error?) -> Void) -> Progress {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            try payload.write(to: file)
            completionHandler(file, nil)
        } catch {
            completionHandler(nil, error)
        }
        return Progress(totalUnitCount: 1)
    }
}
