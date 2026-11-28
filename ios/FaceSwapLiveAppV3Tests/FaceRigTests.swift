import CoreGraphics
import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers

#if targetEnvironment(simulator)
private let runsOnSimulator = true
#else
private let runsOnSimulator = false
#endif
@testable import FaceSwapLiveAppV3

/// Stage 2: the face rig, photo memory and kept stills.
@MainActor
struct FaceRigTests {
    @Test func syntheticFaceBuildsEighteenHandlesInOrder() {
        let face = Self.frontFace(roll: 0, yaw: 0)
        let rig = try! #require(FaceRigBuilder.build(from: face, wearsGlasses: false, teethVisible: false))
        #expect(rig.handleIndex.count == FaceHandle.allCases.count)
        #expect(rig.triangles.count > 20)
        #expect(Set(rig.triangles.map(\.layer)).isSuperset(of: [.eye, .mouth, .jaw, .edge]))

        let leftEye = try! #require(rig.position(of: .leftEyeCenter))
        let rightEye = try! #require(rig.position(of: .rightEyeCenter))
        let nose = try! #require(rig.position(of: .noseTip))
        let lips = try! #require(rig.position(of: .upperLip))
        let chin = try! #require(rig.position(of: .chin))
        #expect(leftEye.x > rightEye.x)
        #expect(leftEye.y < nose.y)
        #expect(rightEye.y < nose.y)
        #expect(nose.y < lips.y)
        #expect(lips.y < chin.y)
        #expect(nose.x > rightEye.x && nose.x < leftEye.x)

        let brow = try! #require(rig.position(of: .leftBrowCenter))
        #expect(rig.vertices.contains { $0.y < brow.y - 0.01 })
        #expect(rig.vertices.contains { $0.y > chin.y + 0.01 })
        #expect(FaceRigBuilder.edgeReach(temple: true) < FaceRigBuilder.edgeReach(temple: false))
    }

    @Test func nudgesSurviveAVersionBumpAndFallOff() {
        var rig = try! #require(FaceRigBuilder.build(from: Self.frontFace(roll: 0, yaw: 0), wearsGlasses: false, teethVisible: false))
        rig.nudges[.mouthLeft] = FaceNudge(dx: 0.04, dy: 0.01)
        let rebuilt = rig.rebuilt(version: 2)
        #expect(rebuilt.version == 2)
        #expect(rebuilt.nudges[.mouthLeft] == FaceNudge(dx: 0.04, dy: 0.01))

        let moved = rig.deformedVertices()
        let mouth = rig.handleIndex[.mouthLeft]!
        let eye = rig.handleIndex[.leftEyeCenter]!
        #expect(abs(moved[mouth].x - rig.vertices[mouth].x - 0.04) < 0.01)
        #expect(abs(moved[eye].x - rig.vertices[eye].x) < 0.01)
    }

    @Test func largestUprightFaceWins() {
        let sideways = Self.frontFace(roll: 80 * .pi / 180, yaw: 0, id: 1, scale: 0.5)
        let upright = Self.frontFace(roll: 0.2, yaw: 0, id: 2, scale: 0.2)
        #expect(FacePicker.largestUpright(among: [sideways, upright])?.id == 2)
        #expect(FacePicker.largestUpright(among: [sideways])?.id == 1)
    }

    @Test func symmetryMirrorsSidesAndCentresTheMidline() throws {
        var rig = try! #require(FaceRigBuilder.build(from: Self.frontFace(roll: 0, yaw: 0), wearsGlasses: false, teethVisible: false))
        rig.nudges[.leftEyeCenter] = FaceNudge(dx: 0.02, dy: -0.01)
        rig.nudges[.mouthLeft] = FaceNudge(dx: 0.03, dy: 0.02)
        rig.nudges[.upperLip] = FaceNudge(dx: 0.05, dy: 0.01)

        let snapped = rig.snappedToSymmetry()
        let leftEye = try! #require(snapped.nudges[.leftEyeCenter])
        let rightEye = try! #require(snapped.nudges[.rightEyeCenter])
        // A mirrored pair steers in opposite screen directions: the pair is
        // averaged with the far side flipped, not averaged as-is.
        #expect(abs(leftEye.dx - 0.01) < 0.0001)
        #expect(abs(rightEye.dx + 0.01) < 0.0001)
        #expect(leftEye.dy == rightEye.dy)

        let mouthLeft = try! #require(snapped.nudges[.mouthLeft])
        let mouthRight = try! #require(snapped.nudges[.mouthRight])
        #expect(abs(mouthLeft.dx - 0.015) < 0.0001)
        #expect(abs(mouthRight.dx + 0.015) < 0.0001)
        #expect(mouthLeft.dy == mouthRight.dy)

        // Centre handles keep their vertical nudge and lose the sideways one.
        #expect(snapped.nudges[.upperLip]?.dx == 0)
        #expect(snapped.nudges[.upperLip]?.dy == 0.01)
    }

