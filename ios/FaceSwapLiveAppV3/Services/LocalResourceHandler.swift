import WebKit
import UIKit

/// Serves the app's prepared media to the page over the `fslvideo` and
/// `fslimage` schemes.
///
/// WebKit calls scheme handlers on the main actor, and every writer of this
/// state (the browser view model) is main-actor too, so the state needs no
/// lock. Only the expensive photo stamping leaves the main actor, and its
/// result comes back here before anything is sent to the page.
///
/// routes:
/// - `fslvideo://front`, `fslvideo://back` — slot 1 clip (ranged reads).
/// - `fslvideo://front2`, `fslvideo://back2` — slot 2 clip; falls back to
///   slot 1, then the other facing, so a clip still being made never 404s.
/// - `fslimage://front`, `fslimage://back` — slot photo, EXIF-stamped at
///   native size; `?i=0|1` (or `?slot=`) picks the sequence slot, and the
///   `front2` / `back2` hosts are shorthand for slot 2.
/// - either scheme with `?v=<frame>` — the prepared copy for that frame
///   from `variantFiles` (plain pixels, cacheable), the original otherwise.
///
/// `buildStateJS` still sends `s.fis` / `s.bis` as data-URLs on purpose: the
/// `fslimage` route serves the stamped native-size file, which is a
/// different thing from the sized preview the page state carries.
final class LocalResourceHandler: NSObject, WKURLSchemeHandler {
    var frontVideoFileURL: URL?
    var backVideoFileURL: URL?
    var frontVideoFileURL2: URL?
    var backVideoFileURL2: URL?
    var frontImageData: Data?
    var backImageData: Data? {
        didSet { invalidateBackTemplate() }
    }

    /// The six prepared copies of each slot, keyed by slot (`front0`, `back1`)
    /// then by frame (`1920x1080`). A `?v=` query on either scheme serves one
    /// of these instead of the slot's original.
    var variantFiles: [String: [String: URL]] = [:]

    /// Source images for on-demand EXIF stamping (especially back native template).
    /// Index 0 = sequence media 1, index 1 = sequence media 2.
    private var frontSourceImages: [UIImage?] = [nil, nil]
    private var backSourceImages: [UIImage?] = [nil, nil]
    var stampBackOnDemand: Bool = true {
        didSet { invalidateBackTemplate() }
    }
    private var activeTasks: Set<ObjectIdentifier> = []
    private var backTemplateCache: [Int: BackTemplateCache] = [:]
    private var backTemplateGeneration: Int = 0
    private let exifService = EXIFMetadataService()

    /// Cached native back-camera sensor-sized image for one sequence slot.
    /// Invalidated by bumping `backTemplateGeneration` whenever back source state changes.
    private struct BackTemplateCache {
        let generation: Int
        let preparedImage: UIImage
    }

    /// Upper bound for a single ranged read so a large video never loads fully into memory.
    private static let maxRangeChunkBytes: UInt64 = 4 * 1024 * 1024

    var videoFileURL: URL? {
        get { frontVideoFileURL ?? backVideoFileURL }
        set {
            frontVideoFileURL = newValue
            backVideoFileURL = newValue
        }
    }

    var frontSourceImage: UIImage? {
        get { frontSourceImages[0] }
        set { frontSourceImages[0] = newValue }
    }

    var backSourceImage: UIImage? {
        get { backSourceImages[0] }
        set {
            backSourceImages[0] = newValue
            invalidateBackTemplate()
        }
    }

    func setFrontSourceImage(_ image: UIImage?, slot: Int) {
        frontSourceImages[max(0, min(1, slot))] = image
    }

    func setBackSourceImage(_ image: UIImage?, slot: Int) {
        backSourceImages[max(0, min(1, slot))] = image
        invalidateBackTemplate()
    }

    func clearAllSourceImages() {
        frontSourceImages = [nil, nil]
        backSourceImages = [nil, nil]
        frontImageData = nil
        backImageData = nil
        invalidateBackTemplate()
    }

