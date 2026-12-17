import AppKit
import UserNotifications

@MainActor
final class Monitor: ObservableObject {
    struct Entry: Identifiable {
        let id = UUID()
        let date = Date()
        let result: Assessment
    }

    @Published var consent = false {
        didSet {
            if !consent {
                finish(reason: "사진 전송 동의 해제")
                clearPhoto()
            }
        }
    }
    @Published var minutes = 10
    @Published var schedule: CheckSchedule {
        didSet {
            if let data = try? JSONEncoder().encode(schedule) {
                defaults?.set(data, forKey: Self.scheduleKey)
            }
        }
    }
    @Published var model = "google/gemini-3.8-flash"
    @Published private(set) var hasKeyFile: Bool
    @Published private(set) var history: [Entry] = []
    @Published private(set) var latestPhoto: Data?
    @Published private(set) var subjectRect: CGRect?
    @Published private(set) var currentEntry: Entry?
    @Published private(set) var next: Date?
    @Published private(set) var error: String?
    @Published private(set) var phase = "정지됨"
    @Published private(set) var running = false
    @Published private(set) var notifications = false
    @Published private(set) var notificationIssue: String?
    private let capture: (() async throws -> Data)?
    private let analyze: (Data, String) async throws -> Assessment
    private let detect: (Data) async throws -> SubjectSelection
    private let now: () -> Date
    private static let scheduleKey = "checkSchedule"
    private static let keyFilePath = "geminiKeyFilePath"
    private let defaults: UserDefaults?
    private var task: Task<Void, Never>?

    struct Event: Codable, Identifiable {
        let id: UUID
        let date: Date
        let reason: String
    }

    // The presence of this record represents consent for periodic checks only.
    private struct Reservation: Codable {
        let minutes: Int
        let model: String
        let schedule: CheckSchedule
        let due: Date
    }

    @Published private(set) var events: [Event] = []
    @Published private(set) var paused = false
    private var session: SessionGuard?
    private var reservation: Reservation? {
        didSet {
            if let reservation, let data = try? JSONEncoder().encode(reservation) {
                defaults?.set(data, forKey: "periodicReservation")
            } else {
                defaults?.removeObject(forKey: "periodicReservation")
            }
        }
    }

    init(capture: (() async throws -> Data)? = nil,
         analyze: @escaping (Data, String) async throws -> Assessment = {
             try await Gemini.analyze(image: $0, model: $1)
         },
         detect: @escaping (Data) async throws -> SubjectSelection = { try await PersonDetector.select($0) },
         now: @escaping () -> Date = Date.init, defaults: UserDefaults? = .standard) {
        self.capture = capture
        self.analyze = analyze
        self.detect = detect
        self.now = now
        self.defaults = defaults
        self.hasKeyFile = defaults?.string(forKey: Self.keyFilePath)?.isEmpty == false
        let storedSchedule = defaults?.data(forKey: Self.scheduleKey)
        let decodedSchedule = storedSchedule.flatMap { try? JSONDecoder().decode(CheckSchedule.self, from: $0) }
        self.schedule = decodedSchedule ?? CheckSchedule()
        events = defaults?.data(forKey: "monitorEvents").flatMap {
            try? JSONDecoder().decode([Event].self, from: $0)
        } ?? []
        if capture == nil {
            session = SessionGuard { [weak self] paused, reason in
                self?.setPaused(paused, reason: reason)
            }
        }
        if let data = defaults?.data(forKey: "periodicReservation"),
           let saved = try? JSONDecoder().decode(Reservation.self, from: data),
           [1, 5, 10, 15, 30, 60].contains(saved.minutes), !saved.model.isEmpty,
           storedSchedule == nil || decodedSchedule != nil, saved.schedule == schedule, schedule.isValid {
            minutes = saved.minutes
            model = saved.model
            consent = true
            reservation = saved
            running = true
            record("앱 재실행 · 주기 검사 복원")
            run(manual: false)
        }
    }

    deinit { task?.cancel() }

    private func record(_ reason: String) {
        events.insert(Event(id: UUID(), date: now(), reason: reason), at: 0)
        if events.count > 20 { events.removeLast() }
        if let data = try? JSONEncoder().encode(events) {
            defaults?.set(data, forKey: "monitorEvents")
        }
    }

    func setPaused(_ value: Bool, reason: String) {
        guard running, value != paused else { return }
        if value {
            guard reservation != nil else {
                finish(reason: reason)
                return
            }
            task?.cancel()
            task = nil
            next = nil
            paused = true
            phase = reason + " · 일시 정지"
            record(phase)
        } else {
            paused = false
            record(reason + " · 주기 검사 재개")
            run(manual: false)
        }
    }

