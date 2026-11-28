import CoreGraphics
import Foundation
import UIKit
import Vision

/// The 76-point pass. Runs on the same upright copy the face finder uses.
nonisolated struct FaceMapResult: Sendable {
    /// Every face found, largest first.
    var faces: [MappedFace]
    /// The face the rig was built on: the largest one, or nil when none was found.
    var primary: MappedFace?
    /// A fresh rig for `primary`, with no nudges; nil when there is no primary.
    var rig: FaceRig?
    /// Identifies the photo so its nudges and strength survive a re-import.
    var fingerprint: PhotoFingerprint?
    /// A short reason when the map is unusable (no face, too small, …).
    var note: String?
}

nonisolated enum FaceMapper {
    /// Long side the still is reduced to before detection. Faces survive this
    /// comfortably and it keeps the work under a frame or two.
    private static let workingLongSide: CGFloat = 1024

    /// Redraws the still upright at a small size so orientation metadata can
    /// never flip the result. The upright copy detection runs on.
    static func uprightCopy(of image: UIImage) -> CGImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let longest = max(size.width, size.height)
        let scale = min(1, workingLongSide / longest)
        let target = CGSize(
            width: max(1, (size.width * scale).rounded()),
            height: max(1, (size.height * scale).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let drawn = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return drawn.cgImage
    }

    /// Finds faces on an upright copy of `image` and builds a rig for the
    /// largest one. Never throws: a photo with no usable face comes back with
    /// empty `faces`, no `rig`, and a `note` saying why. Positions in the
    /// result are normalised to the upright copy (0...1, y down).
    @concurrent
    static func map(_ image: UIImage) async -> FaceMapResult {
        guard let cgImage = uprightCopy(of: image) else {
            return FaceMapResult(faces: [], note: FaceMapNote.noFace)
        }
        let faces = detectResilient(in: cgImage)
        guard let primary = FacePicker.largestUpright(among: faces) else {
            return FaceMapResult(faces: faces, note: FaceMapNote.noFace)
        }
        // A small face is where the landmarks are weakest: re-read it through
        // a zoomed crop and fold the sharper points back over the first pass.
        let refined = refinedFace(primary, in: cgImage)
        let merged = refined.map { Self.merged(primary: primary, refinement: $0) } ?? primary
        let pixels = PhotoFingerprint.rgbaPixels(of: UIImage(cgImage: cgImage))
        let grey = pixels.map { FaceFlags.luma(of: $0.bytes, width: $0.width, height: $0.height) } ?? []
        let glasses = wearsGlasses(face: merged, grey: grey, width: cgImage.width, height: cgImage.height)
        let teeth = showsTeeth(face: merged, grey: grey, width: cgImage.width, height: cgImage.height)
        guard let rig = FaceRigBuilder.build(from: merged, wearsGlasses: glasses, teethVisible: teeth) else {
            return FaceMapResult(faces: faces, primary: merged, note: FaceMapNote.couldntMap)
        }
        return FaceMapResult(
            faces: faces,
            primary: merged,
            rig: rig,
            fingerprint: PhotoFingerprint.make(from: image),
            note: nil
        )
    }

    /// The detection ladder: the plain pass first, then one retry on a
    /// doubled-resolution copy when it finds nothing. Landmarks come back in
    /// normalised coordinates, which a uniform rescale does not move — so the
    /// retry's answers land in the same space for free. Costs nothing when
    /// the first pass already saw the face.
    private static func detectResilient(in image: CGImage) -> [MappedFace] {
        let faces = detect(in: image)
        if !faces.isEmpty { return faces }
        let wide = CGSize(width: image.width * 2, height: image.height * 2)
        guard wide.width <= 8192, wide.height <= 8192,
              let context = CGContext(
                data: nil,
                width: Int(wide.width),
                height: Int(wide.height),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return faces }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: wide))
        guard let upscaled = context.makeImage() else { return faces }
        return detect(in: upscaled)
    }

    /// Re-reads a small face through a padded, doubled crop, where the
    /// landmark model sees it far larger. Points come back normalised to the
    /// crop and are mapped back into the full image's space.
    private static func refinedFace(_ face: MappedFace, in image: CGImage) -> MappedFace? {
        let box = face.bounds
        guard min(box.width, box.height) < 0.25 else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        guard size.width > 0, size.height > 0 else { return nil }
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let padded = box.insetBy(dx: -box.width * 0.6, dy: -box.height * 0.6)
            .intersection(unit)
        guard !padded.isNull, !padded.isEmpty else { return nil }

        // The crop is taken in pixels, y-down — the space `bounds` already lives in.
        let pixelRect = CGRect(
            x: padded.minX * size.width,
            y: padded.minY * size.height,
            width: padded.width * size.width,
            height: padded.height * size.height
        ).integral.intersection(CGRect(origin: .zero, size: size))
        guard pixelRect.width >= 8, pixelRect.height >= 8,
              let cropped = image.cropping(to: pixelRect) else { return nil }
        let candidates = detect(in: cropped)
        guard let zoomed = FacePicker.largestUpright(among: candidates) else { return nil }
        let cropSpace = CGRect(
            x: pixelRect.minX / size.width,
            y: pixelRect.minY / size.height,
            width: pixelRect.width / size.width,
            height: pixelRect.height / size.height
        )
        return zoomed.translated(through: cropSpace)
    }

    /// The two passes folded together. Where both read the same number of
    /// points in a region, the point lands on the confidence-weighted mean;
    /// where they disagree on count, the more confident pass's region is
    /// taken whole. Nothing is invented: only what both passes saw is used.
    static func merged(primary: MappedFace, refinement: MappedFace) -> MappedFace {
        var regions = primary.regions
        for (region, refined) in refinement.regions {
            guard let base = regions[region] else { continue }
            guard base.points.count == refined.points.count else {
                if refined.confidence > base.confidence { regions[region] = refined }
                continue
            }
            let weight = refined.confidence / max(0.0001, refined.confidence + base.confidence)
            let points = zip(base.points, refined.points).map { a, b in
                CGPoint(x: a.x + (b.x - a.x) * CGFloat(weight), y: a.y + (b.y - a.y) * CGFloat(weight))
            }
            let confidence = base.confidence + (refined.confidence - base.confidence) * weight
            regions[region] = FaceSample(points: points, confidence: max(base.confidence, confidence))
        }
        var merged = primary
        merged.regions = regions
        merged.confidence = max(primary.confidence, refinement.confidence)
        return merged
    }

    private static func detect(in image: CGImage) -> [MappedFace] {
        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        if VNDetectFaceLandmarksRequest.revision(VNDetectFaceLandmarksRequestRevision3, supportsConstellation: .constellation76Points) {
            request.constellation = .constellation76Points
        }
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let size = CGSize(width: image.width, height: image.height)
        return (request.results ?? []).enumerated().compactMap { index, face in
            mapped(face, index: index, imageSize: size)
        }
    }

    private static func mapped(_ face: VNFaceObservation, index: Int, imageSize: CGSize) -> MappedFace? {
        guard let landmarks = face.landmarks else { return nil }
        var regions: [FaceRegion: FaceSample] = [:]
        func store(_ region: FaceRegion, _ sample: VNFaceLandmarkRegion2D?) {
            guard let sample, sample.pointCount > 0 else { return }
            let points = imagePoints(sample, box: face.boundingBox)
            guard !points.isEmpty else { return }
            regions[region] = FaceSample(points: points, confidence: confidence(of: sample, fallback: face.confidence))
        }
        store(.faceContour, landmarks.faceContour)
        store(.leftEye, landmarks.leftEye)
        store(.rightEye, landmarks.rightEye)
        store(.leftEyebrow, landmarks.leftEyebrow)
        store(.rightEyebrow, landmarks.rightEyebrow)
        store(.nose, landmarks.nose)
        store(.noseCrest, landmarks.noseCrest)
        store(.medianLine, landmarks.medianLine)
        store(.outerLips, landmarks.outerLips)
        store(.innerLips, landmarks.innerLips)
        store(.leftPupil, landmarks.leftPupil)
        store(.rightPupil, landmarks.rightPupil)
        guard !regions.isEmpty else { return nil }
        let box = face.boundingBox
        return MappedFace(
            id: index,
            bounds: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height),
            roll: face.roll?.doubleValue ?? 0,
            yaw: face.yaw?.doubleValue ?? 0,
            pitch: face.pitch?.doubleValue ?? 0,
            confidence: face.confidence,
            regions: regions
        )
    }

    /// Landmark points are in the face box, origin at its lower left.
    private static func imagePoints(_ region: VNFaceLandmarkRegion2D, box: CGRect) -> [CGPoint] {
        let pointer = region.normalizedPoints
        return (0..<region.pointCount).map { index in
            let point = pointer[index]
            let x = box.minX + CGFloat(point.x) * box.width
            let yFromBottom = box.minY + CGFloat(point.y) * box.height
            return CGPoint(x: x, y: 1 - yFromBottom)
        }
    }

    private static func confidence(of region: VNFaceLandmarkRegion2D, fallback: Float) -> Float {
        guard let estimates = region.precisionEstimatesPerPoint, !estimates.isEmpty else { return fallback }
        let total = estimates.reduce(Float(0), +)
        return total / Float(estimates.count)
    }

    private static func wearsGlasses(face: MappedFace, grey: [UInt8], width: Int, height: Int) -> Bool {
        let eyes = (face.sample(.leftEye)?.points ?? []) + (face.sample(.rightEye)?.points ?? [])
        guard let eyeBox = bounds(of: eyes) else { return false }
        let padY = max(0.012, eyeBox.height * 1.1)
        let padX = max(0.01, eyeBox.width * 0.04)
        let band = eyeBox.insetBy(dx: -padX, dy: -padY)
        return FaceFlags.wearsGlasses(luma: grey, width: width, height: height, eyeBand: band)
    }

    private static func showsTeeth(face: MappedFace, grey: [UInt8], width: Int, height: Int) -> Bool {
        let inner = face.sample(.innerLips)?.points ?? []
        let outer = face.sample(.outerLips)?.points ?? []
        let mouth = bounds(of: inner.isEmpty ? outer : inner)
        guard let mouth else { return false }
        let opening = (inner.map(\.y).max() ?? 0) - (inner.map(\.y).min() ?? 0)
        return FaceFlags.teethVisible(
            luma: grey,
            width: width,
            height: height,
            mouth: mouth,
            opening: opening,
            faceHeight: max(0.05, face.bounds.height)
        )
    }

    private static func bounds(of points: [CGPoint]) -> CGRect? {
        guard let minX = points.map(\.x).min(),
              let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(),
              let maxY = points.map(\.y).max(),
              maxX > minX, maxY > minY
        else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