    private func invalidateBackTemplate() {
        backTemplateCache.removeAll()
        backTemplateGeneration &+= 1
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        markStarted(urlSchemeTask)

        let method = urlSchemeTask.request.httpMethod?.uppercased() ?? "GET"
        guard let requestURL = urlSchemeTask.request.url else {
            fail(urlSchemeTask, URLError(.badURL))
            return
        }
        let scheme = requestURL.scheme ?? ""

        if scheme == "fslimage" {
            handleImageRequest(urlSchemeTask: urlSchemeTask, requestURL: requestURL, method: method)
            return
        }

        if method == "OPTIONS" {
            guard let response = HTTPURLResponse(
                url: requestURL,
                statusCode: 204,
                httpVersion: "HTTP/1.1",
                headerFields: corsHeaders()
            ) else {
                fail(urlSchemeTask, URLError(.unknown))
                return
            }
            complete(urlSchemeTask, response: response, data: Data())
            return
        }

        let path = (requestURL.host ?? requestURL.path).lowercased()
        var fileURL: URL?
        if path.contains("front2") || path.contains("front-2") {
            fileURL = frontVideoFileURL2 ?? frontVideoFileURL ?? backVideoFileURL
        } else if path.contains("back2") || path.contains("back-2") {
            fileURL = backVideoFileURL2 ?? backVideoFileURL ?? frontVideoFileURL
        } else if path.contains("front") {
            fileURL = frontVideoFileURL ?? backVideoFileURL
        } else if path.contains("back") {
            fileURL = backVideoFileURL ?? frontVideoFileURL
        } else {
            fileURL = frontVideoFileURL ?? backVideoFileURL
        }

        // A prepared copy, when the page asked for one and it exists; the
        // original clip otherwise, so a copy still being made never 404s.
        if let variant = variantFile(for: requestURL, path: path) {
            fileURL = variant
        }

        guard let fileURL else {
            fail(urlSchemeTask, URLError(.fileDoesNotExist))
            return
        }

        let attrs: [FileAttributeKey: Any]
        do {
            attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        } catch {
            fail(urlSchemeTask, URLError(.cannotOpenFile))
            return
        }

        let fileSize = (attrs[.size] as? UInt64) ?? 0
        let mime = mimeType(for: fileURL)
        let rangeHeader = urlSchemeTask.request.value(forHTTPHeaderField: "Range")

        if method == "HEAD" {
            var headers = corsHeaders()
            headers["Content-Type"] = mime
            headers["Content-Length"] = "\(fileSize)"
            headers["Accept-Ranges"] = "bytes"
            guard let response = HTTPURLResponse(
                url: requestURL,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) else {
                fail(urlSchemeTask, URLError(.unknown))
                return
            }
            complete(urlSchemeTask, response: response, data: Data())
            return
        }

        // A zero-byte file (for example a conversion that produced nothing) can satisfy no read.
        // Answer before any unsigned range arithmetic, which would trap on `fileSize - 1`.
        guard fileSize > 0 else {
            if rangeHeader != nil {
                sendUnsatisfiableRange(urlSchemeTask, requestURL: requestURL, fileSize: 0)
            } else {
                var headers = corsHeaders()
                headers["Content-Type"] = mime
                headers["Content-Length"] = "0"
                headers["Accept-Ranges"] = "bytes"
                guard let response = HTTPURLResponse(
                    url: requestURL,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: headers
                ) else {
                    fail(urlSchemeTask, URLError(.zeroByteResource))
                    return
                }
                complete(urlSchemeTask, response: response, data: Data())
            }
            return
        }

        let lastIndex = fileSize - 1

        if let rangeHeader, rangeHeader.hasPrefix("bytes=") {
            let spec = String(rangeHeader.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            let startText = parts.isEmpty ? "" : String(parts[0]).trimmingCharacters(in: .whitespaces)
            let endText = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""

            var start: UInt64 = 0
            var end: UInt64 = lastIndex
            var isValid = true

            if startText.isEmpty {
                // Suffix form "bytes=-N" asks for the trailing N bytes.
                if let suffix = UInt64(endText), suffix > 0 {
                    start = fileSize - min(suffix, fileSize)
                    end = lastIndex
                } else {
                    isValid = false
                }
            } else if let parsedStart = UInt64(startText) {
                start = parsedStart
                end = UInt64(endText).map { min($0, lastIndex) } ?? lastIndex
            } else {
                isValid = false
            }

            guard isValid, start <= lastIndex, end >= start else {
                sendUnsatisfiableRange(urlSchemeTask, requestURL: requestURL, fileSize: fileSize)
                return
            }

            // Serve at most one chunk per response so an open-ended range on a large
            // video never pulls the whole file into memory.
            var length = end - start + 1
            if length > Self.maxRangeChunkBytes {
                length = Self.maxRangeChunkBytes
                end = start + length - 1
            }

            let data: Data
            do {
                let handle = try FileHandle(forReadingFrom: fileURL)
                defer { try? handle.close() }
                try handle.seek(toOffset: start)
                data = try autoreleasepool { try handle.read(upToCount: Int(length)) ?? Data() }
            } catch {
                fail(urlSchemeTask, URLError(.cannotOpenFile))
                return
            }

            var headers = corsHeaders()
            headers["Content-Type"] = mime
            headers["Content-Length"] = "\(data.count)"
            headers["Content-Range"] = "bytes \(start)-\(end)/\(fileSize)"
            headers["Accept-Ranges"] = "bytes"

            guard let response = HTTPURLResponse(
                url: requestURL,
                statusCode: 206,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) else {
                fail(urlSchemeTask, URLError(.unknown))
                return
            }
            complete(urlSchemeTask, response: response, data: data)
            return
        }

        var headers = corsHeaders()
        headers["Content-Type"] = mime
        headers["Content-Length"] = "\(fileSize)"
        headers["Accept-Ranges"] = "bytes"

        guard let response = HTTPURLResponse(
            url: requestURL,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) else {
            fail(urlSchemeTask, URLError(.unknown))
            return
        }

        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            fail(urlSchemeTask, URLError(.cannotOpenFile))
            return
        }
        defer { try? handle.close() }

        guard send(urlSchemeTask, response: response) else { return }

        // Stream in bounded chunks and bail out the moment the page stops the task.
        var remaining = fileSize
        while remaining > 0 {
            let chunkSize = Int(min(remaining, Self.maxRangeChunkBytes))
            guard let chunk = try? autoreleasepool(invoking: { try handle.read(upToCount: chunkSize) }),
                  !chunk.isEmpty else { break }
            guard send(urlSchemeTask, data: chunk) else { return }
            remaining -= UInt64(chunk.count)
        }
        finish(urlSchemeTask)
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        _ = claimCompletion(urlSchemeTask)
    }