    @Test func cropTranslationAndConfidenceMergePreserveImageSpace() throws {
        let crop = CGRect(x: 0.25, y: 0.20, width: 0.50, height: 0.50)
        let localFace = Self.frontFace(roll: 0, yaw: 0)
        let translated = localFace.translated(through: crop)
        let localPupil = try #require(localFace.sample(.leftPupil)?.points.first)
        let mappedPupil = try #require(translated.sample(.leftPupil)?.points.first)
        #expect(abs(mappedPupil.x - (crop.minX + localPupil.x * crop.width)) < 1e-6)
        #expect(abs(mappedPupil.y - (crop.minY + localPupil.y * crop.height)) < 1e-6)

        var lowConfidence = Self.frontFace(roll: 0, yaw: 0)
        lowConfidence.regions[.leftPupil] = FaceSample(points: [CGPoint(x: 0.60, y: 0.38)], confidence: 0.2)
        var highConfidence = Self.frontFace(roll: 0, yaw: 0)
        highConfidence.regions[.leftPupil] = FaceSample(points: [CGPoint(x: 0.64, y: 0.38)], confidence: 0.8)

        let merged = FaceMapper.merged(primary: lowConfidence, refinement: highConfidence)
        let mergedPupil = try #require(merged.sample(.leftPupil)?.points.first)
        // Weighted 0.8 / (0.8 + 0.2) = 0.8 toward the sharper refinement pass.
        #expect(abs(mergedPupil.x - 0.632) < 1e-5)
    }

    /// The chain the Live Link tab's card rides on: the still the draw animates
    /// is the one the page is pulling — the chosen front slot first — and a
    /// hand-nudged rig is what deforms its rest mesh.
    @Test func theFrontChosenStillIsTheOneFacePointsEdit() throws {
        let viewModel = BrowserViewModel()
        let image = Self.solid(.red)
        viewModel.frontImage = image
        viewModel.frontSourceType = .image
        viewModel.livingFeed = LivingFeedSignal(facing: .front, slot: 0)

        let still = viewModel.activeLivingStill
        #expect(still?.image === image)
        #expect(still?.slot == 0)
        #expect(viewModel.stillOnActiveFeed)

        // A nudge moves exactly its own handle in the mesh the retarget reads.
        var rig = try! #require(FaceRigBuilder.build(from: Self.frontFace(roll: 0, yaw: 0), wearsGlasses: false, teethVisible: false))
        let mouthIndex = try! #require(rig.handleIndex[.mouthLeft])
        let before = rig.deformedVertices()[mouthIndex]
        rig.nudges[.mouthLeft] = FaceNudge(dx: 0.04, dy: -0.02)
        let after = rig.deformedVertices()[mouthIndex]
        #expect(abs(after.x - before.x - 0.04) < 0.0001)
        #expect(abs(after.y - before.y + 0.02) < 0.0001)
    }

