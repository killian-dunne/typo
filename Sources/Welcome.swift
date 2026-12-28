import AppKit
import SwiftUI

/// The first-launch window: get the model, allow Accessibility, try it out.
struct Welcome: View {
    @ObservedObject var state: Status
    @ObservedObject var download: Download
    let grant: () -> Void
    let close: () -> Void

    private let memory = Int(ProcessInfo.processInfo.physicalMemory >> 30)
    private var hasModel: Bool { download.state == .done }
    private var ready: Bool { hasModel && state.authorized && state.running }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Set up \(Product.name)").font(.system(size: 22, weight: .semibold))
                    Text("Fixes your typos while you type. Everything runs on this Mac.").foregroundStyle(Theme.secondary)
                }
            }.padding(.bottom, 22)
            step(1, "Download the language model", done: hasModel) { model }
            Divider().padding(.vertical, 16)
            step(2, "Allow Accessibility", done: state.authorized) {
                if !state.authorized {
                    Text("\(Product.name) reads the text box you type in, so it can fix mistakes there. Your text never leaves this Mac. Turn on \(Product.name) in the list.")
                        .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Open Accessibility Settings", action: grant)
                        Button("Show \(Product.name) in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                    }
                    Text("Not in the list? Drag \(Product.name) from Finder into the list, or click + and choose the app. If the switch is on but this step stays open, remove \(Product.name) from the list and add it again.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider().padding(.vertical, 16)
            step(3, "Try it", done: false) {
                if ready {
                    Text("Press ⌥S to fix this text. Then type more, fast and badly.").foregroundStyle(Theme.secondary)
                    Practice().frame(height: 84).clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.primary.opacity(0.18)))
                    VStack(alignment: .leading, spacing: 3) {
                        CountPreference(shareCounts: $state.setupCounts)
                        Text("One anonymous count per week. No typing tracked.")
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true).padding(.leading, 19)
                    }.padding(.top, 4)
                    HStack {
                        Text("⌥A turns it on or off. ⌥Z undoes a fix.").foregroundStyle(Theme.secondary)
                        Spacer()
                        Button("Done") {
                            UserDefaults.standard.set(state.setupCounts, forKey: "shareCounts")
                            close()
                        }.keyboardShortcut(.defaultAction)
                    }.padding(.top, 4)
                } else {
                    Text(!hasModel || !state.authorized ? "A practice box opens here after steps 1 and 2."
                         : state.modelProblem ?? (state.enabled ? "Starting the model…" : "\(Product.name) is paused. Press ⌥A to turn it on."))
                        .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.system(size: 13)).padding(26).frame(width: 500, alignment: .leading).fixedSize(horizontal: false, vertical: true)
         .typoSurface()
    }

    private func step(_ number: Int, _ title: String, done: Bool, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .font(.system(size: 20)).foregroundStyle(done ? Color(nsColor: Theme.ink) : Theme.accent)
                .accessibilityLabel(done ? "Step \(number), done" : "Step \(number)")
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 15, weight: .semibold)).padding(.top, 1)
                content()
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func size(_ bytes: Int64) -> String { String(format: "%.2f", Double(bytes) / 1e9) }
    private var time: String {
        guard let left = download.left else { return "" }
        let minutes = Int((left / .seconds(60)).rounded(.up))
        return minutes < 2 ? ", about a minute left" : minutes < 90 ? ", about \(minutes) minutes left" : ", about \(Int((Double(minutes) / 60).rounded())) hours left"
    }

    @ViewBuilder private var model: some View {
        let total = size(download.file.size)
        switch download.state {
        case .waiting:
            Text(download.received > 0 ? "\(size(download.received)) of \(total) GB so far." : "\(total) GB, once. After the download, \(Product.name) works without the internet.")
                .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            if memory < 12 {
                Text("This Mac has \(memory) GB of memory and the model uses about 3.3 GB. Other apps may slow down.")
                    .foregroundStyle(Theme.accent).fixedSize(horizontal: false, vertical: true)
            }
            Button(download.received > 0 ? "Continue" : "Download") { download.start() }.keyboardShortcut(.defaultAction)
        case .running, .offline:
            ProgressView(value: Double(download.received), total: Double(download.file.size))
            HStack {
                Text(download.state == .offline ? "No connection. Trying again by itself." : "\(size(download.received)) of \(total) GB\(time)")
                    .foregroundStyle(Theme.secondary).monospacedDigit()
                Spacer()
                Button("Pause") { download.stop() }.controlSize(.small)
            }
        case .checking:
            ProgressView()
                .progressViewStyle(.linear)
            Text("Checking the file…").foregroundStyle(Theme.secondary)
        case .failed(let problem):
            Text(problem).foregroundStyle(Theme.accent).fixedSize(horizontal: false, vertical: true)
            Button("Try again") { download.start() }.keyboardShortcut(.defaultAction)
        case .done: EmptyView()
        }
    }
}

/// A plain text box with the Mac's own autocorrect off, so every fix comes
/// from this app.
private struct Practice: NSViewRepresentable {
    static let text = "teh quick test: i wnat ot see my tpyos fix themselvse"

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView(), box = scroll.documentView as! NSTextView
        box.appearance = NSAppearance(named: .aqua)
        box.backgroundColor = Theme.paper
        box.textColor = Theme.ink
        box.insertionPointColor = Theme.red
        box.isRichText = false
        box.font = .systemFont(ofSize: 15)
        box.textContainerInset = NSSize(width: 8, height: 9)
        box.isAutomaticSpellingCorrectionEnabled = false
        box.isContinuousSpellCheckingEnabled = false
        box.isAutomaticTextReplacementEnabled = false
        box.isAutomaticQuoteSubstitutionEnabled = false
        box.isAutomaticDashSubstitutionEnabled = false
        box.allowsUndo = true
        box.string = Self.text
        box.setAccessibilityLabel("Practice box")
        DispatchQueue.main.async {
            box.window?.makeFirstResponder(box)
            box.setSelectedRange(NSRange(location: (Self.text as NSString).length, length: 0))
        }
        return scroll
    }
    func updateNSView(_ view: NSScrollView, context: Context) {}
}