    // MARK: - Task lifecycle
    //
    // WKWebView raises an unrecoverable exception when a scheme task receives callbacks
    // after it was stopped, so every reply is gated on the task still being live.

    private func markStarted(_ task: any WKURLSchemeTask) {
        activeTasks.insert(ObjectIdentifier(task as AnyObject))
    }

    private func isRunning(_ task: any WKURLSchemeTask) -> Bool {
        activeTasks.contains(ObjectIdentifier(task as AnyObject))
    }

    /// Retires the task. Returns `false` when it was already stopped or completed.
    private func claimCompletion(_ task: any WKURLSchemeTask) -> Bool {
        activeTasks.remove(ObjectIdentifier(task as AnyObject)) != nil
    }

    @discardableResult
    private func send(_ task: any WKURLSchemeTask, response: HTTPURLResponse) -> Bool {
        guard isRunning(task) else { return false }
        task.didReceive(response)
        return true
    }

    @discardableResult
    private func send(_ task: any WKURLSchemeTask, data: Data) -> Bool {
        guard isRunning(task) else { return false }
        task.didReceive(data)
        return true
    }

    private func finish(_ task: any WKURLSchemeTask) {
        guard claimCompletion(task) else { return }
        task.didFinish()
    }

    private func fail(_ task: any WKURLSchemeTask, _ error: Error) {
        guard claimCompletion(task) else { return }
        task.didFailWithError(error)
    }

    private func complete(_ task: any WKURLSchemeTask, response: HTTPURLResponse, data: Data) {
        guard send(task, response: response) else { return }
        guard send(task, data: data) else { return }
        finish(task)
    }

    private func sendUnsatisfiableRange(_ task: any WKURLSchemeTask, requestURL: URL, fileSize: UInt64) {
        var headers = corsHeaders()
        headers["Content-Range"] = "bytes */\(fileSize)"
        guard let response = HTTPURLResponse(
            url: requestURL,
            statusCode: 416,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) else {
            fail(task, URLError(.unknown))
            return
        }
        complete(task, response: response, data: Data())
    }

