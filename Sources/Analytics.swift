import Foundation

/// Only the spelling engine's on/off state reaches the counter.
@MainActor
final class Analytics {
    // Earlier releases saved lastStatus during the first refresh.
    static func setupDefault(_ defaults: UserDefaults) -> Bool {
        if let choice = defaults.object(forKey: "shareCounts") as? Bool { return choice }
        return defaults.object(forKey: "lastStatus") == nil
    }

    private let defaults: UserDefaults
    private let send: (URLRequest) -> Void
    private var nextWeek: Date?

    init(defaults: UserDefaults = .standard, send: @escaping (URLRequest) -> Void = Analytics.post) {
        self.defaults = defaults
        self.send = send
    }

    func reportIfDue(running: Bool, now: Date = Date()) {
        guard running, defaults.bool(forKey: "shareCounts") else { return }
        if let nextWeek, now < nextWeek { return }
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let week = calendar.dateInterval(of: .weekOfYear, for: now)!
        nextWeek = week.end
        let last = defaults.object(forKey: "lastCountWeek") as? Date
        if let last, last >= week.start { return }
        // Record the attempt first. A lost response must never cause a duplicate.
        defaults.set(week.start, forKey: "lastCountWeek")
        let path = last == nil ? "first" : "weekly"
        var request = URLRequest(url: URL(string: "https://typo-counts.telepathic-4ce.workers.dev/" + path)!)
        request.httpMethod = "POST"
        request.setValue("Typo", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10
        send(request)
    }

    nonisolated private static func post(_ request: URLRequest) {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        session.dataTask(with: request) { _, response, error in
            if error != nil || (response as? HTTPURLResponse)?.statusCode != 204 {
                NSLog("Typo could not deliver the optional weekly count.")
            }
        }.resume()
        session.finishTasksAndInvalidate()
    }
}
