import AppKit

// December 14, 2026 is a Monday. Use the Mac's local time zone.
func scheduleDate(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
    Calendar(identifier: .gregorian).date(from: DateComponents(
        year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

@MainActor
func testSchedule() async throws {
    let schedule = CheckSchedule()
    let monday = scheduleDate(14, 9, 30)
    let friday = scheduleDate(18, 20, 59)
    let saturday = scheduleDate(19, 12, 0)
    let followingMonday = scheduleDate(21, 9, 30)
    assert(schedule.nextAllowed(from: scheduleDate(14, 9, 29)) == monday)
    assert(schedule.nextAllowed(from: monday) == monday)
    assert(schedule.nextAllowed(from: scheduleDate(14, 21, 0)) == scheduleDate(15, 9, 30))
    assert(schedule.nextAllowed(from: friday) == friday)
    assert(schedule.nextAllowed(from: scheduleDate(18, 21, 0)) == followingMonday)
    assert(schedule.nextAllowed(from: saturday) == followingMonday)
    assert(schedule.nextAllowed(from: scheduleDate(20, 9, 30)) == followingMonday)

    // During fall-back, 01:30 PDT has passed but 01:30 PST is still ahead.
    var losAngeles = Calendar(identifier: .gregorian)
    losAngeles.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let sunday = CheckSchedule(weekdays: [1], startMinute: 90, endMinute: 180)
    let iso = ISO8601DateFormatter()
    let repeatedHour = iso.date(from: "2026-11-01T09:10:00Z")!
    let opening = iso.date(from: "2026-11-01T09:30:00Z")!
    assert(sunday.nextAllowed(from: repeatedHour, calendar: losAngeles) == opening)

    var now = friday
    let closing = Monitor(capture: {
        now = scheduleDate(18, 21, 0)
        return Data([3])
    }, analyze: { _, _ in
        fatalError("A capture completed after closing must not be uploaded")
    }, detect: { _ in true }, now: { now }, defaults: nil)
    closing.consent = true
    closing.start(repeating: true)
    try await waitUntil { closing.next == followingMonday }
    assert(now == scheduleDate(18, 21, 0) && closing.running && closing.history.isEmpty)
    closing.stop()

    var captures = 0
    var uploads = 0
    let weekend = Monitor(capture: {
        captures += 1
        return Data([1])
    }, analyze: { _, _ in
        uploads += 1
        return Assessment(factors: [], observation: "확인 어려움", tip: "구도를 조정하세요.")
    }, detect: { _ in true }, now: { saturday }, defaults: nil)
    weekend.consent = true
    weekend.start(repeating: true)
    try await waitUntil { weekend.next == followingMonday }
    assert(captures == 0 && uploads == 0 && weekend.running)
    weekend.checkNow()
    try await waitUntil { weekend.history.count == 1 && weekend.next == followingMonday }
    assert(captures == 1 && uploads == 1 && weekend.running)
    weekend.stop()

    let empty = Monitor(capture: { Data([2]) }, analyze: { _, _ in
        fatalError("An empty frame must not be uploaded")
    }, detect: { _ in false }, now: { monday }, defaults: nil)
    empty.consent = true
    empty.start(repeating: true)
    try await waitUntil { empty.next == monday.addingTimeInterval(600) }
    assert(empty.running && empty.latestPhoto == nil && empty.history.isEmpty)
    assert(empty.events.first?.date == monday && empty.events.first?.reason.isEmpty == false)
    empty.stop()
    empty.checkNow()
    try await waitUntil { !empty.running }
    assert(empty.next == nil && empty.latestPhoto == nil && empty.history.isEmpty)

    // A synthetic gray frame exercises the local Vision detector without a camera.
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 480,
        bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let bytes = bitmap.bitmapData else {
        throw CocoaError(.fileWriteUnknown)
    }
    memset(bytes, 128, bitmap.bytesPerRow * bitmap.pixelsHigh)
    guard let frame = bitmap.representation(using: .jpeg, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    let detected = try await PersonDetector.containsPerson(frame)
    assert(!detected)
}