    // MARK: - Images

    private func handleImageRequest(urlSchemeTask: any WKURLSchemeTask, requestURL: URL, method: String) {
        if method == "OPTIONS" {
            guard let response = HTTPURLResponse(
                url: requestURL,
                statusCode: 204,
                httpVersion: "HTTP/1.1",
                headerFields: corsHeaders()
            ) else {
                fail(urlSchemeTask, URLError(.unknown))
                return
            }
            complete(urlSchemeTask, response: response, data: Data())
            return
        }

        let path = (requestURL.host ?? requestURL.path).lowercased()
        let isBack = path.contains("back")
        let isFront = path.contains("front")
        let slot = slotIndex(from: requestURL)

        // A prepared copy for the live canvas: plain pixels, no stamping, and
        // cacheable because its URL carries the import generation.
        if let variant = variantFile(for: requestURL, path: path) {
            guard let data = try? Data(contentsOf: variant) else {
                fail(urlSchemeTask, URLError(.fileDoesNotExist))
                return
            }
            var headers = corsHeaders()
            headers["Content-Type"] = "image/jpeg"
            headers["Content-Length"] = "\(data.count)"
            headers["Cache-Control"] = "private, max-age=3600"
            guard let response = HTTPURLResponse(
                url: requestURL,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) else {
                fail(urlSchemeTask, URLError(.unknown))
                return
            }
            complete(urlSchemeTask, response: response, data: data)
            return
        }

        // Stamping a native-size photo is real work, so it happens off the main
        // actor and the reply waits for it. The task may be stopped meanwhile;
        // the lifecycle guards below make that harmless.
        Task {
            let facing: BrowserViewModel.CameraFacing
            if isBack || (!isFront && hasBackSource(slot: slot)) {
                facing = .back
            } else {
                facing = .front
            }

            let payload = await prepareUploadPayload(facing: facing, slot: slot, applyHandoffDelay: true)

            guard isRunning(urlSchemeTask) else { return }
            guard let data = payload?.data else {
                fail(urlSchemeTask, URLError(.fileDoesNotExist))
                return
            }

            var headers = corsHeaders()
            headers["Content-Type"] = "image/jpeg"
            headers["Content-Length"] = "\(data.count)"
            headers["Cache-Control"] = "no-store, no-cache, must-revalidate"
            headers["Pragma"] = "no-cache"

            guard let response = HTTPURLResponse(
                url: requestURL,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) else {
                fail(urlSchemeTask, URLError(.unknown))
                return
            }
            complete(urlSchemeTask, response: response, data: data)
        }
    }

