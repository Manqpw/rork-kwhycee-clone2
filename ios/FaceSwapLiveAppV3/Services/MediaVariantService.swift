import AVFoundation
import Foundation
import UIKit

/// How far one slot's six prepared copies have got.
///
/// Read by My Media and the floating pill, written by the browser view model
/// as each copy lands. `ready` maps a variant key to the file the page is
/// served from.
nonisolated struct SlotVariants: Equatable, Sendable {
    /// Bumped on every import so a copy from an earlier picture can never be
    /// served against a newer one.
    var generation: Int = 0
    var ready: [String: URL] = [:]
    /// Per-variant progress, 0...1, for the one being made right now.
    var progress: [String: Double] = [:]
    var failed: Set<String> = []
    var isBuilding: Bool = false

    static let empty = SlotVariants()

    var readyCount: Int { ready.count }
    var total: Int { FrameVariant.all.count }
    var isComplete: Bool { readyCount >= total }
    var failedCount: Int { failed.count }
    /// True once a build has stopped with at least one copy that never landed.
    var hasFailures: Bool { !failed.isEmpty && !isBuilding }

    /// The copies to re-run after a failure, in the order the strip shows.
    var failedVariants: [FrameVariant] {
        FrameVariant.all.filter { failed.contains($0.key) && ready[$0.key] == nil }
    }

    /// `4/6`, for a badge.
    var countLabel: String { "\(readyCount)/\(total)" }

    /// Keys of the copies the page can use right now.
    var readyVariants: [FrameVariant] {
        FrameVariant.all.filter { ready[$0.key] != nil }
    }

    /// One figure for a progress ring: finished copies plus the one in flight.
    var overallProgress: Double {
        let inFlight = progress.values.reduce(0, +)
        return min(1, (Double(readyCount) + inFlight) / Double(total))
    }

    func url(for variant: FrameVariant) -> URL? { ready[variant.key] }
}

