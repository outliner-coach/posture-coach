@main
struct TestRunner {
    @MainActor static func main() async throws {
        try testGemini()
        print("Gemini tests passed")
        try await testMonitor()
        print("Monitor tests passed")
        try await testSchedule()
        print("Schedule and person detection tests passed")
    }
}