    /// The prepared copy a `?v=` request names, if that copy exists yet.
    private func variantFile(for url: URL, path: String) -> URL? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems,
              let key = items.first(where: { $0.name == "v" })?.value, !key.isEmpty else { return nil }
        let slot: Int
        if path.contains("front2") || path.contains("back2") || path.contains("-2") {
            slot = 1
        } else {
            slot = slotIndex(from: url)
        }
        let facing = path.contains("back") ? "back" : "front"
        guard let file = variantFiles["\(facing)\(slot)"]?[key],
              FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }

    private func slotIndex(from url: URL) -> Int {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else { return 0 }
        if let raw = items.first(where: { $0.name == "i" || $0.name == "slot" })?.value,
           let value = Int(raw) {
            return max(0, min(1, value))
        }
        return 0
    }

    private func hasBackSource(slot: Int) -> Bool {
        let idx = max(0, min(1, slot))
        return backSourceImages[idx] != nil || backSourceImages[0] != nil || backImageData != nil
    }

    /// Re-bakes a fresh upload payload with new photon sensor noise, slight JPEG quality jitter,
    /// preserved EXIF/timestamps/Display P3 wide colour, and a 180–420 ms pixel-area-scaled handoff delay.
    func prepareUploadPayload(
        facing: BrowserViewModel.CameraFacing,
        slot: Int = 0,
        applyHandoffDelay: Bool = true
    ) async -> (data: Data, delayMs: Double)? {
        let startTime = CFAbsoluteTimeGetCurrent()
        let idx = max(0, min(1, slot))

        var result: (data: Data, pixelWidth: Int, pixelHeight: Int)?
        if facing == .back {
            result = await buildBackImageDataOnDemand(slot: idx)
            if result == nil {
                result = await buildFrontImageDataOnDemand(slot: idx)
            }
        } else {
            result = await buildFrontImageDataOnDemand(slot: idx)
            if result == nil {
                result = await buildBackImageDataOnDemand(slot: idx)
            }
        }

        guard let result else { return nil }

        let targetDelayMs = EXIFMetadataService.uploadHandoffDelayMilliseconds(
            pixelWidth: result.pixelWidth,
            pixelHeight: result.pixelHeight
        )

        if applyHandoffDelay {
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
            let remainingMs = max(0.0, targetDelayMs - elapsedMs)
            if remainingMs > 0.5 {
                let ns = UInt64((remainingMs * 1_000_000.0).rounded())
                try? await Task.sleep(nanoseconds: ns)
            }
        }

        return (data: result.data, delayMs: targetDelayMs)
    }

    /// Serves the back-camera JPEG with fresh sensor noise, slight quality jitter, and capture timestamps
    /// taken at the request moment. The upright sensor-sized image is cached per slot so each upload only
    /// pays for the fresh noise pass and JPEG+EXIF bake.
    private func buildBackImageDataOnDemand(slot: Int) async -> (data: Data, pixelWidth: Int, pixelHeight: Int)? {
        let idx = max(0, min(1, slot))
        let source = backSourceImages[idx] ?? backSourceImages[0] ?? backImageData.flatMap { UIImage(data: $0) }
        guard let source else { return nil }

        let exif = exifService
        guard stampBackOnDemand else {
            return await Self.stampFront(source, exif: exif)
        }

        let generation = backTemplateGeneration
        let preparedImage: UIImage
        if let cached = backTemplateCache[idx], cached.generation == generation {
            preparedImage = cached.preparedImage
        } else {
            let prepared = await Self.prepareBackSensorImage(from: source)
            if backTemplateGeneration == generation {
                backTemplateCache[idx] = BackTemplateCache(generation: generation, preparedImage: prepared)
            }
            preparedImage = prepared
        }

        return await Self.bakeBackUpload(from: preparedImage, exif: exif)
    }

    private func buildFrontImageDataOnDemand(slot: Int) async -> (data: Data, pixelWidth: Int, pixelHeight: Int)? {
        let idx = max(0, min(1, slot))
        let source = frontSourceImages[idx] ?? frontSourceImages[0] ?? frontImageData.flatMap { UIImage(data: $0) }
        guard let source else { return nil }
        return await Self.stampFront(source, exif: exifService)
    }

    @concurrent
    nonisolated private static func prepareBackSensorImage(from source: UIImage) async -> UIImage {
        autoreleasepool { EXIFMetadataService.prepareNativeSensorImage(source) }
    }

    @concurrent
    nonisolated private static func bakeBackUpload(
        from preparedImage: UIImage,
        exif: EXIFMetadataService
    ) async -> (data: Data, pixelWidth: Int, pixelHeight: Int)? {
        autoreleasepool {
            guard let data = exif.nativeBackCameraJPEG(from: preparedImage, capturedAt: Date()) else { return nil }
            let w = max(1, Int((preparedImage.size.width * preparedImage.scale).rounded()))
            let h = max(1, Int((preparedImage.size.height * preparedImage.scale).rounded()))
            return (data, w, h)
        }
    }

    @concurrent
    nonisolated private static func stampFront(
        _ source: UIImage,
        exif: EXIFMetadataService
    ) async -> (data: Data, pixelWidth: Int, pixelHeight: Int)? {
        autoreleasepool {
            guard let data = exif.jpegDataWithEXIF(image: source, camera: nil, hardware: nil, capturedAt: Date()) else {
                return nil
            }
            let w = max(1, Int((source.size.width * source.scale).rounded()))
            let h = max(1, Int((source.size.height * source.scale).rounded()))
            return (data, w, h)
        }
    }

    private func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "mov": return "video/quicktime"
        case "m4v": return "video/x-m4v"
        case "mp4": return "video/mp4"
        case "webm": return "video/webm"
        default: return "video/mp4"
        }
    }

    private func corsHeaders() -> [String: String] {
        [
            "Access-Control-Allow-Origin": "*",
            "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
            "Access-Control-Allow-Headers": "*",
            "Access-Control-Max-Age": "86400"
        ]
    }
}
