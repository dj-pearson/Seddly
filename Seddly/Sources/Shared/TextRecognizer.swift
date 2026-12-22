import ImageIO
import UIKit
import Vision

/// On-device text recognition.
enum TextRecognizer {
    /// Reads the text of an image, one observation per line. Throws
    /// `ServiceFailure.unreadableImage` if the image can't be read; an image
    /// without text gives an empty string.
    ///
    /// Runs off the main actor. `perform` is synchronous and `results` is
    /// complete when it returns, so there is no callback that could be missed
    /// or run twice.
    static func text(in image: UIImage) async throws -> String {
        guard let cgImage = image.cgImage else { throw ServiceFailure.unreadableImage }
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(
            cgImage: cgImage, orientation: orientation(image.imageOrientation), options: [:]
        )
        do {
            try handler.perform([request])
        } catch {
            AppLogger.ocr.error("Text recognition failed: \(error.localizedDescription, privacy: .public)")
            throw ServiceFailure.unreadableImage
        }
        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    private static func orientation(_ value: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch value {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
}