/// Cuts an import to the six prepared frames.
///
/// Photos are rendered straight away on the concurrent pool; clips go through
/// the same encoder the camera-spec conversion uses, one frame size at a time,
/// so a long clip never holds six encoders open at once. Every copy is a
/// centred cover crop of the source — no stretching, no padding, nothing
/// invented at the edges.
nonisolated final class MediaVariantService: Sendable {
    private let root: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("prepared-frames", isDirectory: true)
        root = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    /// One slot's folder for one generation; older generations are removed.
    func folder(slotKey: String, generation: Int) -> URL {
        let slotDir = root.appendingPathComponent(slotKey, isDirectory: true)
        let dir = slotDir.appendingPathComponent("g\(generation)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Removes every generation of one slot's copies.
    func clear(slotKey: String) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(slotKey, isDirectory: true))
    }

    /// Removes every slot's copies and leaves an empty root behind.
    func clearAll() {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// Drops every generation of a slot except `keeping`.
    func prune(slotKey: String, keeping generation: Int) {
        let slotDir = root.appendingPathComponent(slotKey, isDirectory: true)
        guard let items = try? FileManager.default.contentsOfDirectory(at: slotDir, includingPropertiesForKeys: nil) else { return }
        for item in items where item.lastPathComponent != "g\(generation)" {
            try? FileManager.default.removeItem(at: item)
        }
    }

    /// Moves finished copies into another slot's folder, so a swap or promote
    /// keeps the files while the old slot's folder is freed. Returns the new
    /// locations; a copy that could not be moved is dropped.
    func relocate(_ ready: [String: URL], toSlotKey slotKey: String, generation: Int) -> [String: URL] {
        let dest = folder(slotKey: slotKey, generation: generation)
        var out: [String: URL] = [:]
        for (key, url) in ready {
            let target = dest.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: target)
            if (try? FileManager.default.moveItem(at: url, to: target)) != nil {
                out[key] = target
            }
        }
        return out
    }

    // MARK: - Photos

    /// A centred cover crop of `image` at exactly `variant`'s size.
    nonisolated static func render(_ image: UIImage, to variant: FrameVariant) -> UIImage {
        let target = variant.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { ctx in
            ctx.cgContext.interpolationQuality = .high
            let source = image.size
            guard source.width > 0, source.height > 0 else { return }
            let scale = max(target.width / source.width, target.height / source.height)
            let drawn = CGSize(width: source.width * scale, height: source.height * scale)
            image.draw(in: CGRect(
                x: (target.width - drawn.width) / 2,
                y: (target.height - drawn.height) / 2,
                width: drawn.width,
                height: drawn.height
            ))
        }
    }

    /// Writes photo copies, calling `onVariant` as each file lands (or with
    /// `nil` when one could not be written). `only` limits the run to a few
    /// frames — a retry of the ones that failed — and defaults to all six.
    /// Returns early when the task is cancelled.
    @concurrent
    func renderPhotoVariants(
        _ image: UIImage,
        slotKey: String,
        generation: Int,
        only: [FrameVariant]? = nil,
        onVariant: @Sendable (FrameVariant, URL?) -> Void
    ) async {
        let dir = folder(slotKey: slotKey, generation: generation)
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let order = FrameVariant.renderOrder(for: pixels)
        let wanted = only.map { set in order.filter { set.contains($0) } } ?? order
        for variant in wanted {
            if Task.isCancelled { return }
            let url = dir.appendingPathComponent("\(variant.key).jpg")
            let ok: Bool = autoreleasepool {
                let rendered = Self.render(image, to: variant)
                guard let data = rendered.jpegData(compressionQuality: 0.92) else { return false }
                return (try? data.write(to: url, options: .atomic)) != nil
            }
            onVariant(variant, ok ? url : nil)
        }
    }

    // MARK: - Clips

    /// Bitrate for a copy, scaled from the spec it was converted at by pixel
    /// count, so a 480-line copy is not carrying a 1080-line budget.
    nonisolated static func bitrate(for variant: FrameVariant, base: MediaConversionSpec) -> Int {
        let basePixels = max(1, base.targetWidth * base.targetHeight)
        let scaled = Double(base.targetBitrate) * Double(variant.pixelCount) / Double(basePixels)
        return min(base.targetBitrate, max(1_500_000, Int(scaled)))
    }

    /// Encodes clip copies, one after another, calling `onProgress` as each
    /// one advances and `onVariant` when its file is ready (or with `nil`
    /// when it could not be made). `only` limits the run to a few frames — a
    /// retry of the ones that failed — and defaults to all six.
    ///
    /// An encode that fails is tried once more on its own before it is given
    /// up: most failures here are the encoder being busy or a file-system
    /// hiccup, and a second pass a moment later lands the copy. Stops at the
    /// first cancellation.
    func renderClipVariants(
        source: URL,
        sourceSize: CGSize,
        baseSpec: MediaConversionSpec,
        slotKey: String,
        generation: Int,
        only: [FrameVariant]? = nil,
        converter: MediaConverterService,
        onProgress: @escaping @Sendable (FrameVariant, Double) -> Void,
        onVariant: @escaping @Sendable (FrameVariant, URL?) -> Void
    ) async {
        let dir = folder(slotKey: slotKey, generation: generation)
        let order = FrameVariant.renderOrder(for: sourceSize)
        let wanted = only.map { set in order.filter { set.contains($0) } } ?? order
        for variant in wanted {
            if Task.isCancelled { return }
            var spec = baseSpec
            spec.targetWidth = variant.width
            spec.targetHeight = variant.height
            spec.targetBitrate = Self.bitrate(for: variant, base: baseSpec)
            let url = dir.appendingPathComponent("\(variant.key).mov")
            var ok = false
            for attempt in 0..<Self.clipAttempts {
                if attempt > 0 {
                    try? FileManager.default.removeItem(at: url)
                    onProgress(variant, 0)
                    try? await Task.sleep(for: .milliseconds(400))
                    if Task.isCancelled { return }
                }
                ok = await converter.convertVideoWithProgress(source, spec: spec, outputURL: url) { progress in
                    onProgress(variant, progress)
                }
                if Task.isCancelled { return }
                if ok { break }
            }
            onVariant(variant, ok ? url : nil)
        }
    }

    /// One try and one automatic retry per clip copy.
    static let clipAttempts = 2
}
