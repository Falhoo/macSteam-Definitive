// Install › CrossOver: the screen the Install button shows before macSteam
// downloads CrossOver, because macSteam activates it without a CodeWeavers licence.
//
// It says what CrossOver is for, what the download is, and that a licence is still
// the right thing to buy; the licence warning is the point of the screen, so it
// sits above the buttons and is not something to click through by habit.
import AppKit
import GlassUI
import NotProtonApp
import SwiftUI

/// What the sheet is asked: the Install page's offer to download CrossOver.
struct CrossOverOffer: Identifiable {
    let id = UUID()
    /// The CrossOver already on this Mac, when there is one, so the sheet can say
    /// that macSteam installs beside it.
    var nearby: String?
    /// How the sheet answers: Preview, Normal, or nil for Cancel.
    let answer: (CrossOverInstaller.Channel?) -> Void
}

struct CrossOverInstallSheet: View {
    let offer: CrossOverOffer

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.tint)
                    .frame(width: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Install CrossOver?")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                    Text("About 700 MB, from CodeWeavers. macSteam activates it. Choose "
                         + "CrossOver Preview (requires a CodeWeavers sign-in) or Normal CrossOver "
                         + "(the latest stable release, no sign-in).")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Label("About buying CrossOver", systemImage: "heart.text.square.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.orange)
                Text(CrossOverInstaller.purchaseMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Link(destination: URL(string: "https://www.codeweavers.com/store")!) {
                    Label("codeweavers.com/store", systemImage: "arrow.up.right.square")
                        .font(.callout.weight(.medium))
                }
                .buttonStyle(.link)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 18))

            if let nearby = offer.nearby {
                Text(nearby)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            HStack {
                Button("Buy CrossOver…") {
                    NSWorkspace.shared.open(URL(string: "https://www.codeweavers.com/store")!)
                }
                .buttonStyle(.glass)
                Spacer()
                Button("Cancel") { offer.answer(nil) }
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
                Button("Install Normal Version") { offer.answer(.stable) }
                    .buttonStyle(.glass)
                    .help("Latest stable CrossOver release — no sign-in needed.")
                Button("Install Preview") { offer.answer(.preview) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .help("CrossOver Preview — requires a CodeWeavers sign-in.")
            }
        }
        .padding(24)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
    }
}
