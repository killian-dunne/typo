import AppKit
import SwiftUI

@MainActor
final class Status: ObservableObject {
    @Published var setupCounts = Analytics.setupDefault(.standard)
    @Published var enabled = true
    @Published var hasModel = true
    @Published var authorized = false
    @Published var loading = false
    @Published var modelProblem: String?
    @Published var shortcutProblem: String?
    @Published var running = false
    @Published var lastCheck: Date?
    @Published var detail = "Ready for your next sentence."
    @Published var launchAtLogin = false
    @Published var loginProblem: String?
    @Published var timing: CorrectionTiming = .smart
    @Published var ocrEnabled = false
    @Published var screenAccess = false
    @Published var pageStatus: String?
    var title: String {
        if !enabled { return "Paused" }
        if !hasModel { return "Needs setup" }
        if !authorized { return "Needs Accessibility" }
        if loading { return "Starting…" }
        if modelProblem != nil || !running { return "Unavailable" }
        return "Spelling is on"
    }
}

struct CountPreference: View {
    @Binding var shareCounts: Bool

    var body: some View {
        Toggle("Share install and weekly usage data", isOn: $shareCounts)
            .toggleStyle(.checkbox).font(.system(size: 12))
            .fixedSize(horizontal: false, vertical: true)
            .help("Send one count when spelling first runs and once each week spelling is on. No typing data or device ID is sent.")
    }
}

struct Panel: View {
    @ObservedObject var state: Status
    @AppStorage("shareCounts") private var shareCounts = false
    let toggle: () -> Void
    let grant: () -> Void
    let setTiming: (CorrectionTiming) -> Void
    let setOCR: (Bool) -> Void
    let screenSettings: () -> Void
    let login: (Bool) -> Void
    let setUp: () -> Void
    let uninstall: () -> Void
    let quit: () -> Void

    private func key(_ value: String) -> some View {
        Text(value).font(.system(size: 12, weight: .medium, design: .rounded))
            .frame(minWidth: 18, minHeight: 21)
            .padding(.horizontal, 3)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.primary.opacity(0.12)))
    }

    private func shortcut(_ label: String, _ letter: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
            Spacer()
            key("⌥")
            key(letter)
        }.accessibilityElement(children: .ignore).accessibilityLabel("\(label), Option \(letter)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Product.name).font(.system(size: 17, weight: .semibold))
                    HStack(spacing: 5) {
                        Circle().fill(state.running ? Color(nsColor: Theme.ink) : state.enabled ? Color(nsColor: Theme.red) : Theme.secondary)
                            .frame(width: 7, height: 7)
                        Text(state.title).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                }
                Spacer()
                Toggle("Spelling", isOn: Binding(get: { state.enabled }, set: { _ in toggle() }))
                    .labelsHidden().toggleStyle(.switch).accessibilityLabel("Spelling")
            }
            if !state.hasModel {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(Product.name) needs its language model first.")
                    Button("Set up \(Product.name)", action: setUp).buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12).background(Theme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            } else if !state.authorized {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Allow \(Product.name) to edit the field where you type. In Accessibility, turn on \(Product.name).")
                    Button("Open Accessibility Settings", action: grant).buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12).background(Theme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            } else if let problem = state.modelProblem {
                Text(problem).foregroundStyle(Theme.accent)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Apply fixes", selection: Binding(get: { state.timing }, set: setTiming)) {
                        ForEach(CorrectionTiming.allCases, id: \.self) { value in
                            Text(value.title).tag(value)
                        }
                    }.pickerStyle(.menu)
                    Text(!state.enabled ? "Press Option+A to resume." : state.timing == .manual
                         ? "Press Option+S to check and correct your text."
                         : state.timing == .smart ? "\(Product.name) rereads the whole sentence after every word and fixes earlier words while you type."
                         : "\(Product.name) waits for a pause. Option+S checks your text now.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(spacing: 10) {
                shortcut("Turn spelling on or off", "A")
                Divider()
                shortcut("Check all text in the box", "S")
                Divider()
                shortcut("Undo the last fix", "Z")
            }.padding(12)
             .background(Color(nsColor: Theme.paper), in: RoundedRectangle(cornerRadius: 12))
             .overlay(RoundedRectangle(cornerRadius: 12).stroke(.primary.opacity(0.08)))
            if let error = state.shortcutProblem { Text(error).foregroundStyle(Theme.accent) }
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Use nearby text (OCR)", isOn: Binding(get: { state.ocrEnabled }, set: setOCR))
                    .toggleStyle(.switch).controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !state.ocrEnabled {
                    Text("Reads names in the window, so they stay as you typed them. Needs Screen Recording.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                } else if state.ocrEnabled && !state.screenAccess {
                    Text("OCR needs Screen Recording access. Spelling checks still work without access.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    Button("Open Screen Recording Settings", action: screenSettings)
                } else if state.ocrEnabled {
                    Text(state.pageStatus ?? "When a word looks odd, \(Product.name) reads nearby text in the window to spot names. No images are saved.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if state.running {
                VStack(alignment: .leading, spacing: 4) {
                    if let checked = state.lastCheck {
                        Text("Last check at \(checked.formatted(date: .omitted, time: .standard))")
                            .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    }
                    Text(state.detail).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
            }
            Divider()
            HStack {
                Toggle("Open at login", isOn: Binding(get: { state.launchAtLogin }, set: login)).toggleStyle(.checkbox)
                Spacer()
                if let page = Product.page { Link("Version \(Product.version)", destination: page).font(.system(size: 12)) }
            }
            CountPreference(shareCounts: Binding(get: { shareCounts }, set: {
                shareCounts = $0
                state.setupCounts = $0
            }))
            if let error = state.loginProblem { Text(error).font(.caption).foregroundStyle(Theme.accent) }
            HStack(spacing: 5) {
                Image(systemName: "lock.fill").font(.caption)
                Text("Text stays on your Mac").font(.system(size: 12))
                Spacer()
                Button("Uninstall…", action: uninstall).buttonStyle(.plain)
                Text("·").accessibilityHidden(true)
                Button("Quit", action: quit).buttonStyle(.plain).accessibilityLabel("Quit \(Product.name)")
            }.foregroundStyle(Theme.secondary)
        }.font(.system(size: 13))
         .padding(18).frame(width: 318, alignment: .leading).fixedSize(horizontal: false, vertical: true)
         .typoSurface()
    }
}

@MainActor
final class Feedback {
    private var hud: NSPanel?
    private var dismissal: Task<Void, Never>?

    func show(_ message: String, icon: String, top: Bool = false) {
        dismissal?.cancel()
        hud?.orderOut(nil)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) else { return }
        let label = HStack(spacing: 9) {
            Image(systemName: icon).foregroundStyle(Theme.accent)
            Text(message).foregroundStyle(Color(nsColor: Theme.ink)).font(.system(size: 14, weight: .medium))
        }.padding(.horizontal, 17).padding(.vertical, 11)
         .background(Color(nsColor: Theme.cream), in: Capsule())
        let view = NSHostingView(rootView: label)
        let size = view.fittingSize
        let box = NSRect(x: screen.visibleFrame.midX - size.width / 2, y: top ? screen.visibleFrame.maxY - size.height - 12 : screen.visibleFrame.minY + 68,
                         width: size.width, height: size.height)
        let panel = NSPanel(contentRect: box, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.contentView = view
        panel.orderFrontRegardless()
        hud = panel
        dismissal = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.hud?.orderOut(nil)
            self?.hud = nil
        }
    }
}
