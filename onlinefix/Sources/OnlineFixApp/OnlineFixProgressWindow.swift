// A live window that shows what an OnlineFix install is doing, step by step.
//
// The download, archive listing and extraction happen before the converter window
// can open; this window starts with the first click, keeps a running percentage and
// prints every step. When a step throws, the operation is marked failed and stops
// instead of leaving a spinner or a 0% card behind.
import AppKit
import Combine
import SwiftUI

@MainActor
final class InstallProgressModel: ObservableObject {
    struct Line: Identifiable {
        let id = UUID()
        let at: Date
        let text: String
    }

    let title: String
    let subtitle: String
    let startedAt = Date()

    @Published var status: String
    @Published var fraction: Double = 0
    @Published var lines: [Line] = []
    @Published var failed = false
    @Published var finished = false
    @Published var error: String?
    @Published var updatedAt = Date()

    init(title: String, subtitle: String, status: String) {
        self.title = title
        self.subtitle = subtitle
        self.status = status
        append(status)
    }

    private func append(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lines.append(Line(at: Date(), text: trimmed))
        if lines.count > 500 { lines.removeFirst(lines.count - 500) }
        updatedAt = Date()
    }

    /// Adds a detail line and, when known, the overall completion fraction (0...1).
    func report(_ text: String, fraction: Double? = nil, status: String? = nil) {
        guard !finished else { return }
        if let fraction { self.fraction = min(max(fraction, 0), 1) }
        self.status = status ?? text
        append(text)
    }

    func set(_ status: String, fraction: Double? = nil) {
        guard !finished else { return }
        if let fraction { self.fraction = min(max(fraction, 0), 1) }
        self.status = status
        updatedAt = Date()
    }

    func finish(_ message: String) {
        fraction = 1
        failed = false
        finished = true
        error = nil
        status = message
        append("✓ \(message)")
    }

    func fail(_ message: String) {
        failed = true
        finished = true
        error = message
        status = "Install failed"
        append("✗ FAILED: \(message)")
    }
}

struct InstallProgressView: View {
    @ObservedObject var model: InstallProgressModel
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                progressBox
                if let error = model.error {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                        Text(error)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }
                log
            }
            .padding(20)
            Divider()
            footer
        }
        .frame(minWidth: 760, minHeight: 540)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: model.failed ? "exclamationmark.triangle.fill"
                  : (model.finished ? "checkmark.seal.fill" : "arrow.down.circle.fill"))
                .font(.system(size: 32))
                .foregroundStyle(model.failed ? .red : (model.finished ? .green : .accentColor))
            VStack(alignment: .leading, spacing: 3) {
                Text(model.title)
                    .font(.title2.weight(.semibold))
                Text(model.subtitle)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                TimelineView(.periodic(from: model.startedAt, by: 1)) { context in
                    let elapsed = max(0, Int(context.date.timeIntervalSince(model.startedAt)))
                    Text("Elapsed \(elapsed)s · last update "
                        + model.updatedAt.formatted(date: .omitted, time: .standard))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private var progressBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(model.status)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(model.failed ? .red : .primary)
                    .textSelection(.enabled)
                Spacer()
                Text("\(Int((min(max(model.fraction, 0), 1) * 100).rounded()))%")
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(model.failed ? .red : .secondary)
            }
            ProgressView(value: min(max(model.fraction, 0), 1))
                .progressViewStyle(.linear)
                .tint(model.failed ? .red : (model.finished ? .green : .accentColor))
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    }

    private var log: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Details")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(model.lines) { line in
                            HStack(alignment: .top, spacing: 8) {
                                Text(line.at, format: .dateTime.hour().minute().second())
                                    .foregroundStyle(.tertiary)
                                Text(line.text)
                                    .foregroundStyle(line.text.hasPrefix("✗") ? .red : .primary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .font(.caption.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                        }
                    }
                    .padding(10)
                }
                .background(Color(nsColor: .textBackgroundColor).opacity(0.6),
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                .onChange(of: model.lines.count) { _, _ in
                    if let last = model.lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            Text(model.failed
                 ? "The install stopped because a step failed. Nothing else was attempted."
                 : (model.finished ? "Finished." : "Working… keep this window open until it finishes."))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if model.finished {
                Button("Close", action: onClose)
                    .buttonStyle(.glass)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }
}

@MainActor
final class InstallProgressWindowController: NSWindowController, NSWindowDelegate {
    static let shared = InstallProgressWindowController()
    private(set) var model: InstallProgressModel?
    private var hosting: NSHostingController<InstallProgressView>?

    private override init(window: NSWindow?) { super.init(window: window) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Opens a fresh progress window and returns its model. Called on the main actor
    /// as soon as an install starts; the same controller is reused for the next run.
    func begin(title: String, subtitle: String, status: String) -> InstallProgressModel {
        let model = InstallProgressModel(title: title, subtitle: subtitle, status: status)
        self.model = model
        let view = InstallProgressView(model: model, onClose: { [weak self] in
            self?.close()
        })
        let hosting = NSHostingController(rootView: view)
        self.hosting = hosting
        let window = self.window ?? NSWindow(contentViewController: hosting)
        window.contentViewController = hosting
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 800, height: 580))
        window.center()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return model
    }

    func windowWillClose(_ notification: Notification) {
        // Keep model/controller around so a finished report can still be read by
        // callers; the next begin() replaces it.
        window = nil
    }
}