    /// The rest pose belongs to the photo, not the session: swapping the
    /// chosen front image swaps the baseline with it, a calibration finished
    /// outside the Face Tracking sheet still lands in the photo's memory, and
    /// a clear clears it.
    @Test func theRestPoseFollowsItsPhoto() {
        let tracking = FaceTrackingController()
        var memory: [ObjectIdentifier: FacePose] = [:]
        var correlation = PhotoBaselineCorrelation()

        func reconcile(_ image: UIImage) {
            correlation.reconcile(
                for: image,
                tracking: tracking,
                storedCalibration: { memory[ObjectIdentifier($0)] },
                saveCalibration: { pose, image in memory[ObjectIdentifier(image)] = pose }
            )
        }

        let photoA = Self.solid(.red)
        let photoB = Self.solid(.blue)
        let stored = Self.pose(jaw: 0.3)
        memory[ObjectIdentifier(photoA)] = stored

        reconcile(photoA)
        #expect(tracking.neutralBaseline?.values == stored.values)

        // The next photo has no stored rest pose: photo A's must not leak in.
        reconcile(photoB)
        #expect(tracking.neutralBaseline == nil)

        // A calibration finished with the sheet closed (the Live Link tab's
        // engineer card) still lands in the photo's memory.
        let calibrated = Self.pose(jaw: 0.6)
        tracking.setNeutralBaseline(calibrated)
        reconcile(photoB)
        #expect(memory[ObjectIdentifier(photoB)]?.values == calibrated.values)

        // And a clear from the same surface clears the memory too.
        tracking.clearNeutralBaseline()
        reconcile(photoB)
        #expect(memory[ObjectIdentifier(photoB)] == nil)
    }

    @Test func headTurnGainDropsPastFifteenDegrees() {
        #expect(FaceRig.headTurnGain(turnRadians: 0) == 1)
        #expect(FaceRig.headTurnGain(turnRadians: 10 * .pi / 180) == 1)
        #expect(FaceRig.headTurnGain(turnRadians: 30 * .pi / 180) < 1)
    }

    @Test func glassesAndTeethFlagsReadThePixels() {
        let width = 40
        let height = 30
        var plain = [UInt8](repeating: 180, count: width * height)
        let band = CGRect(x: 0.1, y: 0.3, width: 0.8, height: 0.2)
        #expect(!FaceFlags.wearsGlasses(luma: plain, width: width, height: height, eyeBand: band))
        for y in 10..<14 {
            for x in 4..<36 { plain[y * width + x] = 20 }
        }
        #expect(FaceFlags.wearsGlasses(luma: plain, width: width, height: height, eyeBand: band))

        let mouth = CGRect(x: 0.3, y: 0.6, width: 0.4, height: 0.2)
        var dark = [UInt8](repeating: 30, count: width * height)
        #expect(!FaceFlags.teethVisible(luma: dark, width: width, height: height, mouth: mouth, opening: 0.05, faceHeight: 0.5))
        for y in 18..<24 {
            for x in 12..<28 { dark[y * width + x] = 220 }
        }
        #expect(FaceFlags.teethVisible(luma: dark, width: width, height: height, mouth: mouth, opening: 0.05, faceHeight: 0.5))
        #expect(!FaceFlags.teethVisible(luma: dark, width: width, height: height, mouth: mouth, opening: 0.01, faceHeight: 0.5))
    }

    @Test func exactAndReencodedPicturesMatchButCropsDoNot() throws {
        let image = Self.pattern(size: CGSize(width: 96, height: 128))
        let original = try #require(PhotoFingerprint.make(from: image))
        #expect(original.matches(original))

        let jpeg = try #require(Self.encoded(image, type: UTType.jpeg, quality: 0.45))
        let decoded = try #require(Self.image(from: jpeg))
        let again = try #require(PhotoFingerprint.make(from: decoded))
        #expect(original.matches(again))

        let heic = try #require(Self.encoded(image, type: UTType.heic, quality: 0.5))
        let heicImage = try #require(Self.image(from: heic))
        #expect(original.matches(try #require(PhotoFingerprint.make(from: heicImage))))
        #expect(again.matches(try #require(PhotoFingerprint.make(from: heicImage))))

        let crop = Self.pattern(size: CGSize(width: 96, height: 128), cropped: true)
        #expect(!original.matches(try #require(PhotoFingerprint.make(from: crop))))
    }

