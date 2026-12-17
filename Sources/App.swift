import SwiftUI
import UserNotifications

private final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion([.banner, .sound])
    }
}

#if !PREVIEW
@main
struct PostureCoachApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var monitor = Monitor()
    var body: some Scene {
        Window("Posture Coach", id: "dashboard") {
            Dashboard(monitor: monitor)
        }
        .defaultSize(width: 860, height: 790)
        MenuBarExtra {
            Tray(monitor: monitor)
        } label: {
            Image(systemName: monitor.running && !monitor.paused ? "figure.seated.side" : "pause.circle")
                .accessibilityLabel("Posture Coach")
        }
    }
}

#endif

private final class KeyFileFilter: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        url.lastPathComponent == ".env" || url.hasDirectoryPath ||
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }
}

private extension Verdict {
    var title: String {
        switch self {
        case .good: "양호해 보임"
        case .adjust: "자세 조정 권장"
        case .unclear: "판단 어려움"
        }
    }

    var color: Color {
        switch self {
        case .good: .teal
        case .adjust: .orange
        case .unclear: .secondary
        }
    }
}

private extension Assessment {
    var scoreCaption: String {
        let rated = factors.compactMap(\.score).count
        let label = score == nil ? "점수 보류" : "참고 점수"
        return "\(label) · \(factors.count)개 중 \(rated)개 평가" + estimateSuffix
    }

    var sideViewHint: String? {
        let missing = factors.filter {
            $0.score == nil && ($0.title == "어깨 말림" || $0.title == "상체 굽힘")
        }.map(\.title)
        guard !missing.isEmpty else { return nil }
        return missing.joined(separator: "·") + " 미평가 · 측면이나 사선에서 촬영해 보세요."
    }

    var estimateSuffix: String {
        factors.contains { $0.score != nil && $0.estimated } ? " · 추정 포함" : ""
    }

    var scoreText: String {
        (score.map { "\($0)/100" } ?? "점수 보류") + estimateSuffix
    }
}

private func nextCheckLabel(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ko_KR")
    formatter.dateFormat = "M/d (E) HH:mm"
    return "다음 검사  " + formatter.string(from: date)
}

private struct Tray: View {
    @ObservedObject var monitor: Monitor
    @Environment(\.openWindow) var openWindow

    var body: some View {
        Text(monitor.phase)
        if !monitor.paused, let date = monitor.next { Text(nextCheckLabel(date)) }
        if monitor.error != nil {
            Text(monitor.next == nil ? "검사 실패 · 앱에서 확인하세요" : "이번 검사 실패 · 다음 예약 유지")
        } else if let entry = monitor.currentEntry {
            Text("최근 결과  \(entry.result.scoreText) · \(entry.result.status.title)")
        }
        Divider()
        Button("Posture Coach 열기") {
            openWindow(id: "dashboard")
            NSApp.activate(ignoringOtherApps: true)
        }
        if !monitor.paused && (monitor.ready || monitor.next != nil) {
            Button("지금 검사") { monitor.checkNow() }
        }
        if monitor.running {
            Button("검사 정지") { monitor.stop() }
        } else if monitor.ready && !monitor.paused {
            Button("주기 검사 시작") { monitor.start(repeating: true) }
                .disabled(!monitor.schedule.isValid)
        }
        Divider()
        Button("종료") { NSApp.terminate(nil) }
    }
}