    var ready: Bool {
        consent && !running && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func setKeyFile(_ url: URL?) {
        guard !running else { return }
        if let url {
            guard url.isFileURL, url.lastPathComponent == ".env" else { return }
            defaults?.set(url.path, forKey: Self.keyFilePath)
        } else {
            defaults?.removeObject(forKey: Self.keyFilePath)
        }
        hasKeyFile = url != nil
    }

    func clearPhoto() {
        latestPhoto = nil
        subjectRect = nil
    }

    func checkNow() {
        if running {
            guard next != nil, !paused else { return }
            task?.cancel()
            run(manual: true)
        } else {
            start(repeating: false, manual: true)
        }
    }

    private func prepareCapture() {
        error = nil
        next = nil
        clearPhoto()
        currentEntry = nil
        phase = "카메라 확인 중"
    }

    func start(repeating: Bool, manual: Bool = false) {
        guard ready else { return }
        guard !repeating || schedule.isValid else {
            error = "검사 요일과 시작·종료 시간을 확인하세요."
            return
        }
        running = true
        if repeating {
            reserve(now())
            record("주기 검사 시작")
        }
        run(manual: manual)
    }

    private func reserve(_ due: Date) {
        reservation = Reservation(minutes: minutes, model: model, schedule: schedule, due: due)
    }

    private func run(manual: Bool) {
        error = nil
        if let session, !session.available {
            setPaused(true, reason: "화면 잠금 또는 잠자기")
            session.refresh()
            return
        }
        let repeating = reservation != nil
        if manual || !repeating { prepareCapture() }
        let id = model.trimmingCharacters(in: .whitespacesAndNewlines)
        task = Task {
            do {
                var earliest: Date? = manual ? nil : reservation?.due
                var waitingPhase = "다음 검사 대기 중"
                repeat {
                    try Task.checkCancellation()
                    if let earliest {
                        while true {
                            let current = now()
                            guard let target = schedule.nextAllowed(from: max(current, earliest)) else {
                                finish(reason: "검사 일정 오류")
                                self.error = "검사 요일과 시작·종료 시간을 확인하세요."
                                return
                            }
                            if target <= current { break }
                            phase = waitingPhase
                            if reservation?.due != target { reserve(target) }
                            next = target
                            try await Task.sleep(for: .seconds(min(60, target.timeIntervalSince(current))))
                            try Task.checkCancellation()
                        }
                        prepareCapture()
                    }
                    waitingPhase = "다음 검사 대기 중"
                    let inspection: Inspection
                    do {
                        inspection = try await inspect(model: id, automatic: earliest != nil)
                    } catch is Camera.OutsideSchedule {
                        try Task.checkCancellation()
                        earliest = now()
                        continue
                    } catch Gemini.Failure.noPerson {
                        try Task.checkCancellation()
                        inspection = .skipped("Gemini에서 사람 미감지")
                    } catch Gemini.Failure.targetAmbiguous {
                        try Task.checkCancellation()
                        inspection = .skipped("Gemini 검사 대상 불명확")
                    } catch let failure as Gemini.Failure where repeating && failure.isTransient {
                        try Task.checkCancellation()
                        self.error = failure.localizedDescription
                        record("Gemini 일시 오류 · 다음 예약 유지")
                        earliest = now().addingTimeInterval(Double(minutes * 60))
                        continue
                    }
                    try Task.checkCancellation()
                    switch inspection {
                    case .assessed(let result):
                        let entry = Entry(result: result)
                        currentEntry = entry
                        history.insert(entry, at: 0)
                        if history.count > 20 { history.removeLast() }
                        if notifications, result.status == .adjust { notify() }
                    case .skipped(let reason):
                        clearPhoto()
                        phase = reason + (repeating ? " · 다음 검사 대기 중" : " · 검사 종료")
                        waitingPhase = phase
                        record(phase)
                        if !repeating {
                            finish(reason: nil, status: phase)
                            return
                        }
                    }
                    guard repeating else { break }
                    earliest = now().addingTimeInterval(Double(minutes * 60))
                } while true
                finish(reason: nil)
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                finish(reason: error is Gemini.Failure ? "Gemini 오류로 정지" : "촬영 또는 사람 감지 오류로 정지")
            }
        }
    }

    private func checkSession() throws {
        try Task.checkCancellation()
        if let session, !session.available {
            setPaused(true, reason: "화면 잠금 또는 잠자기")
            session.refresh()
            throw CancellationError()
        }
    }

    private enum Inspection {
        case assessed(Assessment)
        case skipped(String)
    }

    private func inspect(model: String, automatic: Bool) async throws -> Inspection {
        try checkSession()
        let window = automatic ? schedule : nil
        let image: Data
        if let capture {
            image = try await capture()
        } else {
            image = try await Camera.capture(schedule: window)
        }
        try Task.checkCancellation()
        try Camera.check(window, at: now())
        phase = "기기에서 사람 확인 중"
        let selection = try await detect(image)
        try Task.checkCancellation()
        try Camera.check(window, at: now())
        try checkSession()
        switch selection {
        case .absent:
            return .skipped("기기에서 사람 미감지")
        case .ambiguous:
            return .skipped("검사 대상 불명확")
        case .selected(let jpeg, let rect):
            subjectRect = rect
            latestPhoto = image
            phase = "Gemini 분석 중"
            return .assessed(try await analyze(jpeg, model))
        }
    }

    func stop() {
        finish(reason: "사용자가 검사 정지")
    }

    private func finish(reason: String?, status: String = "정지됨") {
        if running, let reason { record(reason) }
        reservation = nil
        paused = false
        task?.cancel()
        task = nil
        running = false
        next = nil
        phase = status
    }

    func setNotifications(_ enable: Bool) {
        notifications = enable
        notificationIssue = nil
        guard enable else { return }
        Task {
            let allowed = try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])
            if allowed != true && notifications {
                notifications = false
                notificationIssue = "시스템 설정에서 Posture Coach 알림을 허용하세요."
            }
        }
    }

    private func notify() {
        let content = UNMutableNotificationContent()
        content.title = "자세를 한 번 바꿔 볼까요?"
        content.body = "Posture Coach에서 조정 팁을 확인하세요."
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "posture", content: content, trigger: nil),
            withCompletionHandler: nil)
    }
}
