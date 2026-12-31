import Foundation
import UIKit

enum RollMode: String, Codable, CaseIterable, Identifiable {
    case freeform
    case desaturated
    case blackAndWhite
    case highContrast

    var id: Self { self }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        switch rawValue {
        case Self.freeform.rawValue:
            self = .freeform
        case Self.desaturated.rawValue:
            self = .desaturated
        case Self.blackAndWhite.rawValue:
            self = .blackAndWhite
        case Self.highContrast.rawValue:
            self = .highContrast
        case "softFocus", "motion":
            self = .freeform
        default:
            self = .freeform
        }
    }

    var title: String {
        switch self {
        case .freeform: return "Natural"
        case .desaturated: return "Desaturated"
        case .blackAndWhite: return "Black & White"
        case .highContrast: return "High Contrast"
        }
    }

    var description: String {
        switch self {
        case .freeform: return "Unscripted overlaps"
        case .desaturated: return "Muted color, soft memory"
        case .blackAndWhite: return "Silver-toned exposures"
        case .highContrast: return "Harder shadows"
        }
    }

    var previewSaturation: Double {
        switch self {
        case .blackAndWhite:
            return 0
        case .desaturated:
            return 0.42
        case .highContrast:
            return 1.08
        case .freeform:
            return 1
        }
    }

    var previewContrast: Double {
        switch self {
        case .highContrast:
            return 1.22
        case .freeform, .desaturated, .blackAndWhite:
            return 1
        }
    }
}

enum RollPhase: String, Codable {
    case firstPass
    case awaitingSecondPass
    case secondPass
    case developing
    case complete
}

func shouldResumeToCamera(_ roll: Roll?) -> Bool {
    guard let roll, roll.blendedImages.isEmpty, roll.gridImage == nil else {
        return false
    }

    switch roll.phase {
    case .firstPass:
        return roll.firstPassImages.count < Roll.frameCount
    case .secondPass:
        return roll.firstPassImages.count == Roll.frameCount
            && roll.secondPassImages.count < Roll.frameCount
    case .awaitingSecondPass, .developing, .complete:
        return false
    }
}

func isPartialRollInProgress(_ roll: Roll?) -> Bool {
    shouldResumeToCamera(roll)
}

func isValidResumeRoll(_ roll: Roll?, resume: ResumeRollState?) -> Bool {
    guard let roll, let resume else { return false }
    guard roll.id == resume.rollID else { return false }
    guard !roll.isSavedFirstPassRoll else { return false }
    guard roll.blendedImages.isEmpty, roll.gridImage == nil else { return false }

    return roll.canResumeWork
}

struct CapturedFrame: Identifiable, Codable {
    let id: UUID
    let imageData: Data
    let timestamp: Date
    let metadata: [String: String]?

    init(
        id: UUID = UUID(),
        imageData: Data,
        timestamp: Date = Date(),
        metadata: [String: String]? = nil
    ) {
        self.id = id
        self.imageData = imageData
        self.timestamp = timestamp
        self.metadata = metadata
    }

    var image: UIImage? {
        UIImage(data: imageData)
    }
}

struct Roll: Identifiable, Codable {
    static let frameCount = 9

    let id: UUID
    let createdAt: Date
    let mode: RollMode
    var title: String
    var updatedAt: Date
    var phase: RollPhase
    var firstPassImages: [CapturedFrame]
    var secondPassImages: [CapturedFrame]
    var blendedImages: [UIImage]
    var gridImage: UIImage?
    var isSavedFirstPassRoll: Bool
    var isSharedRoll: Bool = false
    var importFingerprint: String? = nil
    var receivedFirstPass: Bool = false

    init(id: UUID = UUID(), createdAt: Date = Date(), mode: RollMode, title: String? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.mode = mode
        self.title = title ?? RollTitleGenerator.fallbackTitle(for: createdAt)
        updatedAt = createdAt
        phase = .firstPass
        firstPassImages = []
        secondPassImages = []
        blendedImages = []
        gridImage = nil
        isSavedFirstPassRoll = false
    }

