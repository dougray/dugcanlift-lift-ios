import CoreGraphics
import ImageIO
import Vision

// TEMPORARY. Delete this file and `import LiftPhotoText` where
// `VisionRecipeReader` is used once LiftKit 1.21.0's `LiftPhotoText` product
// lands (LIFT superproject, `docs/superpowers/plans/2026-11-12-recime-1-photo-import.md`,
// Task 2): this is its documented interface, built here so the screen could
// be wired before the kit was pushed.

/// Reads a picture's text on the device with Vision: accurate level,
/// language correction on, the system's languages. No network, no
/// entitlement, no permission.
enum VisionRecipeReader {

    /// One picture's blocks of lines, in reading order. A new block starts
    /// where the gap above a line is larger than the median line height.
    static func blocks(in image: CGImage, orientation: CGImagePropertyOrientation = .up) async throws -> [[String]] {
        let observations: [VNRecognizedTextObservation] = try await withCheckedThrowingContinuation { done in
            let request = VNRecognizeTextRequest { request, error in
                if let error { done.resume(throwing: error); return }
                done.resume(returning: request.results as? [VNRecognizedTextObservation] ?? [])
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            do {
                try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
            } catch {
                done.resume(throwing: error)
            }
        }
        let lines = observations.compactMap { observation -> (text: String, box: CGRect)? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            return (text, observation.boundingBox)
        }
        guard !lines.isEmpty else { return [] }
        let heights = lines.map(\.box.height).sorted()
        let median = heights[heights.count / 2]
        var blocks: [[String]] = [[]]
        var previous: CGRect?
        for line in lines {
            // Vision's boxes are normalized with the origin at the bottom left.
            if let previous, previous.minY - line.box.maxY > median, !(blocks.last ?? []).isEmpty {
                blocks.append([])
            }
            blocks[blocks.count - 1].append(line.text)
            previous = line.box
        }
        return blocks
    }

    /// Every picture, in order, joined by the kit's rule.
    static func text(from images: [(CGImage, CGImagePropertyOrientation)]) async throws -> String {
        var pictures: [[[String]]] = []
        for (image, orientation) in images.prefix(PhotoRecipeText.maxPictures) {
            pictures.append(try await blocks(in: image, orientation: orientation))
        }
        return PhotoRecipeText.join(pictures)
    }
}
