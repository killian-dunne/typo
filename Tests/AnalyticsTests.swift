import Foundation

@main
struct AnalyticsTests {
    @MainActor static func main() {
        let name = "counts-tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        precondition(Analytics.setupDefault(defaults))
        defaults.set("Spelling is on", forKey: "lastStatus")
        precondition(!Analytics.setupDefault(defaults))
        defaults.set(true, forKey: "shareCounts")
        precondition(Analytics.setupDefault(defaults))
        defaults.set(false, forKey: "shareCounts")
        precondition(!Analytics.setupDefault(defaults))
        defaults.removeObject(forKey: "shareCounts")
        var requests: [URLRequest] = []
        func makeCounter() -> Analytics {
            Analytics(defaults: defaults) { requests.append($0) }
        }
        let counter = makeCounter()
        let sunday = ISO8601DateFormatter().date(from: "2027-01-03T23:59:59Z")!
        counter.reportIfDue(running: true, now: sunday)
        defaults.set(true, forKey: "shareCounts")
        counter.reportIfDue(running: false, now: sunday)
        precondition(requests.isEmpty)
        counter.reportIfDue(running: true, now: sunday)
        counter.reportIfDue(running: true, now: sunday)
        makeCounter().reportIfDue(running: true, now: sunday)
        precondition(requests.count == 1)
        defaults.set(false, forKey: "shareCounts")
        counter.reportIfDue(running: true, now: sunday + 1)
        precondition(requests.count == 1)
        defaults.set(true, forKey: "shareCounts")
        counter.reportIfDue(running: true, now: sunday + 1)
        precondition(requests.map { $0.url!.path } == ["/first", "/weekly"])
        for request in requests {
            precondition(request.httpMethod == "POST" && request.httpBody == nil)
            precondition(request.url!.query == nil && request.url!.scheme == "https")
            precondition(request.allHTTPHeaderFields == ["User-Agent": "Typo"])
        }
        print("Optional counts passed")
    }
}
