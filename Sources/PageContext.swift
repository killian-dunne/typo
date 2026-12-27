import AppKit
import ScreenCaptureKit
import Vision

enum PageContext {
    enum Failure: Error {
        case denied, noRegion, capture, recognition
        var status: String {
            switch self {
            case .denied: return "OCR needs Screen Recording access."
            case .noRegion: return "No nearby area could be verified for OCR."
            case .capture: return "macOS couldn’t capture the nearby text."
            case .recognition: return "Vision couldn’t read the nearby text."
            }
        }
    }

    // Both frames use screen coordinates. The single-window filter takes
    // a source rectangle in points relative to the window's top left.
    static func region(window: CGRect, editor: CGRect) -> CGRect? {
        let visible = editor.intersection(window)
        guard !visible.isNull, visible.width > 0, visible.height > 0 else { return nil }
        let width = min(960, window.width, max(440, visible.width))
        let x = min(max(0, visible.midX - window.minX - width / 2), window.width - width)
        let above = visible.minY - window.minY - 5
        let below = window.maxY - visible.maxY - 5
        let useAbove = above >= 100 || above >= below
        let height = min(360, useAbove ? above : below)
        guard width >= 100, height >= 40 else { return nil }
        return CGRect(x: x, y: useAbove ? above - height : window.height - below,
                      width: width, height: height).integral
    }

    /// Words in the active window next to the field, with their counts.
    @MainActor static func words(near field: Field, in language: Language) async throws -> [String: Int] {
        guard field.surface == .ordinary else { throw Failure.noRegion }
        guard CGPreflightScreenCaptureAccess() else { throw Failure.denied }
        guard let geometry = try? field.pageGeometry(),
              let crop = region(window: geometry.window, editor: geometry.editor) else { throw Failure.noRegion }
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch { throw Failure.capture }
        let matches = content.windows.filter { w in
            w.isOnScreen && w.isActive && w.windowLayer == 0 && w.owningApplication?.processID == field.pid
                && abs(w.frame.minX - geometry.window.minX) <= 1 && abs(w.frame.minY - geometry.window.minY) <= 1
                && abs(w.frame.width - geometry.window.width) <= 1 && abs(w.frame.height - geometry.window.height) <= 1
        }
        guard matches.count == 1, let window = matches.first else { throw Failure.noRegion }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.includeChildWindows = false
        config.ignoreShadowsSingleWindow = true
        config.sourceRect = crop
        let scale = min(2, max(1, CGFloat(filter.pointPixelScale)))
        config.width = Int(crop.width * scale)
        config.height = Int(crop.height * scale)
        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch { throw Failure.capture }
        return try await recognize(image, language)
    }

    // Vision runs outside the main actor. The image and the lines are dropped
    // here. Only word counts stay in memory, for 20 seconds.
    static func recognize(_ image: CGImage, _ language: Language = .english) async throws -> [String: Int] {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = language == .spanish ? ["es-ES", "en-US"] : ["en-US"]
        if language.isOther, let mine = try? request.supportedRecognitionLanguages().first(where: { $0.hasPrefix(language.code == "nb" ? "no" : language.code) }) {
            request.recognitionLanguages = [mine, "en-US"]
        }
        request.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) }
        catch { throw Failure.recognition }
        var counts: [String: Int] = [:]
        for observation in request.results ?? [] {
            guard let text = observation.topCandidates(1).first, text.confidence >= 0.5 else { continue }
            for word in Sentence.words(text.string) { counts[word, default: 0] += 1 }
        }
        return counts
    }

    /// The person's own earlier typos are also on the page, next to many
    /// correct spellings. A name repeats and its "correction" never appears.
    static func isName(_ typed: String, insteadOf replacement: String, in words: [String: Int]) -> Bool {
        words[Sentence.normal(typed), default: 0] >= 2 && words[Sentence.normal(replacement)] == nil
    }
}
