import CoreImage
import Foundation
import ImageIO
import Vision

enum SubjectSelection {
    case absent, ambiguous
    case selected(jpeg: Data, rect: CGRect)
}

enum PersonDetector {
    private struct DetectionError: LocalizedError {
        var errorDescription: String? {
            "Mac에서 검사 영역을 준비하지 못해 사진을 전송하지 않았어요. 다시 검사해 주세요."
        }
    }

    static func select(_ image: Data) async throws -> SubjectSelection {
        try Task.checkCancellation()
        let selection = try await Task.detached(priority: .userInitiated) { () throws -> SubjectSelection in
            let upperBodies = VNDetectHumanRectanglesRequest()
            upperBodies.upperBodyOnly = true
            let faces = VNDetectFaceRectanglesRequest()
            let handler = VNImageRequestHandler(data: image, options: [:])
            do {
                try handler.perform([upperBodies, faces])
            } catch {
                throw DetectionError()
            }
            // Convert Vision's lower-left origin once. All subsequent rectangles use top-left.
            func topLeft(_ observation: VNDetectedObjectObservation) -> CGRect {
                let box = observation.boundingBox
                return CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
            }
            let heads = (faces.results ?? []).map(topLeft)
            let bodies = (upperBodies.results ?? []).map(topLeft)
            guard !heads.isEmpty || !bodies.isEmpty else { return .absent }
            guard let rect = region(faces: heads, bodies: bodies) else { return .ambiguous }
            return try crop(image, rect: rect)
        }.value
        try Task.checkCancellation()
        return selection
    }

    private static let frame = CGRect(x: 0, y: 0, width: 1, height: 1)

    // Apparent size is a proximity cue, not a distance measurement. Require a clear winner.
    private static func dominant(_ boxes: [CGRect]) -> CGRect? {
        func score(_ box: CGRect) -> CGFloat {
            sqrt(box.width * box.height) * (1 - abs(box.midX - 0.5))
        }
        let ranked = boxes.sorted { score($0) > score($1) }
        guard let best = ranked.first, abs(best.midX - 0.5) <= 0.23,
              ranked.count == 1 || score(ranked[1]) < 0.8 * score(best) else { return nil }
        return best
    }

    static func region(faces: [CGRect], bodies: [CGRect]) -> CGRect? {
        let nearbyFaces = faces.filter { $0.width >= 0.09 && $0.height >= 0.15 }
        let nearbyBodies = bodies.filter { $0.width >= 0.23 && $0.height >= 0.42 }
        let face = dominant(nearbyFaces)
        let body = dominant(nearbyBodies)
        // A cropped forehead or a side view can leave only an upper-body detection.
        guard nearbyFaces.isEmpty || face != nil, nearbyBodies.isEmpty || body != nil,
              let anchor = face ?? body else { return nil }
        if let face, let body {
            guard abs(face.midX - body.midX) <= body.width * 0.43,
                  face.maxY >= body.minY - 0.03, face.midY < body.midY else { return nil }
        }

        // Allow shoulder width and the visible chest without expanding to the full scene.
        let center = body?.midX ?? anchor.midX
        let width = min(0.76, max((face?.width ?? 0) * 3.1, (body?.width ?? 0) * 1.08))
        let top = min(anchor.minY - anchor.height * 0.4, body?.minY ?? 1)
        let bottom = max(anchor.minY + anchor.height * 3.6, body?.maxY ?? 0)
        var left = max(0, center - width / 2)
        var right = min(1, center + width / 2)
        // Exclude bystander faces even when too small to qualify as the main subject.
        for other in faces where other != face && other.maxY > top && other.minY < bottom {
            if other.midX < center {
                left = max(left, other.maxX + 0.015)
            } else {
                right = min(right, other.minX - 0.015)
            }
        }
        let margin = face.map { $0.width * 0.67 } ?? anchor.width * 0.4
        guard left <= anchor.midX - margin, right >= anchor.midX + margin else { return nil }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top).intersection(frame)
    }

    static func crop(_ image: Data, rect: CGRect) throws -> SubjectSelection {
        guard !rect.isEmpty, frame.contains(rect), rect != frame else { return .ambiguous }
        guard let source = CGImageSourceCreateWithData(image as CFData, nil),
              let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw DetectionError() }
        let w = CGFloat(original.width), h = CGFloat(original.height)
        let pixels = rect.applying(CGAffineTransform(scaleX: w, y: h)).integral
        guard pixels.width < w || pixels.height < h else { return .ambiguous }
        guard let cropped = original.cropping(to: pixels) else { throw DetectionError() }
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let jpeg = CIContext().jpegRepresentation(of: CIImage(cgImage: cropped),
                                                       colorSpace: CGColorSpaceCreateDeviceRGB(),
                                                       options: [quality: 0.9]) else { throw DetectionError() }
        let actual = CGRect(x: pixels.minX / w, y: pixels.minY / h,
                            width: CGFloat(cropped.width) / w, height: CGFloat(cropped.height) / h)
        return .selected(jpeg: jpeg, rect: actual)
    }
}