    init(
        id: UUID,
        createdAt: Date,
        updatedAt: Date,
        mode: RollMode,
        title: String,
        phase: RollPhase,
        firstPassImages: [CapturedFrame],
        secondPassImages: [CapturedFrame],
        blendedImages: [UIImage],
        gridImage: UIImage?,
        isSavedFirstPassRoll: Bool = false,
        isSharedRoll: Bool = false,
        importFingerprint: String? = nil,
        receivedFirstPass: Bool = false
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.mode = mode
        self.title = title
        self.phase = phase
        self.firstPassImages = firstPassImages
        self.secondPassImages = secondPassImages
        self.blendedImages = blendedImages
        self.gridImage = gridImage
        self.isSavedFirstPassRoll = isSavedFirstPassRoll
        self.isSharedRoll = isSharedRoll
        self.importFingerprint = importFingerprint
        self.receivedFirstPass = receivedFirstPass
    }

    var canShareCompletedRoll: Bool {
        phase == .complete && receivedFirstPass
    }

    var capturedFrameCount: Int {
        switch phase {
        case .firstPass, .awaitingSecondPass:
            return firstPassImages.count
        case .secondPass:
            return secondPassImages.count
        case .developing, .complete:
            return Roll.frameCount
        }
    }

    var requiresCaptureInput: Bool {
        shouldResumeToCamera(self)
    }

    // Recovery includes the pauses between capture phases, without allowing a
    // shutter press in either pause. Capture eligibility stays unchanged.
    var canResumeWork: Bool {
        guard blendedImages.isEmpty, gridImage == nil else { return false }
        switch phase {
        case .firstPass, .secondPass:
            return requiresCaptureInput
        case .awaitingSecondPass:
            return firstPassImages.count == Self.frameCount && secondPassImages.isEmpty
        case .developing:
            return firstPassImages.count == Self.frameCount && secondPassImages.count == Self.frameCount
        case .complete:
            return false
        }
    }

    var canPresentCamera: Bool {
        requiresCaptureInput || (phase == .awaitingSecondPass && canResumeWork)
    }

    var correspondingFirstExposure: UIImage? {
        guard phase == .secondPass, secondPassImages.count < firstPassImages.count else {
            return nil
        }
        return firstPassImages[secondPassImages.count].image
    }

    mutating func append(_ frame: CapturedFrame) throws -> CaptureMilestone {
        updatedAt = Date()
        switch phase {
        case .firstPass:
            guard firstPassImages.count < Self.frameCount else { throw RollError.passAlreadyFull }
            firstPassImages.append(frame)
            if firstPassImages.count == Self.frameCount {
                phase = .awaitingSecondPass
                return .firstPassComplete
            }
            return .frameCaptured
        case .awaitingSecondPass:
            throw RollError.captureUnavailable
        case .secondPass:
            guard firstPassImages.count == Self.frameCount else { throw RollError.firstPassIncomplete }
            guard secondPassImages.count < Self.frameCount else { throw RollError.passAlreadyFull }
            secondPassImages.append(frame)
            if secondPassImages.count == Self.frameCount {
                phase = .developing
                return .secondPassComplete
            }
            return .frameCaptured
        case .developing, .complete:
            throw RollError.captureUnavailable
        }
    }

    mutating func beginSecondPass() throws {
        guard phase == .awaitingSecondPass,
              firstPassImages.count == Self.frameCount else {
            throw RollError.firstPassIncomplete
        }
        phase = .secondPass
        updatedAt = Date()
    }

    mutating func finishDevelopment(images: [UIImage], gridImage: UIImage?) throws {
        guard phase == .developing, images.count == Self.frameCount else {
            throw RollError.developmentIncomplete
        }
        blendedImages = images
        self.gridImage = gridImage
        isSavedFirstPassRoll = false
        phase = .complete
        updatedAt = Date()
    }

    mutating func touch() {
        updatedAt = Date()
    }

