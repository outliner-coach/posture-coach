import Foundation

private let mockRect = CGRect(x: 0.25, y: 0, width: 0.5, height: 1)

func mockSelection(_ frame: Data) -> SubjectSelection {
    .selected(jpeg: Data(frame.prefix(1)), rect: mockRect)
}

@MainActor
func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<200 {
        if condition() { return }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    assertionFailure("Monitor did not reach the expected state within two seconds")
}

@MainActor
func testMonitor() async throws {
    var now = scheduleDate(14, 10, 0)
    let image = Data([1, 2, 3])
    let secondImage = Data([4, 5, 6])
    var pendingAnalysis: CheckedContinuation<Assessment, Never>?
    var sentImage: Data?
    let result = Assessment(factors: [
        Factor(title: "머리 기울기", score: 100, reason: "수평입니다."),
        Factor(title: "어깨 균형", score: 100, reason: "높이가 비슷합니다.")
    ], observation: "어깨 높이가 비슷합니다.", tip: "편안하게 앉으세요.")
    var captures = 0
    var analyses = 0
    let monitor = Monitor(capture: {
        captures += 1
        return captures == 1 ? image : secondImage
    }, analyze: { data, model in
        assert(model == "google/gemini-3.8-flash")
        sentImage = data
        analyses += 1
        if analyses == 2 {
            return await withCheckedContinuation { pendingAnalysis = $0 }
        }
        return result
    }, detect: mockSelection, now: { now }, defaults: nil)

    assert(!monitor.running && monitor.next == nil)
    monitor.start(repeating: true)
    await Task.yield()
    assert(!monitor.running && captures == 0 && analyses == 0)

    monitor.consent = true
    monitor.checkNow()
    monitor.start(repeating: true)
    try await waitUntil { !monitor.running && monitor.history.count == 1 }
    assert(captures == 1 && analyses == 1 && monitor.next == nil)
    assert(sentImage == Data([1]) && monitor.latestPhoto == image && monitor.subjectRect == mockRect)
    assert(monitor.currentEntry?.id == monitor.history.first?.id)

    monitor.start(repeating: true)
    try await waitUntil { pendingAnalysis != nil }
    assert(sentImage == Data([4]) && monitor.latestPhoto == secondImage && monitor.subjectRect == mockRect)
    assert(monitor.currentEntry == nil && monitor.history.count == 1)
    monitor.checkNow()
    assert(captures == 2 && analyses == 2)
    pendingAnalysis?.resume(returning: result)
    try await waitUntil { monitor.history.count == 2 && monitor.next != nil }
    assert(monitor.currentEntry?.id == monitor.history.first?.id)
    assert(monitor.running && captures == 2 && analyses == 2)
    assert(monitor.next == now.addingTimeInterval(600))
    now = now.addingTimeInterval(60)
    monitor.checkNow()
    assert(monitor.next == nil && monitor.latestPhoto == nil && monitor.currentEntry == nil)
    try await waitUntil { monitor.history.count == 3 && monitor.next != nil }
    assert(monitor.running && captures == 3 && analyses == 3)
    assert(monitor.next == now.addingTimeInterval(600))
    monitor.consent = false
    assert(!monitor.running && monitor.next == nil)
    assert(monitor.latestPhoto == nil && monitor.subjectRect == nil)

    var ambiguous = true
    let group = Monitor(capture: { image }, analyze: { data, _ in
        assert(!ambiguous && data == Data([1]))
        return result
    }, detect: { ambiguous ? .ambiguous : mockSelection($0) }, now: { now }, defaults: nil)
    group.consent = true
    group.start(repeating: true)
    try await waitUntil { group.next == now.addingTimeInterval(600) }
    assert(group.running && group.phase.contains("대상 불명확") && group.history.isEmpty)
    assert(group.latestPhoto == nil && group.subjectRect == nil && group.error == nil)
    ambiguous = false
    group.checkNow()
    try await waitUntil { group.next != nil && group.history.count == 1 }
    assert(group.latestPhoto == image && group.subjectRect == mockRect)
    group.stop()

    // Simulate a camera that still delivers a frame after the user stops.
    var pending: CheckedContinuation<Data, Never>?
    let delayed = Monitor(capture: {
        await withCheckedContinuation { pending = $0 }
    }, analyze: { _, _ in
        assertionFailure("A cancelled capture must never be sent for analysis")
        return result
    }, detect: mockSelection, now: { now }, defaults: nil)
    delayed.consent = true
    delayed.start(repeating: true)
    try await waitUntil { pending != nil }
    delayed.stop()
    pending?.resume(returning: image)
    try await Task.sleep(nanoseconds: 20_000_000)
    assert(!delayed.running && delayed.next == nil && delayed.history.isEmpty)
    assert(delayed.latestPhoto == nil && delayed.currentEntry == nil)

    let failed = Monitor(capture: { image }, analyze: { _, _ in
        throw URLError(.notConnectedToInternet)
    }, detect: mockSelection, now: { now }, defaults: nil)
    failed.consent = true
    failed.start(repeating: false)
    try await waitUntil { !failed.running && failed.error != nil }
    assert(failed.history.isEmpty && failed.next == nil)
    assert(failed.latestPhoto == image && failed.currentEntry == nil)
    failed.clearPhoto()
    assert(failed.latestPhoto == nil && failed.subjectRect == nil)

    var photos = [image, secondImage]
    var requests: [Data] = []
    let periodic = Monitor(capture: { photos.removeFirst() }, analyze: { data, _ in
        requests.append(data)
        throw Gemini.Failure.timeout
    }, detect: mockSelection, now: { now }, defaults: nil)
    periodic.consent = true
    periodic.start(repeating: true)
    try await waitUntil { periodic.next != nil }
    assert(periodic.running && periodic.next == now.addingTimeInterval(600))
    assert(periodic.error == Gemini.Failure.timeout.localizedDescription)
    assert(periodic.history.isEmpty && requests == [Data([1])])
    now = now.addingTimeInterval(60)
    periodic.checkNow()
    assert(periodic.error == nil && periodic.next == nil)
    try await waitUntil { periodic.next != nil }
    assert(periodic.running && periodic.next == now.addingTimeInterval(600))
    assert(periodic.error != nil && requests == [Data([1]), Data([4])])
    periodic.stop()

    let stopCases: [(Gemini.Failure, Bool)] = [(.timeout, false), (.authentication, true)]
    for (failure, repeating) in stopCases {
        let stopped = Monitor(capture: { image }, analyze: { _, _ in throw failure },
                              detect: mockSelection, now: { now }, defaults: nil)
        stopped.consent = true
        stopped.start(repeating: repeating)
        try await waitUntil { !stopped.running }
        assert(stopped.error == failure.localizedDescription && stopped.next == nil)
    }

    var pendingMiss: CheckedContinuation<Void, Never>?
    var attempts = 0
    let missed = Monitor(capture: { image }, analyze: { _, _ in
        attempts += 1
        if attempts == 1 {
            await withCheckedContinuation { pendingMiss = $0 }
            throw Gemini.Failure.noPerson
        }
        if attempts == 2 { throw Gemini.Failure.targetAmbiguous }
        return result
    }, detect: mockSelection, now: { now }, defaults: nil)
    missed.consent = true
    missed.start(repeating: true)
    try await waitUntil { pendingMiss != nil }
    assert(missed.latestPhoto == image)
    missed.clearPhoto()
    pendingMiss?.resume()
    try await waitUntil { missed.next == now.addingTimeInterval(600) }
    assert(missed.running && missed.history.isEmpty && missed.events.first?.reason.contains("Gemini") == true)
    missed.checkNow()
    try await waitUntil { missed.next == now.addingTimeInterval(600) }
    assert(missed.events.first?.reason.contains("Gemini 검사 대상 불명확") == true)
    assert(missed.running && missed.history.isEmpty && missed.latestPhoto == nil && missed.subjectRect == nil)
    missed.checkNow()
    try await waitUntil { missed.next != nil && missed.history.count == 1 }
    assert(attempts == 3 && missed.running)
    missed.stop()

    // A frame arriving after lock must be discarded, even if the camera ignores cancellation.
    var lateFrame: CheckedContinuation<Data, Never>?
    var frames = 0
    let locked = Monitor(capture: {
        frames += 1
        if frames == 1 { return await withCheckedContinuation { lateFrame = $0 } }
        return secondImage
    }, analyze: { data, _ in
        assert(data == Data([4]))
        return result
    }, detect: mockSelection, now: { now }, defaults: nil)
    locked.consent = true
    locked.start(repeating: true)
    try await waitUntil { lateFrame != nil }
    locked.setPaused(true, reason: "화면 잠금")
    assert(locked.running && locked.paused && locked.events.first?.date == now)
    lateFrame?.resume(returning: image)
    locked.checkNow()
    now = scheduleDate(19, 12, 0)
    locked.setPaused(false, reason: "잠금 해제")
    try await waitUntil { locked.next == scheduleDate(21, 9, 30) }
    assert(!locked.paused && frames == 1 && locked.history.isEmpty)
    locked.setPaused(true, reason: "잠자기")
    now = scheduleDate(21, 10, 30)
    locked.setPaused(false, reason: "깨우기")
    try await waitUntil { locked.history.count == 1 && locked.next != nil }
    assert(frames == 2 && locked.next == now.addingTimeInterval(600))
    locked.setPaused(true, reason: "화면 잠금")
    locked.stop()
    locked.setPaused(false, reason: "잠금 해제")
    assert(!locked.running && locked.next == nil)

    // An isolated suite simulates reopening the app before the next scheduled check.
    let suite = "PostureCoachTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var restoredCaptures = 0
    func reopen() -> Monitor {
        Monitor(capture: {
            restoredCaptures += 1
            return image
        }, analyze: { _, _ in result }, detect: mockSelection, now: { now }, defaults: defaults)
    }
    let original = reopen()
    original.consent = true
    original.checkNow()
    try await waitUntil { !original.running }
    assert(!reopen().running)
    original.minutes = 15
    original.start(repeating: true)
    try await waitUntil { original.next == now.addingTimeInterval(900) }
    let restored = reopen()
    try await waitUntil { restored.running && restored.next == original.next }
    assert(restored.consent && restored.minutes == 15 && restoredCaptures == 2)
    assert(restored.latestPhoto == nil && restored.history.isEmpty)
    restored.setPaused(true, reason: "화면 잠금")
    restored.checkNow()
    assert(restored.paused && restored.next == nil)
    restored.setPaused(false, reason: "잠금 해제")
    try await waitUntil { restored.next == original.next }
    assert(restoredCaptures == 2)
    original.stop()
    restored.stop()
    let stopped = reopen()
    assert(!stopped.running && stopped.events.first?.date == now)
    stopped.consent = true
    stopped.start(repeating: true)
    try await waitUntil { stopped.next != nil }
    stopped.consent = false
    let revoked = reopen()
    assert(!revoked.running && !revoked.consent && revoked.next == nil)

    // Never fall back to the default hours for an unreadable schedule.
    revoked.consent = true
    revoked.start(repeating: true)
    try await waitUntil { revoked.next != nil }
    defaults.set(Data([0xFF]), forKey: "checkSchedule")
    let invalid = reopen()
    assert(!invalid.running && !invalid.consent && invalid.next == nil)
    revoked.stop()
}