    @Test func memoryRoundTripsAndDropsTheOldest() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = PhotoMemoryStore(directory: directory, photoBudget: 2, byteBudget: 50_000_000)
        let older = Self.memory(id: 1, savedAt: Date(timeIntervalSince1970: 10))
        let middle = Self.memory(id: 2, savedAt: Date(timeIntervalSince1970: 20))
        let newer = Self.memory(id: 3, savedAt: Date(timeIntervalSince1970: 30))
        store.save(older)
        store.save(middle)
        store.save(newer)
        #expect(store.count == 2)
        #expect(store.match(older.fingerprint) == nil)
        #expect(store.match(newer.fingerprint)?.strength == PhotoMemory.defaultStrength)

        let tight = PhotoMemoryStore(directory: directory.appendingPathComponent("tight"), photoBudget: 20, byteBudget: 1)
        tight.save(older)
        tight.save(newer)
        #expect(tight.count == 1)
        #expect(tight.match(newer.fingerprint) != nil)

        let data = try Data(contentsOf: directory.appendingPathComponent("memories.json"))
        let decoded = try JSONDecoder().decode([PhotoMemory].self, from: data)
        #expect(decoded.count == 2)
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func keptStillsRestoreSwapPromoteAndSkipMissingFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = KeptStillStore(directory: directory)
        let red = Self.solid(.red)
        let blue = Self.solid(.blue)
        store.save(facing: "front", slot: 1, image: blue, stamp: Data([1, 2, 3]))
        let promoted = store.restored()
        #expect(promoted.count == 1, "a single kept still restores as one record")
        // Counts are opened with #require, not bare subscripts: a failing #expect
        // keeps the test running, and a subscript past a short array would kill
        // the whole test process as an "Index out of range" instead of reporting.
        let restoredFirst = try #require(promoted.first)
        #expect(restoredFirst.slot == 0)
        #expect(restoredFirst.stamp == Data([1, 2, 3]))

        store.save(facing: "front", slot: 0, image: red, stamp: nil)
        store.save(facing: "front", slot: 1, image: blue, stamp: nil)
        store.swap(facing: "front")
        let swapped = store.restored().sorted { $0.slot < $1.slot }
        #expect(swapped.count == 2, "both slots survive the swap")
        let lower = try #require(swapped.first)
        let upper = try #require(swapped.last)
        #expect(lower.slot == 0)
        #expect(upper.slot == 1)
        #expect(Self.isBlue(lower.image))
        #expect(Self.isRed(upper.image))

        store.remove(facing: "front", slot: 0)
        let afterClear = store.restored()
        #expect(afterClear.count == 1, "removing slot 0 leaves slot 1, promoted")
        let remaining = try #require(afterClear.first)
        #expect(remaining.slot == 0)
        #expect(Self.isRed(remaining.image))

        store.clearAll()
        #expect(store.restored().isEmpty)
        let leftover = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(leftover.filter { $0.pathExtension == "png" || $0.pathExtension == "json" }.isEmpty)
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func protectedStorageIsLockedAndLeftOutOfBackups() throws {
        let directory = try ProtectedDirectory.make(
            named: "FaceMemoryTest",
            base: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        )
        #if targetEnvironment(simulator)
        // The simulator has no Data Protection, so it never reports a protection
        // class; only the backup exclusion can be checked here.
        let values = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
        #else
        #expect(ProtectedDirectory.isProtected(directory))
        #endif
        try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
    }

    @Test func pageNamesDoNotMentionFacePoints() {
        let script = StyleSheetProvider.patchScript
        #expect(!script.contains("Face points"))
        #expect(!script.contains(FaceMapNote.couldntMap))
        #expect(!script.contains("jawOpen"))
    }

