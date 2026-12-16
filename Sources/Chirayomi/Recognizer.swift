import ChirayomiCore
import AppKit
import Vision

enum Recognizer {
    /// The first recognition by a newly installed version takes macOS about half a minute, so it's done at launch.
    static func warmUp() throws {
        let size = CGSize(width: 400, height: 60)
        guard let context = CGContext(data: nil, width: 400, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setFillColor(.white)
        context.fill(CGRect(origin: .zero, size: size))
        context.textPosition = CGPoint(x: 10, y: 20)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "日本語を読む English", attributes: [.font: NSFont.systemFont(ofSize: 24)])), context)
        guard let image = context.makeImage() else { return }
        // Each set of languages is prepared by itself.
        _ = try lines(in: image, size: size)
        _ = try lines(in: image, size: size, languages: ["en-US"])
    }

    /// The text at a point. `lines` are those the selection refers to.
    static func selection(at point: CGPoint, in image: CGImage, size: CGSize) throws -> (selection: Selection, lines: [TextLine])? {
        let lines = try lines(in: image, size: size)
        guard let selection = Selection(at: point, in: lines) else { return nil }
        // Told to expect both languages, Vision misreads some English ("nas" for "has"). So English is read once more as such.
        let scale = CGFloat(image.width) / size.width
        if let area = selection.englishArea(in: lines)?.insetBy(dx: -8, dy: -8).intersection(CGRect(origin: .zero, size: size)).integral,
           let part = image.cropping(to: area.applying(CGAffineTransform(scaleX: scale, y: scale))) {
            let partSize = CGSize(width: CGFloat(part.width) / scale, height: CGFloat(part.height) / scale)
            let english = try Self.lines(in: part, size: partSize, languages: ["en-US"]).map { $0.offsetBy(dx: area.minX, dy: area.minY) }
            if let better = Selection(at: point, in: english), better.language == .english { return (better, english) }
        }
        return (selection, lines)
    }

    /// Reads horizontal Japanese and English text on this Mac with Apple's Vision framework.
    /// - Parameter size: The size of the captured area in points; boxes are given in it.
    static func lines(in image: CGImage, size: CGSize, languages: [String] = ["ja-JP", "en-US"]) throws -> [TextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Both at once: read as one language only, text in the other turns into nonsense inside the sentence.
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        func points(_ box: CGRect) -> CGRect {
            CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height, width: box.width * size.width, height: box.height * size.height)
        }
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string, whole = points(observation.boundingBox)
            let boxes = text.indices.map { index -> CGRect in
                let range = index..<text.index(after: index)
                return (try? candidate.boundingBox(for: range)).flatMap { $0 }.map { points($0.boundingBox) } ?? whole
            }
            return TextLine(text: text, rawBoxes: boxes, box: whole)
        }
    }
}
