import AVFoundation
import CoreImage
import Foundation
import ImageIO

enum Camera {
    struct OutsideSchedule: Error {}

    static func check(_ schedule: CheckSchedule?, at date: Date = Date()) throws {
        if let schedule, schedule.nextAllowed(from: date) != date { throw OutsideSchedule() }
    }

    static func capture(schedule: CheckSchedule? = nil) async throws -> Data {
        try Task.checkCancellation()
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw CameraError.permission
        }
        try Task.checkCancellation()
        try check(schedule)
        let shot = Snapshot()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                shot.begin(continuation, schedule: schedule)
            }
        } onCancel: {
            shot.cancel()
        }
    }
}

private enum CameraError: LocalizedError {
    case permission, missing, unavailable, timeout, encoding

    var errorDescription: String? {
        switch self {
        case .permission:
            return "시스템 설정 → 개인정보 보호 및 보안 → 카메라에서 Posture Coach를 허용해 주세요."
        case .missing:
            return "내장 카메라를 찾지 못했어요. MacBook 덮개를 열어 주세요."
        case .unavailable:
            return "내장 카메라를 시작할 수 없어요. 카메라를 사용 중인 다른 앱을 확인해 주세요."
        case .timeout:
            return "카메라 응답 시간이 초과됐어요. 잠시 후 다시 시도해 주세요."
        case .encoding:
            return "촬영한 사진을 변환하지 못했어요. 다시 시도해 주세요."
        }
    }
}

// Session setup, frame delivery and teardown share one serial queue.
private final class Snapshot: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "PostureCoach.snapshot")
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private var firstFrame: CMTime?

    // Never wait for AVFoundation on this queue. It owns the continuation.
    private let state = DispatchQueue(label: "PostureCoach.snapshot.state")
    private var continuation: CheckedContinuation<Data, Error>?
    private var cancelled = false
    private var active: Bool { state.sync { continuation != nil } }

    func cancel() {
        state.async {
            self.cancelled = true
            self.abort(CancellationError())
        }
    }

    private func abort(_ error: Error) {
        guard let continuation else { return }
        self.continuation = nil
        queue.async { self.stop() }
        continuation.resume(throwing: error)
    }

    func begin(_ result: CheckedContinuation<Data, Error>, schedule: CheckSchedule?) {
        state.sync {
            continuation = result
            if cancelled { abort(CancellationError()) }
        }
        state.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.abort(CameraError.timeout)
        }
        queue.async { [self] in
            guard active else { return }
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
            else { return finish(.failure(CameraError.missing)) }
            guard let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input)
            else { return finish(.failure(CameraError.unavailable)) }
            session.addInput(input)
            if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            guard session.canAddOutput(output) else { return finish(.failure(CameraError.unavailable)) }
            session.addOutput(output)
            output.setSampleBufferDelegate(self, queue: queue)
            guard active else { return stop() }
            do { try Camera.check(schedule) }
            catch { return finish(.failure(error)) }
            session.startRunning()
            guard active else { return stop() }
            if !session.isRunning { finish(.failure(CameraError.unavailable)) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard active else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(buffer)
        guard let firstFrame else {
            self.firstFrame = time
            return
        }
        // Allow autoexposure to settle before selecting a single frame.
        guard (time - firstFrame).seconds >= 0.65,
              let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        let photo = CIImage(cvPixelBuffer: pixels)
        let scale = min(1, 960 / max(photo.extent.width, photo.extent.height))
        let reduced = photo.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let jpeg = CIContext().jpegRepresentation(of: reduced, colorSpace: CGColorSpaceCreateDeviceRGB(),
                                                        options: [quality: 0.8])
        else { return finish(.failure(CameraError.encoding)) }
        finish(.success(jpeg))
    }

    private func finish(_ result: Result<Data, Error>) {
        stop()
        state.sync {
            guard let continuation else { return }
            self.continuation = nil
            continuation.resume(with: result)
        }
    }

    private func stop() {
        output.setSampleBufferDelegate(nil, queue: nil)
        if session.isRunning { session.stopRunning() }
    }
}