/// Sends progress lines from worker threads to the main-actor progress window in
/// strict order. Safe to capture in the `@Sendable` callbacks used by downloads and
/// extraction; one drain task on the main actor processes the queue in order and
/// never lets a late line overwrite a finished/failed state.
final class InstallProgressRelay: @unchecked Sendable {
    private let model: InstallProgressModel?
    private let lock = NSLock()
    private var pending: [@MainActor (InstallProgressModel) -> Void] = []
    private var draining = false

    init(_ model: InstallProgressModel?) { self.model = model }

    var isActive: Bool { model != nil }

    private func enqueue(_ operation: @escaping @MainActor (InstallProgressModel) -> Void) {
        guard model != nil else { return }
        lock.lock()
        pending.append(operation)
        let start = !draining
        if start { draining = true }
        lock.unlock()
        if start {
            Task { @MainActor in self.drain() }
        }
    }

    @MainActor
    private func drain() {
        while true {
            lock.lock()
            guard !pending.isEmpty else {
                draining = false
                lock.unlock()
                return
            }
            let operation = pending.removeFirst()
            lock.unlock()
            if let model { operation(model) }
        }
    }

    func report(_ text: String, fraction: Double? = nil) {
        let value = fraction ?? Self.fraction(for: text)
        enqueue { $0.report(text, fraction: value) }
    }

    func set(_ status: String, fraction: Double? = nil) {
        enqueue { $0.set(status, fraction: fraction) }
    }

    func finish(_ message: String) {
        enqueue { $0.finish(message) }
    }

    func fail(_ message: String) {
        enqueue { $0.fail(message) }
    }

    /// Parses the percentage tools already print (`… 40%` / `… 42% (5 MB)`) and
    /// maps it into the overall bar's range for that phase.
    static func fraction(for text: String) -> Double? {
        let lower = text.lowercased()
        if lower.contains("looking for") || lower.contains("contacting") { return 0.04 }
        if lower.contains("reading") && lower.contains("online-fix") { return 0.06 }
        if lower.contains("using ") { return 0.07 }
        if lower.contains("downloading ") {
            if let p = percent(in: text) { return 0.12 + 0.18 * Double(p) / 100 }
            return 0.12
        }
        if lower.contains("downloaded ") { return 0.31 }
        if lower.contains("extracting ") {
            if let p = percent(in: text) { return 0.32 + 0.30 * Double(p) / 100 }
            return 0.32
        }
        if lower.contains("preparing the dll") || lower.contains("preparing the onlinefix") {
            return 0.66
        }
        if lower.contains("analyzing") { return 0.72 }
        if lower.contains("extracted ") { return 0.76 }
        // Converter fallback (Windows/Wine) steps.
        if lower.contains("reading the fix") { return 0.04 }
        if lower.contains("reading ") { return 0.08 }
        if lower.contains("building the fix") { return 0.16 }
        if lower.contains("plan:") { return 0.20 }
        if lower.contains("copying ") {
            if let range = text.range(of: #"\((\d+) of (\d+)\)"#, options: .regularExpression) {
                let inner = String(text[range]).dropFirst().dropLast()
                let parts = inner.components(separatedBy: " of ")
                if parts.count == 2, let i = Int(parts[0]), let n = Int(parts[1]), n > 0 {
                    return 0.22 + 0.30 * Double(i) / Double(n)
                }
            }
            return 0.27
        }
        if lower.contains("checking the installed fix") { return 0.62 }
        if lower.contains("editing ") { return 0.68 }
        if lower.contains("installing ") || lower.contains("patching") || lower.contains("putting ")
            || lower.contains("removing ") { return 0.75 }
        if lower.contains("signing ") { return 0.94 }
        if lower.contains("converting ") { return 0.10 }
        return nil
    }

    private static func percent(in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"(\d{1,3})%"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return Int(text[range])
    }
}
