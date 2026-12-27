import CryptoKit
import Foundation

/// The language model. The app downloads the file once and compares the file
/// with a known fingerprint, so a damaged or swapped file never runs.
struct ModelFile: Sendable {
    let source: URL
    let size: Int64
    let digest: String
    var folder = Product.folder
    // Tools/gemma.sh reads the address and the fingerprint from the next lines.
    static let gemma = ModelFile(
        source: URL(string: "https://huggingface.co/google/gemma-4-E2B-it-qat-q4_0-gguf/resolve/675cff42a74c774d6cb76f76d8eacb49b48c9b93/gemma-4-E2B_q4_0-it.gguf")!,
        size: 3_349_516_256,
        digest: "fa401b55b07ee70a54c6dae3903c783a6e65064312529ea57175cb5f8dec6634")

    var place: URL { folder.appending(path: source.lastPathComponent) }
    /// A download in progress. The file gets its real name after the check.
    var part: URL { place.appendingPathExtension("part") }
    var isReady: Bool { Self.length(place) == size }
    static func length(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }

    func matches() throws -> Bool {
        let file = try FileHandle(forReadingFrom: part)
        defer { try? file.close() }
        var hash = SHA256()
        while let data = try autoreleasepool(invoking: { try file.read(upToCount: 1 << 23) }), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == digest
    }
}

/// Downloads the model. A lost connection, a closed app or a restart
/// continues where the download stopped.
@MainActor
final class Download: ObservableObject {
    enum State: Equatable { case waiting, running, offline, checking, done, failed(String) }
    @Published private(set) var state = State.waiting
    @Published private(set) var received: Int64 = 0
    @Published private(set) var left: Duration?
    let file: ModelFile
    private var work: Task<Void, Never>?
    private let finished: () -> Void

    init(_ file: ModelFile = .gemma, finished: @escaping () -> Void = {}) {
        self.file = file
        self.finished = finished
        received = min(ModelFile.length(file.part), file.size)
        if file.isReady { state = .done; received = file.size }
    }

    func start() {
        guard work == nil, state != .done else { return }
        state = .running
        work = Task { [weak self] in
            await self?.run()
            self?.work = nil
        }
    }

    func stop() { work?.cancel() }

    private func run() async {
        // Keep the Mac awake. A sleeping Mac stops the download.
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Downloading the language model")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        var tries = 0
        while !Task.isCancelled {
            do {
                try prepare()
                let before = received
                if received < file.size { try await fetch() }
                if received > before { tries = 0 }
                guard received == file.size else { throw URLError(.networkConnectionLost) }
                state = .checking
                let file = file
                guard try await Task.detached(operation: { try file.matches() }).value else {
                    try? FileManager.default.removeItem(at: file.part)
                    received = 0
                    state = .failed("The download was damaged. Please try again.")
                    return
                }
                try? FileManager.default.removeItem(at: file.place)
                try FileManager.default.moveItem(at: file.part, to: file.place)
                state = .done
                finished()
                return
            } catch let problem as Problem {
                state = .failed(problem.text)
                return
            } catch is CancellationError { break } catch let error as URLError where error.code != .cancelled {
                tries += 1
                state = .offline
                left = nil
                try? await Task.sleep(for: .seconds(min(30, pow(2, Double(min(tries, 5))))))
                if !Task.isCancelled { state = .running }
            } catch is URLError { break } catch {
                state = .failed(error.localizedDescription)
                return
            }
        }
        state = .waiting
        left = nil
    }

    struct Problem: Error { let text: String }

    private func prepare() throws {
        try FileManager.default.createDirectory(at: file.folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.part.path) { FileManager.default.createFile(atPath: file.part.path, contents: nil) }
        // A copy of a public file has no place in a backup.
        var url = file.part, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        received = ModelFile.length(file.part)
        if received > file.size { try Data().write(to: file.part); received = 0 }
        let needed = file.size - received + 300_000_000
        let free = try file.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? .max
        guard free > needed else {
            throw Problem(text: "Your Mac needs \(ByteCountFormatter.string(fromByteCount: needed - free, countStyle: .file)) more free space.")
        }
    }

    private func fetch() async throws {
        let transfer = try Transfer(file, from: received)
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 30
        settings.timeoutIntervalForResource = 7 * 24 * 3600
        let session = URLSession(configuration: settings, delegate: transfer, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: file.source, cachePolicy: .reloadIgnoringLocalCacheData)
        if received > 0 { request.setValue("bytes=\(received)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        let clock = Task { [weak self] in
            var seen: [(at: ContinuousClock.Instant, size: Int64)] = []
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                self.received = transfer.size
                seen.append((.now, transfer.size))
                if seen.count > 40 { seen.removeFirst() }
                let time = seen[0].at.duration(to: .now) / .seconds(1), gained = Double(transfer.size - seen[0].size)
                self.left = time > 2 && gained > 0 ? .seconds(Double(self.file.size - transfer.size) / (gained / time)) : nil
            }
        }
        defer { clock.cancel(); received = transfer.size; transfer.close() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { transfer.begin(task, $0) }
        } onCancel: { task.cancel() }
    }
}

/// Writes one connection's bytes to the end of the file.
private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let handle: FileHandle
    private let file: ModelFile
    private var count: Int64
    private var problem: Error?
    private var done: CheckedContinuation<Void, Error>?
    var size: Int64 { lock.withLock { count } }

    init(_ file: ModelFile, from start: Int64) throws {
        self.file = file
        count = start
        handle = try FileHandle(forWritingTo: file.part)
        try handle.seekToEnd()
    }
    func begin(_ task: URLSessionDataTask, _ done: CheckedContinuation<Void, Error>) {
        lock.withLock { self.done = done }
        task.resume()
    }
    func close() { try? handle.close() }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let answer = response as? HTTPURLResponse, start = size
        do {
            switch answer?.statusCode {
            case 206?:
                // The server has to continue at the right byte.
                guard answer?.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(start)-") == true else { throw Download.Problem(text: "The server sent the wrong part of the file.") }
            case 200?:
                try handle.truncate(atOffset: 0)
                lock.withLock { count = 0 }
            case let code? where code == 429 || code >= 500: throw URLError(.badServerResponse)
            case let code: throw Download.Problem(text: "The download server answered with an error (\(code ?? 0)). Please try again later.")
            }
            completionHandler(.allow)
        } catch {
            lock.withLock { problem = error }
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            guard size + Int64(data.count) <= file.size else { throw Download.Problem(text: "The server sent a different file.") }
            try handle.write(contentsOf: data)
            lock.withLock { count += Int64(data.count) }
        } catch {
            lock.withLock { problem = problem ?? error }
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (waiting, failure) = lock.withLock { let all = (done, problem ?? error); done = nil; return all }
        if let failure { waiting?.resume(throwing: failure) } else { waiting?.resume() }
    }
}