    /// Needs Vision's on-device landmark model: the simulator has no Neural
    /// Engine, so detection returns no face (and a forced CPU pass returns
    /// scrambled points). Runs on a real device only.
    @Test(.enabled(if: !runsOnSimulator, "Vision face landmarks need a real device"))
    func portraitsMapInOrderWithTheRightFlags() async throws {
        let straight = try Self.portrait("portrait_neutral_headshot")
        let tilted = try Self.portrait("photorealistic_head_and")
        let glasses = try Self.portrait("portrait_dark_glasses")
        let turned = try Self.portrait("portrait_head_shoulders_2")
        let teeth = try Self.portrait("portrait_teeth_smile")
        let smile = try Self.portrait("portrait_head_shoulders")

        let straightRig = try await Self.mapped(straight)
        Self.expectOrder(straightRig, "straight")
        #expect(abs(straightRig.rest.tilt) < 10 * .pi / 180)
        #expect(!straightRig.wearsGlasses)
        #expect(!straightRig.teethVisible)
        #expect(FaceRig.headTurnGain(turnRadians: straightRig.rest.turn) == 1)

        let tiltedRig = try await Self.mapped(tilted)
        Self.expectOrder(tiltedRig, "tilted")
        let tilt = abs(tiltedRig.rest.tilt) * 180 / .pi
        #expect(abs(tilt - 20) < 10)

        let glassesRig = try await Self.mapped(glasses)
        Self.expectOrder(glassesRig, "glasses")
        #expect(glassesRig.wearsGlasses)
        #expect(!glassesRig.teethVisible)

        let turnedRig = try await Self.mapped(turned)
        Self.expectOrder(turnedRig, "turned")
        #expect(FaceRig.headTurnGain(turnRadians: turnedRig.rest.turn) < 1)

        let teethRig = try await Self.mapped(teeth)
        Self.expectOrder(teethRig, "teeth")
        #expect(teethRig.teethVisible)
        #expect(!teethRig.wearsGlasses)

        let smileRig = try await Self.mapped(smile)
        Self.expectOrder(smileRig, "smile")
        #expect(!smileRig.teethVisible)
    }

    private static func mapped(_ image: UIImage) async throws -> FaceRig {
        let result = await FaceMapper.map(image)
        return try #require(result.rig)
    }


    private static func expectOrder(_ rig: FaceRig, _ name: String = "") {
        let left = rig.position(of: .leftEyeCenter)
        let right = rig.position(of: .rightEyeCenter)
        let nose = rig.position(of: .noseTip)
        let lips = rig.position(of: .upperLip)
        let chin = rig.position(of: .chin)
        #expect(left != nil && right != nil && nose != nil && lips != nil && chin != nil)
        if let left, let right, let nose, let lips, let chin {
            #expect(left.y < nose.y)
            #expect(right.y < nose.y)
            #expect(nose.y < lips.y, "\(name): nose \(nose) lips \(lips) eyes \(left) \(right) chin \(chin)")
            #expect(lips.y < chin.y)
            #expect(left.x != right.x)
            #expect(min(left.x, right.x) < nose.x && nose.x < max(left.x, right.x))
        }
    }

    private static func portrait(_ name: String) throws -> UIImage {
        try #require(UIImage(named: name))
    }

    private static func frontFace(roll: Double, yaw: Double, id: Int = 0, scale: CGFloat = 1) -> MappedFace {
        func points(_ pairs: [(CGFloat, CGFloat)]) -> [CGPoint] {
            pairs.map { CGPoint(x: 0.5 + ($0.0 - 0.5) * scale, y: 0.5 + ($0.1 - 0.5) * scale) }
        }
        let leftEye = points([(0.58, 0.38), (0.66, 0.38), (0.62, 0.36), (0.62, 0.40)])
        let rightEye = points([(0.34, 0.38), (0.42, 0.38), (0.38, 0.36), (0.38, 0.40)])
        var regions: [FaceRegion: FaceSample] = [
            .leftEye: FaceSample(points: leftEye, confidence: 0.9),
            .rightEye: FaceSample(points: rightEye, confidence: 0.9),
            .leftPupil: FaceSample(points: [CGPoint(x: 0.5 + 0.12 * scale, y: 0.5 - 0.12 * scale)], confidence: 0.9),
            .rightPupil: FaceSample(points: [CGPoint(x: 0.5 - 0.12 * scale, y: 0.5 - 0.12 * scale)], confidence: 0.9),
            .leftEyebrow: FaceSample(points: points([(0.56, 0.30), (0.62, 0.29), (0.68, 0.31)]), confidence: 0.8),
            .rightEyebrow: FaceSample(points: points([(0.32, 0.31), (0.38, 0.29), (0.44, 0.30)]), confidence: 0.8),
            .nose: FaceSample(points: points([(0.50, 0.48), (0.50, 0.56)]), confidence: 0.8),
            .outerLips: FaceSample(points: points([(0.42, 0.66), (0.50, 0.64), (0.58, 0.66), (0.50, 0.70)]), confidence: 0.2),
            .innerLips: FaceSample(points: points([(0.46, 0.66), (0.54, 0.66), (0.50, 0.68)]), confidence: 0.8),
            .faceContour: FaceSample(points: points([
                (0.28, 0.42), (0.30, 0.62), (0.40, 0.78), (0.50, 0.84), (0.60, 0.78), (0.70, 0.62), (0.72, 0.42)
            ]), confidence: 0.9)
        ]
        _ = regions
        return MappedFace(
            id: id,
            bounds: CGRect(x: 0.5 - 0.24 * scale, y: 0.5 - 0.28 * scale, width: 0.48 * scale, height: 0.56 * scale),
            roll: roll,
            yaw: yaw,
            pitch: 0,
            confidence: 0.95,
            regions: regions
        )
    }