struct Dashboard: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { size in
                content(sideBySide: size.size.width >= 740)
            }
            Divider()
            actions.padding(.horizontal, 24).padding(.vertical, 14)
        }.frame(minWidth: 490, minHeight: 530)
    }

    private var actions: some View {
        HStack {
            if monitor.running {
                if !monitor.paused, let next = monitor.next { Text(nextCheckLabel(next)).monospacedDigit() }
                Spacer()
                if !monitor.paused && monitor.next != nil {
                    Button("지금 검사") { monitor.checkNow() }
                }
                Button("검사 정지") { monitor.stop() }.buttonStyle(.borderedProminent)
            } else {
                Spacer()
                Button("지금 검사") { monitor.checkNow() }
                Button("주기 검사 시작") { monitor.start(repeating: true) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!monitor.schedule.isValid)
            }
        }.disabled(!monitor.running && (!monitor.ready || monitor.paused)).controlSize(.large)
    }

    private func content(sideBySide: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("앉은 자세 확인").font(.title.bold())
                    Spacer()
                    if monitor.running && !monitor.paused && monitor.next == nil {
                        ProgressView().controlSize(.small)
                    }
                    Text(monitor.phase)
                        .foregroundStyle(monitor.running ? Color.teal : Color.secondary)
                }
                eventHistory
                result(sideBySide: sideBySide)
                controls
                DisclosureGroup("모델 설정") {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Gemini 모델 ID", text: $monitor.model)
                            .textFieldStyle(.roundedBorder)
                        HStack {
                            Text(monitor.hasKeyFile ? ".env 파일 선택됨" : "키 파일 미선택")
                            Spacer()
                            Button(monitor.hasKeyFile ? "파일 변경" : ".env 파일 선택") { chooseKeyFile() }
                            if monitor.hasKeyFile {
                                Button("선택 해제") { monitor.setKeyFile(nil) }
                            }
                        }
                        Text("환경 변수 GEMINI_API_KEY를 우선 사용해요. 없으면 선택한 .env 파일에서 읽어요. 앱 설정에는 파일 경로만 저장됩니다.")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }.disabled(monitor.running).padding(.top, 6)
                }
                Divider()
                HStack {
                    Text("최근 검사").font(.headline)
                    Spacer()
                    Text("앱을 종료하면 기록이 사라져요").font(.caption).foregroundStyle(.secondary)
                }
                if monitor.history.isEmpty {
                    Text("아직 검사 기록이 없어요.").foregroundStyle(.secondary)
                }
                ForEach(monitor.history) { entry in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.result.observation)
                            details(entry.result)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    } label: {
                        HStack {
                            Text(entry.date, format: .dateTime.month().day().hour().minute().second())
                            Spacer()
                            Text(entry.result.scoreText).monospacedDigit().bold()
                            Text(entry.result.status.title).foregroundStyle(entry.result.status.color)
                        }
                    }
                }
            }.padding(24)
        }
    }

    @ViewBuilder
    private var eventHistory: some View {
        if let latest = monitor.events.first {
            DisclosureGroup {
                ForEach(monitor.events) { event in
                    HStack(alignment: .firstTextBaseline) {
                        Text(event.date, format: .dateTime.month().day().hour().minute().second())
                            .monospacedDigit().foregroundStyle(.secondary)
                        Text(event.reason)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                }
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text("상태 기록").bold()
                    Text(latest.date, format: .dateTime.month().day().hour().minute().second())
                    Text(latest.reason)
                }
            }.font(.callout)
        }
    }

    private func chooseKeyFile() {
        let panel = NSOpenPanel()
        panel.message = "GEMINI_API_KEY가 있는 .env 파일을 선택하세요."
        panel.showsHiddenFiles = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let filter = KeyFileFilter()
        panel.delegate = filter
        withExtendedLifetime(filter) {
            if panel.runModal() == .OK, let url = panel.url {
                monitor.setKeyFile(url)
            }
        }
    }

    private var resultTitle: String {
        if let entry = monitor.currentEntry { return entry.result.status.title }
        if monitor.error != nil { return "검사 실패" }
        if monitor.running { return monitor.phase }
        if monitor.latestPhoto != nil { return "분석 중단" }
        return "검사를 준비해 주세요"
    }

    private func result(sideBySide: Bool) -> some View {
        let entry = monitor.currentEntry
        let tint = entry?.result.status.color ?? Color.teal
        let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                if let assessment = entry?.result {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(assessment.score.map { String($0) } ?? "—")
                            .font(.system(size: 42, weight: .bold, design: .rounded))
                            .monospacedDigit().foregroundStyle(tint)
                        Text("/ 100").font(.headline).foregroundStyle(.secondary)
                    }
                } else {
                    Image(systemName: "figure.seated.side").font(.title).foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(resultTitle).font(.title2.bold())
                    if let entry {
                        Text(entry.result.scoreCaption)
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                if let entry { Text(entry.date, style: .time).foregroundStyle(.secondary) }
            }
            if let hint = entry?.result.sideViewHint {
                Label(hint, systemImage: "camera")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            layout {
                photo.frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 8) {
                    Text("추천 자세").font(.headline)
                    PostureGuide().frame(width: 300, height: 210)
                }
            }
            if let issue = monitor.error {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).textSelection(.enabled)
                if !monitor.paused, let next = monitor.next {
                    Label(nextCheckLabel(next) + "에 새 사진으로 검사합니다.", systemImage: "calendar.badge.clock")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if let entry {
                Text(entry.result.observation)
                details(entry.result)
            }
            Text("사진에서 보이는 자세만 살펴봐요. 경추나 척추 건강은 진단할 수 없어요.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(18).background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }

    private var photo: some View {
        VStack(spacing: 8) {
            HStack {
                Text("이번 검사 사진").font(.headline)
                Spacer()
                if monitor.latestPhoto != nil {
                    Button("사진 지우기") { monitor.clearPhoto() }
                        .help("앱에 표시된 사진만 지웁니다. 진행 중인 분석은 계속됩니다.")
                }
            }
            Group {
                if let data = monitor.latestPhoto {
                    if let image = NSImage(data: data) {
                        Image(nsImage: image).resizable().scaledToFit()
                            .overlay {
                                if let rect = monitor.subjectRect {
                                    GeometryReader { image in
                                        Rectangle()
                                            .strokeBorder(.green, lineWidth: 2)
                                            .frame(width: rect.width * image.size.width,
                                                   height: rect.height * image.size.height)
                                            .position(x: rect.midX * image.size.width,
                                                      y: rect.midY * image.size.height)
                                    }
                                    .allowsHitTesting(false)
                                }
                            }
                            .accessibilityLabel("이번 검사 원본 사진. 초록색 테두리 안이 Gemini 전송 영역입니다.")
                    } else {
                        Text("사진을 표시할 수 없어요.")
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "camera").font(.largeTitle)
                        Text("촬영하면 초록색 테두리로 분석 영역을 표시해요.")
                        Text("머리와 어깨, 상체가 보이도록 앉아 주세요.").font(.callout)
                    }.foregroundStyle(.secondary).multilineTextAlignment(.center).padding(12)
                }
            }
            .frame(maxWidth: .infinity).frame(height: 204)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func details(_ assessment: Assessment) -> some View {
        let rated = assessment.factors.filter { $0.score != nil }
        let estimated = rated.filter(\.estimated).count
        let unseen = assessment.factors.count - rated.count
        return VStack(alignment: .leading, spacing: 12) {
            Label(assessment.tip, systemImage: "lightbulb.fill")
                .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                .padding(12).background(.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Text("항목별 평가").font(.headline)
                Spacer()
                Text("직접 관찰 \(rated.count - estimated)개 · 추정 \(estimated)개 · 미평가 \(unseen)개")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("총점에는 추정 항목을 직접 관찰 항목의 절반 비중으로 반영하고, 미평가 항목은 제외해요.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(assessment.factors, id: \.title) { factor in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(factor.title).fontWeight(.medium).frame(width: 110, alignment: .leading)
                        if let score = factor.score {
                            let color: Color = factor.estimated ? .indigo : .teal
                            Text(factor.estimated ? "추정" : "직접 관찰")
                                .font(.caption.weight(.medium)).frame(width: 60)
                                .padding(.vertical, 3).background(color.opacity(0.14), in: Capsule())
                            ProgressView(value: Double(score), total: 100).tint(color)
                            Text("\(score)점").monospacedDigit().frame(width: 52, alignment: .trailing)
                        } else {
                            Text("미평가").font(.caption).foregroundStyle(.secondary).frame(width: 60)
                            Spacer()
                        }
                    }
                    Text(factor.reason).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var weekdays: some View {
        let names = ["", "일", "월", "화", "수", "목", "금", "토"]
        return HStack(spacing: 5) {
            Text("검사 요일").padding(.trailing, 4)
            ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                Toggle(isOn: Binding(
                    get: { monitor.schedule.weekdays.contains(day) },
                    set: { selected in
                        if selected { monitor.schedule.weekdays.insert(day) }
                        else { monitor.schedule.weekdays.remove(day) }
                    }
                )) {
                    Text(names[day]).frame(minWidth: 14)
                }
                .toggleStyle(.button)
                .accessibilityLabel(names[day] + "요일")
            }
        }.fixedSize()
    }

    private func timePicker(_ title: String, selection: Binding<Int>, first: Int) -> some View {
        Picker(title, selection: selection) {
            ForEach(0..<48, id: \.self) { slot in
                let minute = first + slot * 30
                Text(String(format: "%02d:%02d", minute / 60, minute % 60)).tag(minute)
            }
        }.monospacedDigit().fixedSize()
    }

    private var times: some View {
        HStack(spacing: 14) {
            timePicker("시작", selection: $monitor.schedule.startMinute, first: 0)
            timePicker("종료", selection: $monitor.schedule.endMinute, first: 30)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 13) {
            ViewThatFits(in: .horizontal) {
                HStack { weekdays; Spacer(minLength: 20); times }
                VStack(alignment: .leading, spacing: 12) { weekdays; times }
            }.disabled(monitor.running)
            if !monitor.schedule.isValid {
                Label(monitor.schedule.weekdays.isEmpty
                      ? "검사할 요일을 하나 이상 선택하세요."
                      : "종료 시간을 시작 시간보다 늦게 설정하세요.",
                      systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            }
            HStack {
                Picker("검사 간격", selection: $monitor.minutes) {
                    ForEach([1, 5, 10, 15, 30, 60], id: \.self) { Text("\($0)분").tag($0) }
                }.fixedSize().disabled(monitor.running)
                Spacer()
                Toggle("조정이 필요할 때 알림", isOn: Binding(
                    get: { monitor.notifications }, set: { monitor.setNotifications($0) }
                )).toggleStyle(.switch).controlSize(.small)
            }
            if let issue = monitor.notificationIssue { Text(issue).foregroundStyle(.secondary) }
            Toggle("사진의 초록색 테두리 안쪽만 Google Gemini로 전송하는 데 동의합니다.", isOn: $monitor.consent)
            Text("영역 안의 배경과 다른 사람도 전송될 수 있고 API 비용이 발생할 수 있어요. 최신 원본 한 장만 메모리에 보관해요.")
                .font(.callout).foregroundStyle(.secondary)
            Text("Mac에서 화면 중앙에 크게 보이는 사람을 선택해요. 대상이 없거나 모호하면 전송 없이 이번 검사만 건너뛰어요.")
                .font(.callout).foregroundStyle(.secondary)
            Text("주기 검사는 창을 닫아도 계속되며 앱을 다시 열거나 잠금을 해제하면 일정에 맞춰 자동 재개돼요. 자동 재개를 끄려면 ‘검사 정지’를 누르거나 동의를 해제하세요.")
                .font(.caption).foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true)
    }
}
