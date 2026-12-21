// Headless install-progress tracking. There is no separate progress window: the
// store card and the app's status area show a percentage bar, and the converter
// window keeps its own bar for the conversion step.
import Foundation

public enum OnlineFixProgress {
    /// Parses the percentage tools already print (`… 40%` / `… 42% (5 MB)`) and
    /// maps it into the overall bar's range for that phase.
    public static func fraction(for text: String) -> Double? {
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
        if lower.contains("analyzing") || lower.contains("analyzed package")
            || lower.contains("opening the converter") {
            return 0.95
        }
        if lower.contains("extracted ") { return 0.76 }
        if lower.contains("package ready") || lower.contains("converter window opened")
            || lower.contains("onlinefix installed") {
            return 1.0
        }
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

/// Relays progress lines from worker threads to a lightweight observer. The
/// separate progress window is intentionally gone; this only feeds the inline
/// percentage bar. Safe to capture in the `@Sendable` callbacks used by
/// downloads and extraction.
final class InstallProgressRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private let onUpdate: @Sendable (String, Double?) -> Void

    init(_ onUpdate: @escaping @Sendable (String, Double?) -> Void = { _, _ in }) {
        self.onUpdate = onUpdate
    }

    private func emit(_ text: String, _ fraction: Double?) {
        lock.lock()
        if finished { lock.unlock(); return }
        lock.unlock()
        onUpdate(text, fraction)
    }

    func report(_ text: String, fraction: Double? = nil) {
        emit(text, fraction ?? Self.fraction(for: text))
    }

    func set(_ status: String, fraction: Double? = nil) {
        emit(status, fraction)
    }

    func finish(_ message: String) {
        lock.lock()
        if finished { lock.unlock(); return }
        finished = true
        lock.unlock()
        // Completion has no at-rest percentage. The UI hides its inline bar on
        // nil; sending 1.0 here would look like a finished check while the store
        // card can still render a stale step at 68%.
        onUpdate(message, nil)
    }

    func fail(_ message: String) {
        lock.lock()
        if finished { lock.unlock(); return }
        finished = true
        lock.unlock()
        onUpdate("✗ FAILED: " + message, nil)
    }

    static func fraction(for text: String) -> Double? {
        OnlineFixProgress.fraction(for: text)
    }
}