    private static func memory(id: Int, savedAt: Date) -> PhotoMemory {
        let face = frontFace(roll: 0, yaw: 0, id: id)
        let rig = FaceRigBuilder.build(from: face, wearsGlasses: false, teethVisible: false)!
        // Each memory is a clearly different photo (flat grey at a distinct
        // brightness); a one-pixel change is correctly read as the same photo.
        var pixels = [UInt8](repeating: 255, count: 8 * 8 * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            pixels[index] = UInt8(min(255, id * 80))
            pixels[index + 1] = UInt8(min(255, id * 80))
            pixels[index + 2] = UInt8(min(255, id * 80))
        }
        let fingerprint = PhotoFingerprint.make(pixels: pixels, width: 8, height: 8)!
        return PhotoMemory(
            fingerprint: fingerprint,
            strength: PhotoMemory.defaultStrength,
            calibration: nil,
            rig: rig,
            savedAt: savedAt
        )
    }

    private static func pattern(size: CGSize, cropped: Bool = false) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            context.fill(CGRect(x: 8, y: 8, width: 24, height: 24))
            UIColor.red.setFill()
            context.fill(CGRect(x: size.width - 36, y: 12, width: 20, height: 40))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 20, y: size.height - 40, width: 50, height: 18))
            if cropped {
                UIColor.green.setFill()
                context.fill(CGRect(x: 0, y: 0, width: size.width * 0.45, height: size.height))
            }
        }
    }

    private static func pose(jaw: Float) -> FacePose {
        var pose = FacePose.neutral
        pose[.jawOpen] = jaw
        return pose
    }

    private static func solid(_ color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { _ in
            color.setFill()
            UIBezierPath(rect: CGRect(x: 0, y: 0, width: 8, height: 8)).fill()
        }
    }

    private static func isRed(_ image: UIImage) -> Bool {
        guard let pixel = PhotoFingerprint.rgbaPixels(of: image)?.bytes, pixel.count >= 3 else { return false }
        return pixel[0] > 200 && pixel[2] < 40
    }

    private static func isBlue(_ image: UIImage) -> Bool {
        guard let pixel = PhotoFingerprint.rgbaPixels(of: image)?.bytes, pixel.count >= 3 else { return false }
        return pixel[2] > 200 && pixel[0] < 40
    }

    private static func encoded(_ image: UIImage, type: UTType, quality: CGFloat) -> Data? {
        guard let cgImage = image.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, cgImage, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func image(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return UIImage(cgImage: image)
    }

    @Test func backToBackUploadsProduceUniqueBytesPreserveMetadataAndScaleDelayByArea() async throws {
        let handler = LocalResourceHandler()
        let frontSource = Self.pattern(size: CGSize(width: 320, height: 240))
        let backSource = Self.pattern(size: CGSize(width: 480, height: 360), cropped: true)
        handler.setFrontSourceImage(frontSource, slot: 0)
        handler.setBackSourceImage(backSource, slot: 0)
        // Skip the full 4032×3024 upscale in unit test while exercising the on-demand upload pipeline,
        // and verify nativeBackCameraJPEG directly on a modest image as well.
        handler.stampBackOnDemand = false

        let front1 = try #require(await handler.prepareUploadPayload(facing: .front, slot: 0, applyHandoffDelay: false))
        let front2 = try #require(await handler.prepareUploadPayload(facing: .front, slot: 0, applyHandoffDelay: false))
        #expect(front1.data != front2.data)

        let frontImg1 = try #require(Self.image(from: front1.data))
        let frontImg2 = try #require(Self.image(from: front2.data))
        let fp1 = try #require(PhotoFingerprint.make(from: frontImg1))
        let fp2 = try #require(PhotoFingerprint.make(from: frontImg2))
        #expect(fp1.exact != fp2.exact)
        #expect(fp1.matches(fp2))
        #expect(PhotoFingerprint.meanAbsoluteDifference(fp1.luma, fp2.luma) < 2.0)

        let back1 = try #require(await handler.prepareUploadPayload(facing: .back, slot: 0, applyHandoffDelay: false))
        let back2 = try #require(await handler.prepareUploadPayload(facing: .back, slot: 0, applyHandoffDelay: false))
        #expect(back1.data != back2.data)

        // Verify EXIF metadata, capture timestamps, and Display P3 wide colour survive on both front and back templates.
        let exifService = EXIFMetadataService()
        let nativeBack1 = try #require(exifService.nativeBackCameraJPEG(from: backSource))
        let nativeBack2 = try #require(exifService.nativeBackCameraJPEG(from: backSource))
        #expect(nativeBack1 != nativeBack2)

        for sampleData in [front1.data, nativeBack1] {
            let src = try #require(CGImageSourceCreateWithData(sampleData as CFData, nil))
            let props = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any])
            let profileName = props[kCGImagePropertyProfileName as String] as? String
            #expect(profileName == "Display P3")
            let exifDict = try #require(props[kCGImagePropertyExifDictionary as String] as? [String: Any])
            #expect((exifDict[kCGImagePropertyExifColorSpace as String] as? Int) == 65535)
            #expect((exifDict[kCGImagePropertyExifPixelXDimension as String] as? Int ?? 0) > 0)
            #expect((exifDict[kCGImagePropertyExifPixelYDimension as String] as? Int ?? 0) > 0)
        }

        let backSrc = try #require(CGImageSourceCreateWithData(nativeBack1 as CFData, nil))
        let backProps = try #require(CGImageSourceCopyPropertiesAtIndex(backSrc, 0, nil) as? [String: Any])
        let backExif = try #require(backProps[kCGImagePropertyExifDictionary as String] as? [String: Any])
        #expect((backExif[kCGImagePropertyExifDateTimeOriginal as String] as? String)?.isEmpty == false)
        #expect((backExif[kCGImagePropertyExifSubsecTimeOriginal as String] as? String)?.isEmpty == false)

        // Verify handoff delay is within 180...420 ms and scales up with pixel area.
        let smallDelay = EXIFMetadataService.uploadHandoffDelayMilliseconds(pixelWidth: 640, pixelHeight: 480, jitterUnit: 0)
        let mediumDelay = EXIFMetadataService.uploadHandoffDelayMilliseconds(pixelWidth: 1920, pixelHeight: 1080, jitterUnit: 0)
        let nativeDelay = EXIFMetadataService.uploadHandoffDelayMilliseconds(pixelWidth: 4032, pixelHeight: 3024, jitterUnit: 0)
        #expect(smallDelay >= 180.0 && smallDelay <= 420.0)
        #expect(mediumDelay > smallDelay)
        #expect(nativeDelay > mediumDelay)
        #expect(nativeDelay <= 420.0)

        // Even with maximum opposing jitter, native sensor photos wait longer than small photos.
        let smallMaxJitter = EXIFMetadataService.uploadHandoffDelayMilliseconds(pixelWidth: 640, pixelHeight: 480, jitterUnit: 1.0)
        let nativeMinJitter = EXIFMetadataService.uploadHandoffDelayMilliseconds(pixelWidth: 4032, pixelHeight: 3024, jitterUnit: -1.0)
        #expect(nativeMinJitter > smallMaxJitter)
    }
}
