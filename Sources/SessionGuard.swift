import AppKit

@MainActor
final class SessionGuard {
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var blockers = Set<String>()
    private var retry: Task<Void, Never>?
    private let onChange: (Bool, String) -> Void

    var available: Bool {
        guard blockers.isEmpty, CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool != true
    }

    init(onChange: @escaping (Bool, String) -> Void) {
        self.onChange = onChange
        let workspace = NSWorkspace.shared.notificationCenter
        watch(workspace, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, "Mac 잠자기")
        watch(workspace, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification, "화면 잠자기")
        watch(workspace, NSWorkspace.sessionDidResignActiveNotification,
              NSWorkspace.sessionDidBecomeActiveNotification, "사용자 전환")
        watch(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"),
              Notification.Name("com.apple.screenIsUnlocked"), "화면 잠금")
    }

    private func watch(_ center: NotificationCenter, _ begin: Notification.Name,
                       _ end: Notification.Name, _ reason: String) {
        for name in [begin, end] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if name == begin {
                        self.blockers.insert(reason)
                    } else {
                        self.blockers.remove(reason)
                    }
                    self.refresh()
                }
            }
            observers.append((center, token))
        }
    }

    // Wake and unlock notifications can arrive before the session dictionary updates.
    func refresh() {
        retry?.cancel()
        if available {
            onChange(false, "활성 화면 확인")
        } else {
            onChange(true, blockers.first ?? "잠금 해제 대기")
            guard blockers.isEmpty else { return }
            retry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                self?.refresh()
            }
        }
    }

    deinit {
        retry?.cancel()
        for (center, token) in observers { center.removeObserver(token) }
    }
}
