import Foundation

@main
struct DownloadTests {
    @MainActor static func main() async throws {
        let server = CommandLine.arguments[1], size = Int64(CommandLine.arguments[2])!, digest = CommandLine.arguments[3]
        let root = FileManager.default.temporaryDirectory.appending(path: "download-tests-\(getpid())")
        defer { try? FileManager.default.removeItem(at: root) }
        func check(_ good: Bool, _ label: String) {
            print(good ? "PASS" : "FAILED", label)
            if !good { try? FileManager.default.removeItem(at: root); exit(1) }
        }
        func file(_ kind: String) -> ModelFile {
            ModelFile(source: URL(string: "\(server)/\(kind)/model.gguf")!, size: size, digest: digest, folder: root.appending(path: kind))
        }
        func wait(_ download: Download, seconds: Double = 25, until done: (Download.State) -> Bool) async {
            let limit = ContinuousClock.now.advanced(by: .seconds(seconds))
            while !done(download.state), ContinuousClock.now < limit { try? await Task.sleep(for: .milliseconds(20)) }
        }
        func isOver(_ state: Download.State) -> Bool { if case .failed = state { true } else { state == .done } }

        for (kind, label) in [("good", "A plain download"), ("drops", "Two lost connections"), ("busy", "A busy server"), ("whole", "A server that starts over")] {
            var told = 0
            let download = Download(file(kind)) { told += 1 }
            download.start()
            await wait(download, until: isOver)
            check(download.state == .done && told == 1 && download.file.isReady && ModelFile.length(download.file.part) == 0, label)
        }
        let damaged = Download(file("damaged"))
        damaged.start()
        await wait(damaged, until: isOver)
        check(damaged.state == .failed("The download was damaged. Please try again.") && !damaged.file.isReady && ModelFile.length(damaged.file.part) == 0,
              "A damaged file never gets used")
        let missing = Download(file("missing"))
        missing.start()
        await wait(missing, until: isOver)
        if case .failed(let text) = missing.state { check(text.contains("404"), "A missing file: \(text)") } else { check(false, "A missing file") }

        // Pause, close the app, open the app, continue.
        let first = Download(file("slow"))
        first.start()
        try await Task.sleep(for: .seconds(1.5))
        first.stop()
        await wait(first) { $0 == .waiting }
        let kept = ModelFile.length(first.file.part)
        check(first.state == .waiting && kept > 0 && kept < size && !first.file.isReady, "A pause keeps \(kept) bytes")
        let second = Download(file("slow"))
        check(second.received == kept && second.state == .waiting, "The next launch knows how much is there")
        second.start()
        await wait(second, until: isOver)
        check(second.state == .done, "The next launch finishes the file")
        check(Download(file("slow")).state == .done, "A finished file is never downloaded again")
        let huge = ModelFile(source: URL(string: "\(server)/good/huge.gguf")!, size: 1 << 50, digest: digest, folder: root)
        let full = Download(huge)
        full.start()
        await wait(full, until: isOver)
        if case .failed(let text) = full.state { check(text.contains("more free space"), "A full disk: \(text)") } else { check(false, "A full disk") }
    }
}
