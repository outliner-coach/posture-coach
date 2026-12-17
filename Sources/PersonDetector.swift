import Foundation
import Vision

enum PersonDetector {
    private struct DetectionError: LocalizedError {
        var errorDescription: String? {
            "Mac에서 사진 속 사람을 확인하지 못해 전송하지 않았어요. 다시 검사해 주세요."
        }
    }

    static func containsPerson(_ image: Data) async throws -> Bool {
        try Task.checkCancellation()
        let found = try await Task.detached(priority: .userInitiated) {
            let upperBodies = VNDetectHumanRectanglesRequest()
            upperBodies.upperBodyOnly = true
            let faces = VNDetectFaceRectanglesRequest()
            let handler = VNImageRequestHandler(data: image, options: [:])
            do {
                try handler.perform([upperBodies, faces])
            } catch {
                throw DetectionError()
            }
            // A profile may hide the face, and close framing can crop the torso.
            return upperBodies.results?.isEmpty == false || faces.results?.isEmpty == false
        }.value
        try Task.checkCancellation()
        return found
    }
}