    mutating func rename(to title: String) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        updatedAt = Date()
    }

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, updatedAt, mode, title, phase, firstPassImages, secondPassImages, blendedImageData, gridImageData, isSavedFirstPassRoll, isSharedRoll, importFingerprint, receivedFirstPass
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        mode = try container.decode(RollMode.self, forKey: .mode)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? RollTitleGenerator.fallbackTitle(for: createdAt)
        phase = try container.decode(RollPhase.self, forKey: .phase)
        firstPassImages = try container.decode([CapturedFrame].self, forKey: .firstPassImages)
        secondPassImages = try container.decode([CapturedFrame].self, forKey: .secondPassImages)
        let encodedImages = try container.decodeIfPresent([Data].self, forKey: .blendedImageData) ?? []
        blendedImages = encodedImages.compactMap(UIImage.init(data:))
        gridImage = try container.decodeIfPresent(Data.self, forKey: .gridImageData).flatMap(UIImage.init(data:))
        isSavedFirstPassRoll = try container.decodeIfPresent(Bool.self, forKey: .isSavedFirstPassRoll)
            ?? (phase == .awaitingSecondPass)
        isSharedRoll = try container.decodeIfPresent(Bool.self, forKey: .isSharedRoll) ?? false
        importFingerprint = try container.decodeIfPresent(String.self, forKey: .importFingerprint)
        receivedFirstPass = try container.decodeIfPresent(Bool.self, forKey: .receivedFirstPass)
            ?? (importFingerprint != nil && phase != .complete)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(mode, forKey: .mode)
        try container.encode(title, forKey: .title)
        try container.encode(phase, forKey: .phase)
        try container.encode(firstPassImages, forKey: .firstPassImages)
        try container.encode(secondPassImages, forKey: .secondPassImages)
        try container.encode(blendedImages.compactMap { $0.jpegData(compressionQuality: 0.96) }, forKey: .blendedImageData)
        try container.encodeIfPresent(gridImage?.jpegData(compressionQuality: 0.96), forKey: .gridImageData)
        try container.encode(isSavedFirstPassRoll, forKey: .isSavedFirstPassRoll)
        try container.encode(isSharedRoll, forKey: .isSharedRoll)
        try container.encodeIfPresent(importFingerprint, forKey: .importFingerprint)
        try container.encode(receivedFirstPass, forKey: .receivedFirstPass)
    }
}

struct RollManifest: Codable {
    struct FrameReference: Codable {
        let id: UUID
        let relativePath: String
        let timestamp: Date
        let metadata: [String: String]?
    }

    let id: UUID
    let createdAt: Date
    let updatedAt: Date
    let mode: RollMode
    let title: String
    let phase: RollPhase
    let currentFrameIndex: Int
    let firstPassFrames: [FrameReference]
    let secondPassFrames: [FrameReference]
    let blendedFramePaths: [String]
    let gridPath: String?
    let isSavedFirstPassRoll: Bool
    let isSharedRoll: Bool
    let importFingerprint: String?
    let receivedFirstPass: Bool

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, updatedAt, mode, title, phase, currentFrameIndex, firstPassFrames, secondPassFrames, blendedFramePaths, gridPath, isSavedFirstPassRoll, isSharedRoll, importFingerprint, receivedFirstPass
    }

    init(
        id: UUID,
        createdAt: Date,
        updatedAt: Date,
        mode: RollMode,
        title: String,
        phase: RollPhase,
        currentFrameIndex: Int,
        firstPassFrames: [FrameReference],
        secondPassFrames: [FrameReference],
        blendedFramePaths: [String],
        gridPath: String?,
        isSavedFirstPassRoll: Bool,
        isSharedRoll: Bool = false,
        importFingerprint: String? = nil,
        receivedFirstPass: Bool = false
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.mode = mode
        self.title = title
        self.phase = phase
        self.currentFrameIndex = currentFrameIndex
        self.firstPassFrames = firstPassFrames
        self.secondPassFrames = secondPassFrames
        self.blendedFramePaths = blendedFramePaths
        self.gridPath = gridPath
        self.isSavedFirstPassRoll = isSavedFirstPassRoll
        self.isSharedRoll = isSharedRoll
        self.importFingerprint = importFingerprint
        self.receivedFirstPass = receivedFirstPass
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        mode = try container.decode(RollMode.self, forKey: .mode)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? RollTitleGenerator.fallbackTitle(for: createdAt)
        phase = try container.decode(RollPhase.self, forKey: .phase)
        currentFrameIndex = try container.decode(Int.self, forKey: .currentFrameIndex)
        firstPassFrames = try container.decode([FrameReference].self, forKey: .firstPassFrames)
        secondPassFrames = try container.decode([FrameReference].self, forKey: .secondPassFrames)
        blendedFramePaths = try container.decode([String].self, forKey: .blendedFramePaths)
        gridPath = try container.decodeIfPresent(String.self, forKey: .gridPath)
        isSavedFirstPassRoll = try container.decodeIfPresent(Bool.self, forKey: .isSavedFirstPassRoll)
            ?? (phase == .awaitingSecondPass)
        isSharedRoll = try container.decodeIfPresent(Bool.self, forKey: .isSharedRoll) ?? false
        importFingerprint = try container.decodeIfPresent(String.self, forKey: .importFingerprint)
        receivedFirstPass = try container.decodeIfPresent(Bool.self, forKey: .receivedFirstPass)
            ?? (importFingerprint != nil && phase != .complete)
    }
}

