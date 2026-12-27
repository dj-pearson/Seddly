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

    /// Longest side of an image that is read: a full iPhone screenshot stays
    /// sharp, and a huge photo never gets decoded at full size.
    static let maxPixelSize = 3_000

    /// Decodes only a downsampled copy of the image file, so its full size is
    /// never in memory. Used by the Share Extension, which has little.
    static func downsampledImage(at url: URL, maxPixelSize: Int = maxPixelSize) -> UIImage? {
        // Don't keep the full image around once the thumbnail is made.
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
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
