// Install › CrossOver: the screen the Install button shows before macSteam
// downloads CrossOver, because macSteam activates it without a CodeWeavers licence.
//
// It says what CrossOver is for, what the download is, and that a licence is still
// the right thing to buy; the licence warning is the point of the screen, so it
// sits above the buttons and is not something to click through by habit.
import AppKit
import GlassUI
import SwiftUI

/// What the sheet is asked: the Install page's offer to download CrossOver.
struct CrossOverOffer: Identifiable {
    let id = UUID()
    /// The CrossOver already on this Mac, when there is one, so the sheet can say
    /// that macSteam installs beside it.
    var nearby: String?
    /// How the sheet answers.
    let answer: (Bool) -> Void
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
                    Text("About 700 MB, from CodeWeavers. macSteam activates it, so there is no "
                         + "patcher to install and no account to sign in to.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Label("About buying CrossOver", systemImage: "heart.text.square.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.orange)
                Text("macSteam activates CrossOver without a licence so that fixes for games "
                     + "Steam no longer runs work out of the box. We do not condone piracy, and "
                     + "we are not pretending this is a purchase: if you can, buy CrossOver "
                     + "from CodeWeavers. It is the one company shipping this, and buying it is "
                     + "what keeps CrossOver coming.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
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
                Button("Cancel") { offer.answer(false) }
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
                Button("Download CrossOver") { offer.answer(true) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560, height: 420)
    }
}
