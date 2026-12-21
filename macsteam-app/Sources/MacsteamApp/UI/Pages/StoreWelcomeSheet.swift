// The Store page's one-time welcome. It gives the same heads-up as the first-run
// sheets in Apple's apps: the Store is a handy shortcut, but Steam itself already
// adds games and OnlineFix fixes, so the app's Store is optional.
import AppKit
import GlassUI
import SwiftUI

struct StoreWelcomeSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let accent = Color(red: 1.0, green: 0.22, blue: 0.33)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Welcome to")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)
                Text("the Store")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
            }
            .padding(.bottom, 30)

            VStack(alignment: .leading, spacing: 24) {
                welcomeRow(
                    symbol: "cart.fill",
                    title: "An easy place to browse",
                    detail: "Browse Steam right here, add a game to your library, and let macSteam handle the rest.")
                welcomeRow(
                    symbol: "gamecontroller.fill",
                    title: "Steam can do it too",
                    detail: "You don’t really need this Store. You can add games in the native Steam app, and add OnlineFix fixes there as well.")
                welcomeRow(
                    symbol: "bolt.horizontal.circle.fill",
                    title: "Everything lives in one place",
                    detail: "OnlineFix, LuaTools fixes and MacGameFix are still available on each game’s page when you need them.")
            }

            Spacer(minLength: 28)

            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                Text("This is just a shortcut for browsing and adding games. "
                     + "It is not required to use Steam or OnlineFix, and you can keep using the real Steam app instead.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 22)

            HStack {
                Spacer()
                Button("Continue") { dismiss() }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(34)
        .frame(width: 560)
        .frame(minHeight: 650)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func welcomeRow(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 18) {
            Image(systemName: symbol)
                .font(.system(size: 29, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 44, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title3.weight(.semibold))
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
