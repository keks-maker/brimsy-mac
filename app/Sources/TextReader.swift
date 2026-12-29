import Vision

/// Liest den Text aus einem kopierten Bild, nur auf diesem Mac (Vision).
enum TextReader {
    /// Zeilen von oben nach unten; `nil`, wenn das Lesen misslang.
    static func lines(_ path: String, done: @escaping ([String]?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            let handler = VNImageRequestHandler(url: URL(fileURLWithPath: path))
            let lines: [String]?
            do {
                try handler.perform([request])
                lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            } catch {
                lines = nil
            }
            DispatchQueue.main.async { done(lines) }
        }
    }
}