struct RollResumeState: Codable, Identifiable, Equatable {
    let id: UUID
    let updatedAt: Date
    let mode: RollMode
    let title: String
    let phase: RollPhase
    let frameCount: Int

    init(id: UUID, updatedAt: Date, mode: RollMode, title: String, phase: RollPhase, frameCount: Int) {
        self.id = id
        self.updatedAt = updatedAt
        self.mode = mode
        self.title = title
        self.phase = phase
        self.frameCount = frameCount
    }

    init(roll: Roll) {
        self.init(
            id: roll.id,
            updatedAt: roll.updatedAt,
            mode: roll.mode,
            title: roll.title,
            phase: roll.phase,
            frameCount: roll.capturedFrameCount
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, updatedAt, mode, title, phase, frameCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        mode = try container.decode(RollMode.self, forKey: .mode)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? RollTitleGenerator.fallbackTitle(for: updatedAt)
        phase = try container.decode(RollPhase.self, forKey: .phase)
        frameCount = try container.decode(Int.self, forKey: .frameCount)
    }
}

struct ResumeRollState: Codable, Equatable {
    let rollID: UUID
    let phase: RollPhase
    let firstPassCount: Int
    let secondPassCount: Int
    let updatedAt: Date

    init(
        rollID: UUID,
        phase: RollPhase,
        firstPassCount: Int,
        secondPassCount: Int,
        updatedAt: Date
    ) {
        self.rollID = rollID
        self.phase = phase
        self.firstPassCount = firstPassCount
        self.secondPassCount = secondPassCount
        self.updatedAt = updatedAt
    }

    init?(roll: Roll) {
        guard roll.canResumeWork, !roll.isSavedFirstPassRoll else { return nil }
        self.init(
            rollID: roll.id,
            phase: roll.phase,
            firstPassCount: roll.firstPassImages.count,
            secondPassCount: roll.secondPassImages.count,
            updatedAt: roll.updatedAt
        )
    }
}

enum CaptureMilestone {
    case frameCaptured
    case firstPassComplete
    case secondPassComplete
}

enum RollError: LocalizedError {
    case passAlreadyFull
    case firstPassIncomplete
    case captureUnavailable
    case developmentIncomplete
    case imageEncodingFailed
    case persistenceFailed
    case storedRollDamaged

    var errorDescription: String? {
        switch self {
        case .passAlreadyFull: return "This exposure pass already contains nine frames."
        case .firstPassIncomplete: return "The first exposure must be completed first."
        case .captureUnavailable: return "This roll is no longer accepting exposures."
        case .developmentIncomplete: return "Nine developed frames are required."
        case .imageEncodingFailed: return "The captured image could not be stored."
        case .persistenceFailed: return "Your latest changes could not be saved. Please try again."
        case .storedRollDamaged: return "A saved roll could not be restored. Its remaining photographs have been kept."
        }
    }
}
