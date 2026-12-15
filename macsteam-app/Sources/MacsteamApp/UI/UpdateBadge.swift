// The little update badge in the window's corner: Sparkle looks after updates, this
// says where one has got to — looking, found, downloading, ready to restart — so a
// new macSteam does not arrive silently and wait for someone to go hunting in a menu.
import AppKit
import GlassUI
import SwiftUI

struct UpdateBadge: View {
    @ObservedObject private var updater = UpdaterManager.shared
    @State private var hovering = false

    var body: some View {
        Button {
            updater.checkForUpdates()
        } label: {
            label
        }
        .buttonStyle(.plain)
        .help(updater.statusText)
        .accessibilityLabel(updater.statusText)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
    }

    /// A version number only when there is one to name, so the badge is a dot in the
    /// corner most of the time and a small pill when something is waiting.
    private var label: some View {
        HStack(spacing: 6) {
            // Fixed box so the glyph stays centered in the badge for every state:
            // a smaller symbol otherwise sits 1–2 pt left of the background's centre.
            glyph
                .frame(width: 16, height: 16)
            if let version = updater.state.version {
                Text(version)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(needsAction ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            }
        }
        .padding(.horizontal, updater.state.version == nil ? 6 : 9)
        .padding(.vertical, 4)
        .background {
            if updater.state.version != nil {
                Capsule()
                    .fill(needsAction ? Color.accentColor.opacity(hovering ? 0.30 : 0.22)
                                      : Color.primary.opacity(hovering ? 0.12 : 0.06))
                    .overlay {
                        Capsule().strokeBorder(
                            needsAction ? Color.accentColor.opacity(0.45)
                                        : Color.primary.opacity(0.10),
                            lineWidth: 1)
                    }
            }
        }
        .contentShape(.rect)
        .opacity(opacity)
    }

    @ViewBuilder
    private var glyph: some View {
        switch updater.state {
        case .checking:
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.8)
                .frame(width: 16, height: 16)
        case .downloading:
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.8)
                .frame(width: 16, height: 16)
        case .available:
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.pulse, options: .repeating, isActive: true)
        case .ready:
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.pulse, options: .repeating, isActive: true)
        case .upToDate:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.green.opacity(0.85))
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
        case .idle:
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    /// An update found or downloaded is the only state worth drawing attention to.
    private var needsAction: Bool {
        switch updater.state {
        case .available, .ready: true
        default: false
        }
    }

    private var opacity: Double {
        switch updater.state {
        case .idle: hovering ? 1 : 0.55
        case .upToDate: 1
        default: 1
        }
    }
}
