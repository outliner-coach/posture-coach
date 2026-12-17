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
                stop()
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
    @Published private(set) var currentEntry: Entry?
    @Published private(set) var next: Date?
    @Published private(set) var error: String?
    @Published private(set) var phase = "정지됨"
    @Published private(set) var running = false
    @Published private(set) var notifications = false
    @Published private(set) var notificationIssue: String?
    private let capture: (() async throws -> Data)?
    private let analyze: (Data, String) async throws -> Assessment
    private let detect: (Data) async throws -> Bool
    private let now: () -> Date
    private static let scheduleKey = "checkSchedule"
    private static let keyFilePath = "geminiKeyFilePath"
    private let defaults: UserDefaults?
    private var task: Task<Void, Never>?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(capture: (() async throws -> Data)? = nil,
         analyze: @escaping (Data, String) async throws -> Assessment = {
             try await Gemini.analyze(image: $0, model: $1)
         },
         detect: @escaping (Data) async throws -> Bool = { try await PersonDetector.containsPerson($0) },
         now: @escaping () -> Date = Date.init, defaults: UserDefaults? = .standard) {
        self.capture = capture
        self.analyze = analyze
        self.detect = detect
        self.now = now
        self.defaults = defaults
        self.hasKeyFile = defaults?.string(forKey: Self.keyFilePath)?.isEmpty == false
        self.schedule = defaults?.data(forKey: Self.scheduleKey).flatMap {
            try? JSONDecoder().decode(CheckSchedule.self, from: $0)
        } ?? CheckSchedule()
        let workspace = NSWorkspace.shared.notificationCenter
        for (center, name) in [
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"))
        ] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.running else { return }
                    self.stop()
                    self.phase = "화면 잠금 또는 잠자기로 정지됨"
                }
            }
            observers.append((center, token))
        }
    }

    deinit {
        task?.cancel()
        for (center, token) in observers { center.removeObserver(token) }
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
    }

    func checkNow() {
        let resume = next != nil
        if resume { stop() }
        start(repeating: resume, manual: true)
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
        error = nil
        running = true
        if manual || !repeating { prepareCapture() }
        let id = model.trimmingCharacters(in: .whitespacesAndNewlines)
        task = Task {
            do {
                var earliest: Date? = repeating && !manual ? now() : nil
                repeat {
                    try Task.checkCancellation()
                    if let earliest {
                        while true {
                            let current = now()
                            guard let target = schedule.nextAllowed(from: max(current, earliest)) else {
                                stop()
                                self.error = "검사 요일과 시작·종료 시간을 확인하세요."
                                return
                            }
                            if target <= current { break }
                            phase = "다음 검사 대기 중"
                            next = target
                            try await Task.sleep(for: .seconds(min(60, target.timeIntervalSince(current))))
                            try Task.checkCancellation()
                        }
                        prepareCapture()
                    }
                    let assessment: Assessment?
                    do {
                        assessment = try await inspect(model: id, automatic: earliest != nil)
                    } catch is Camera.OutsideSchedule {
                        try Task.checkCancellation()
                        earliest = now()
                        continue
                    } catch let failure as Gemini.Failure where repeating && failure.isTransient {
                        try Task.checkCancellation()
                        self.error = failure.localizedDescription
                        earliest = now().addingTimeInterval(Double(minutes * 60))
                        continue
                    }
                    guard let result = assessment else { return }
                    try Task.checkCancellation()
                    let entry = Entry(result: result)
                    currentEntry = entry
                    history.insert(entry, at: 0)
                    if history.count > 20 { history.removeLast() }
                    if notifications, result.status == .adjust { notify() }
                    guard repeating else { break }
                    earliest = now().addingTimeInterval(Double(minutes * 60))
                } while true
                stop()
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                stop()
            }
        }
    }

    private func inspect(model: String, automatic: Bool) async throws -> Assessment? {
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
        let present = try await detect(image)
        try Task.checkCancellation()
        try Camera.check(window, at: now())
        guard present else {
            clearPhoto()
            stop()
            phase = "사람을 찾지 못해 검사를 멈췄어요."
            return nil
        }
        latestPhoto = image
        phase = "Gemini 분석 중"
        return try await analyze(image, model)
    }

    func stop() {
        task?.cancel()
        task = nil
        running = false
        next = nil
        phase = "정지됨"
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
