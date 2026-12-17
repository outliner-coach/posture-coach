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
    }, detect: mockSelection, now: { now }, defaults: nil)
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
    }, detect: mockSelection, now: { saturday }, defaults: nil)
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
    }, detect: { _ in .absent }, now: { monday }, defaults: nil)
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
    guard case .absent = try await PersonDetector.select(frame) else {
        fatalError("Blank frame was not classified as absent")
    }

    let face = CGRect(x: 0.39, y: 0, width: 0.2, height: 0.32)
    let left = CGRect(x: 0, y: 0.04, width: 0.1, height: 0.2)
    let right = CGRect(x: 0.84, y: 0.07, width: 0.09, height: 0.15)
    let body = CGRect(x: 0.24, y: 0, width: 0.52, height: 1)
    guard let box = PersonDetector.region(faces: [left, face, right], bodies: [body]) else {
        fatalError("The dominant foreground subject should be selected")
    }
    assert(box.contains(face) && !box.intersects(left) && !box.intersects(right))
    assert(PersonDetector.region(faces: [right, left, face], bodies: [body]) == box)
    assert(PersonDetector.region(faces: [left], bodies: []) == nil)
    assert(PersonDetector.region(faces: [face.offsetBy(dx: -0.14, dy: 0),
                                         face.offsetBy(dx: 0.16, dy: 0)], bodies: []) == nil)

    let detachedBody = CGRect(x: 0.24, y: 0.45, width: 0.52, height: 0.55)
    assert(PersonDetector.region(faces: [face], bodies: [detachedBody]) == nil)

    // Only the upper-right quarter is white. A flipped or full-frame crop must fail.
    guard let pattern = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 480,
        bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 640 * 3, bitsPerPixel: 24),
          let pixels = pattern.bitmapData else { throw CocoaError(.fileWriteUnknown) }
    memset(pixels, 0, pattern.bytesPerRow * pattern.pixelsHigh)
    for y in 0..<240 {
        memset(pixels.advanced(by: y * pattern.bytesPerRow + 320 * 3), 255, 320 * 3)
    }
    let quarter = CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
    guard let source = pattern.representation(using: .png, properties: [:]),
          let original = NSBitmapImageRep(data: source) else { throw CocoaError(.fileWriteUnknown) }
    func red(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat {
        guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
            fatalError("Missing RGB sample at (\(x), \(y))")
        }
        return color.redComponent
    }
    let white = red(original, 480, 120)
    assert(white > 0.95, "Upper-right source sample was \(white)")
    assert(red(original, 480, 360) < 0.05 && red(original, 160, 120) < 0.05)
    guard case let .selected(jpeg, rect) = try PersonDetector.crop(source, rect: quarter),
          let cropped = NSBitmapImageRep(data: jpeg) else {
        fatalError("Expected a decodable image crop")
    }
    assert(rect == quarter && jpeg.starts(with: [0xff, 0xd8]))
    assert(cropped.pixelsWide == 320 && cropped.pixelsHigh == 240)
    let sample = red(cropped, 160, 120)
    assert(sample > 0.95, "Expected white crop, got \(sample) from original \(white)")
}
