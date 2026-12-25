// Store detail: the macsteamplus-style game preview (header art, credits, badges,
// genres/tags, description, screenshots) plus the normal macSteam add flow and the
// game's tools: OnlineFix install/uninstall/progress, LucasTools fixes, MacGameFix,
// open in library and remove from library.
import AppKit
import GlassUI
import SwiftUI

struct StoreDetailView: View {
    @ObservedObject var model: StoreModel
    @ObservedObject private var gameFix = StoreMacGameFixModel.shared

    @State private var expandedAbout = false
    @State private var shownScreenshots = 6
    @State private var viewer: StoreViewerItem?

    /// Expensive Store payloads are derived once here, not in every body pass
    /// (about text concatenation, genre/tag deduplication, screenshot slices).
    private struct DerivedDetail {
        let aboutLength: Int
        let description: String
        let aboutText: Text
        let canExpandAbout: Bool
        let genres: [String]
        let screenshots: [StoreScreenshot]
    }

    private struct DerivedKey: Equatable {
        let appID: Int
        let details: StoreAppDetails
        let tags: [String]
    }

    @State private var derivedKey: DerivedKey?
    @State private var derivedValue: DerivedDetail?

    private func cachedDerived(_ details: StoreAppDetails, tags: [String]) -> DerivedDetail {
        let key = DerivedKey(appID: appID, details: details, tags: tags)
        if key == derivedKey, let derivedValue { return derivedValue }
        let value = derive(details, tags: tags)
        // Persist the derived value outside this body pass; the first pass still
        // returns it directly, and every later pass reuses it.
        Task { @MainActor in
            self.derivedKey = key
            self.derivedValue = value
        }
        return value
    }

    private func derive(_ details: StoreAppDetails, tags: [String]) -> DerivedDetail {
        let description = details.shortDescription
        let aboutLength = details.about.reduce(0) { $0 + $1.text.count }
        let canExpand = !details.about.isEmpty
            && aboutLength > description.count + 40
        var seen = Set<String>()
        let genres = (details.genres + tags).filter {
            !$0.isEmpty && seen.insert($0.lowercased()).inserted
        }
        // Build the styled About text once per detail payload. Use AttributedString
        // rather than deprecated Text concatenation.
        var attributed = AttributedString()
        for run in details.about {
            var piece = AttributedString(run.text)
            switch run.style {
            case .heading:
                piece.font = .system(size: 16, weight: .bold, design: .rounded)
            case .bold:
                piece.inlinePresentationIntent = .stronglyEmphasized
            case .italic:
                piece.inlinePresentationIntent = .emphasized
            case .body:
                break
            }
            attributed += piece
        }
        let aboutText = Text(attributed)
        return DerivedDetail(aboutLength: aboutLength, description: description,
                             aboutText: aboutText, canExpandAbout: canExpand,
                             genres: genres, screenshots: details.screenshots)
    }

    private var appID: Int {
        model.selected?.appID ?? model.detail?.appID ?? 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                topBar
                detailCard
                if let details = model.detail {
                    let derived = cachedDerived(details, tags: model.detailTags)
                    drmNotice(details.drm)
                    pills(derived)
                    description(derived, details: details)
                    screenshots(derived.screenshots)
                }
                actionCard
                onlineFixCard
                macGameFixCard
                luaFixesCard
            }
            .frame(maxWidth: 1120, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 22)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity)
            .transaction { transaction in
                // Scrolling never animates the page stack; only deliberate
                // state-driven transitions (e.g. Read More) opt back in.
                transaction.animation = nil
            }
        }
        .scrollContentBackground(.hidden)
        .onExitCommand { model.goBack() }
        .onChange(of: appID) { _, _ in
            expandedAbout = false
            shownScreenshots = 6
            viewer = nil
            derivedKey = nil
            derivedValue = nil
        }
        .task(id: appID) {
            guard appID > 0 else { return }
            await gameFix.look(appID: appID)
        }
        .sheet(item: $viewer) { item in
            StoreImageViewerSheet(item: item)
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                model.goBack()
            } label: {
                Label(model.mode == .trending ? "Back to Trending" : "Back to Results",
                      systemImage: "chevron.left")
            }
            .buttonStyle(.glass)
            .keyboardShortcut(.cancelAction)
            .disabled(model.addingAppID != nil || model.onlineBusy)
            .help(model.addingAppID != nil || model.onlineBusy
                  ? "Wait for the current operation to finish"
                  : "Return to the store grid")

            Spacer(minLength: 10)

            StoreCountPill(
                symbol: model.provider == .luaTools
                    ? "gauge.with.dots.needle.33percent" : "shippingbox.fill",
                text: model.provider == .luaTools ? "Adds with LuaTools" : "Adds with Hubcap")
                .help("Change the Lua source in Settings")
        }
    }

    // MARK: Detail card

    private var detailCard: some View {
        GlassCard(cornerRadius: 28) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 18) {
                    Button {
                        openViewer(urlString: model.detailArtURL,
                                   title: model.detailName, appID: appID)
                    } label: {
                        StoreArtImage(urlString: model.detailArtURL, appID: appID,
                                      targetWidth: 560, cornerRadius: 12)
                            .frame(width: 252)
                    }
                    .buttonStyle(.plain)
                    .help("View the header art larger")
                    .accessibilityLabel("Header art for \(model.detailName), view larger")

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(model.detailName)
                                .font(.system(size: 21, weight: .bold, design: .rounded))
                                .lineLimit(2)
                                .truncationMode(.tail)
                                .textSelection(.enabled)
                            if model.detailLoading {
                                ProgressView().controlSize(.small)
                            }
                            Spacer(minLength: 8)
                            Button("View on Steam", systemImage: "arrow.up.right") {
                                model.openSteamPage(appID: appID)
                            }
                            .buttonStyle(.link)
                            .font(.callout.weight(.medium))
                            .accessibilityLabel("View on Steam, opens the store page in your browser")
                        }

                        if let detail = model.detail {
                            credits(detail)
                            badges(detail)
                            if detail.comingSoon {
                                StorePill(text: "Coming soon", symbol: "clock.fill", tint: .orange)
                            }
                        } else if let error = model.detailError {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Store details aren’t available for this app.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                Text(error)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .textSelection(.enabled)
                                Button("Retry", systemImage: "arrow.clockwise") {
                                    model.retryDetail()
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                        } else {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Loading Steam store details…")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(18)
        }
    }

    private func credits(_ details: StoreAppDetails) -> some View {
        let developers = details.developers.prefix(3).joined(separator: ", ")
        let publishers = details.publishers.prefix(3).joined(separator: ", ")
        let release = details.releaseDate ?? (details.comingSoon ? "Coming soon" : "")
        return VStack(alignment: .leading, spacing: 4) {
            if !developers.isEmpty { creditRow("Developer", developers) }
            if !publishers.isEmpty { creditRow("Publisher", publishers) }
            if !release.isEmpty {
                creditRow(details.comingSoon ? "Coming" : "Release Date", release)
            }
        }
    }

    private func creditRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Text(value)
                .font(.callout)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func badges(_ details: StoreAppDetails) -> some View {
        StoreFlowLayout(spacing: 6) {
            if let price = details.price {
                StorePricePill(price: price)
            } else if details.comingSoon {
                StorePill(text: "Coming soon", symbol: "clock.fill", tint: .orange)
            }
            if let score = details.metacritic, score > 0 {
                StorePill(text: "Metacritic \(score)", symbol: "star.fill",
                          tint: score >= 75 ? .green : .orange)
            }
            StorePill(text: "App \(details.appID)", symbol: "number")
            if let drm = details.drm {
                StorePill(text: drm.badgeLabel, symbol: "exclamationmark.shield.fill",
                          tint: drm.severity == .critical ? .red : .orange)
                    .help(drm.accessibilitySummary)
            }
        }
    }

    @ViewBuilder
    private func drmNotice(_ drm: ExternalDRM?) -> some View {
        if let drm {
            let color: Color = drm.severity == .critical ? .red : .orange
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(color)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(drm.summaryText)
                        .font(.callout.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = drm.detailText {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .glassSurface(cornerRadius: 16, tint: color.opacity(0.07))
        }
    }

    @ViewBuilder
    private func pills(_ derived: DerivedDetail) -> some View {
        let items = derived.genres
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Genres & Tags")
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .tracking(0.7)
                    .foregroundStyle(.secondary)
                StoreFlowLayout(spacing: 6) {
                    ForEach(items, id: \.self) { item in
                        Text(item)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(.primary.opacity(0.07), in: Capsule())
                            .overlay(Capsule().strokeBorder(.primary.opacity(0.09), lineWidth: 0.75))
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Genres and tags: \(items.joined(separator: ", "))")
        }
    }

    @ViewBuilder
    private func description(_ derived: DerivedDetail, details: StoreAppDetails) -> some View {
        if !derived.description.isEmpty || !details.about.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if !derived.description.isEmpty {
                    Text(derived.description)
                        .font(.body)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                let showAbout = !details.about.isEmpty
                    && (expandedAbout || !derived.canExpandAbout)
                if showAbout {
                    derived.aboutText
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .transition(.opacity)
                }
                if derived.canExpandAbout {
                    Button(expandedAbout ? "Show Less" : "Read More") {
                        withAnimation(.smooth(duration: 0.22)) { expandedAbout.toggle() }
                    }
                    .buttonStyle(.link)
                    .font(.callout.weight(.medium))
                    .accessibilityLabel(expandedAbout ? "Show less description" : "Read more description")
                }
            }
        }
    }

    @ViewBuilder
    private func screenshots(_ shots: [StoreScreenshot]) -> some View {
        if !shots.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Screenshots")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 330), spacing: 10)],
                          alignment: .leading, spacing: 10) {
                    ForEach(Array(shots.prefix(shownScreenshots).enumerated()), id: \.offset) { index, shot in
                        Button {
                            openViewer(urlString: shot.full,
                                       title: "\(model.detailName) — Screenshot \(index + 1)")
                        } label: {
                            StoreArtImage(urlString: shot.thumbnail, targetWidth: 620,
                                          aspectRatio: 16.0 / 9.0, cornerRadius: 12)
                        }
                        .buttonStyle(.plain)
                        .help("View screenshot larger")
                        .accessibilityLabel("Screenshot \(index + 1), view larger")
                    }
                }
                HStack(spacing: 8) {
                    if shots.count > shownScreenshots {
                        Button("Show More", systemImage: "plus.circle") {
                            shownScreenshots += 6
                        }
                        .buttonStyle(.glass)
                    } else if shots.count > 6 && shownScreenshots > 6 {
                        Button("Show Less", systemImage: "minus.circle") {
                            shownScreenshots = 6
                        }
                        .buttonStyle(.glass)
                    }
                }
            }
        }
    }

    private func openViewer(urlString: String?, title: String, appID: Int? = nil) {
        guard let urlString, !urlString.isEmpty else { return }
        viewer = StoreViewerItem(urlString: urlString, title: title, appID: appID)
    }

    // MARK: Add / remove / library

    private var actionCard: some View {
        GlassCard(cornerRadius: 24) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    if model.isConfigured(appID) {
                        Label("In your macSteam library", systemImage: "checkmark.circle.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.green)
                    } else if model.detailSteamOwned {
                        Label("Already in your Steam library", systemImage: "checkmark.circle.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.green)
                    } else {
                        Label("Not in your library yet", systemImage: "plus.circle")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    StoreCountPill(
                        symbol: model.provider == .luaTools
                            ? "gauge.with.dots.needle.33percent" : "shippingbox.fill",
                        text: "Source: \(model.provider.title)")
                }

                HStack(spacing: 10) {
                    if model.isConfigured(appID) {
                        Button("Open in Library", systemImage: "arrow.up.forward.app") {
                            model.openInLibrary(appID: appID, name: model.detailName)
                        }
                        .buttonStyle(.glass)
                        .disabled(model.openingLibrary)
                        if model.openingLibrary {
                            ProgressView().controlSize(.small)
                        }
                        Button("Remove from Library…", systemImage: "trash", role: .destructive) {
                            model.removeFromLibrary(appID: appID, name: model.detailName)
                        }
                        .buttonStyle(.glass)
                        .disabled(model.removing)
                    } else if model.detailSteamOwned {
                        Text("Steam already makes this game available to your account, including through Steam Family sharing. macSteam won't add a second copy.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Button {
                            model.add(appID: appID, name: model.detailName)
                        } label: {
                            HStack(spacing: 8) {
                                if model.addingAppID == appID {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "plus.circle.fill")
                                }
                                Text(model.addingAppID == appID
                                     ? "Adding…"
                                     : "Add to Library with \(model.provider.title)")
                            }
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        .disabled(!model.canAdd(appID: appID))
                    }
                    Spacer(minLength: 8)
                    Button("Open in Steam", systemImage: "gamecontroller") {
                        if let url = URL(string: "steam://store/\(appID)") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.glass)
                    .help("Open this game's page in Steam")
                }

                if !model.addStatus.isEmpty {
                    StoreStatusLine(text: model.addStatus, tone: model.addStatusTone,
                                    isBusy: model.addingAppID == appID)
                }
                if !model.removeMessage.isEmpty {
                    StoreStatusLine(text: model.removeMessage, tone: model.removeTone,
                                    isBusy: model.removing)
                }
                if !model.libraryOpenMessage.isEmpty {
                    StoreStatusLine(text: model.libraryOpenMessage, tone: model.libraryOpenTone,
                                    isBusy: model.openingLibrary)
                }

                Text("Uses the Lua source selected in Settings (\(model.provider.title)). "
                     + "Adding writes the Lua and depot manifests; Steam then installs the game. "
                     + "If OnlineFix has a fix for the game, macSteam asks whether to install it after adding.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
    }

    // MARK: OnlineFix

    private var onlineFixCard: some View {
        GlassCard(cornerRadius: 24) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label("OnlineFix", systemImage: "bolt.horizontal.circle.fill")
                        .font(.headline)
                    if model.onlineChecking {
                        ProgressView().controlSize(.small)
                    }
                    Spacer(minLength: 8)
                    if let status = model.onlineStatus {
                        if status.fixInstalled {
                            StorePill(text: "Installed", symbol: "checkmark",
                                      tint: status.photonIssue == nil ? .green : .orange)
                        } else if status.inList {
                            StorePill(text: "In My Games", symbol: "list.bullet", tint: .secondary)
                        }
                    }
                    if let probe = model.onlineProbe {
                        if probe.state == "error" {
                            StorePill(text: "Check failed", symbol: "exclamationmark.triangle",
                                      tint: .orange)
                        } else if probe.state == "gdk_only" {
                            if model.onlineStatus?.gdkRestricted == true {
                                StorePill(text: "Xbox Live",
                                          symbol: "person.crop.circle.badge.exclamationmark",
                                          tint: .secondary)
                            } else {
                                StorePill(text: "Fix found", symbol: "arrow.down.circle.fill",
                                          tint: .blue)
                            }
                        } else if probe.available {
                            StorePill(text: model.onlineStatus?.gdkRestricted == true
                                      ? "Fix found (Xbox Live)" : "Fix found",
                                      symbol: "arrow.down.circle.fill",
                                      tint: model.onlineStatus?.gdkRestricted == true
                                          ? .secondary : .blue)
                        } else {
                            StorePill(text: "Not found", symbol: "minus", tint: .secondary)
                        }
                    }
                }

                Text(model.onlineStateText)
                    .font(.callout)
                    .foregroundStyle(onlineStateColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)

                HStack(spacing: 8) {
                    Button(model.onlineInstallTitle) {
                        model.installOnlineFix(appID: appID, name: model.detailName)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(!model.canInstallOnlineFix)
                    .help(model.canInstallOnlineFix
                          ? "Download and install OnlineFix for this game"
                          : "OnlineFix needs the game's folder in Steam; install the game in Steam first")
                    Button("Uninstall", systemImage: "trash", role: .destructive) {
                        model.uninstallOnlineFix(appID: appID, name: model.detailName)
                    }
                    .buttonStyle(.glass)
                    .disabled(!model.canUninstallOnlineFix)
                    if model.onlineBusy {
                        ProgressView().controlSize(.small)
                    }
                }

                if let progress = model.onlineProgress {
                    HStack(spacing: 8) {
                        ProgressView(value: min(max(progress, 0), 1))
                            .progressViewStyle(.linear)
                        Text("\(Int((min(max(progress, 0), 1) * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("OnlineFix progress \(Int((min(max(progress, 0), 1) * 100).rounded())) percent")
                }

                if !model.onlineMessage.isEmpty {
                    Text(model.onlineMessage)
                        .font(.caption)
                        .foregroundStyle(onlineMessageColor)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("Install downloads the game's fix for a Windows build. On a native Mac "
                     + "build it detects the game's Photon app id and patches it in place, with "
                     + "no DLL conversion; a Mac build that cannot be patched offers the Windows "
                     + "version switch. The game is not launched automatically; start it from "
                     + "Steam when ready. Uninstall restores the files the fix replaced and "
                     + "removes its AppID 480 routing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
    }

    private var onlineStateColor: Color {
        switch model.onlineStateTone {
        case .ok: .green
        case .warn: .orange
        case .bad: .red
        case .neutral: .secondary
        }
    }

    private var onlineMessageColor: Color {
        switch model.onlineTone {
        case .ok: .green
        case .warn: .orange
        case .bad: .red
        case .neutral: .secondary
        }
    }

    // MARK: MacGameFix

    @ViewBuilder
    private var macGameFixCard: some View {
        if let row = gameFix.rows[appID], row.fix != nil || row.recomp != nil {
            GlassCard(cornerRadius: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Label("MacGameFix", systemImage: "wrench.and.screwdriver.fill")
                            .font(.headline)
                        Spacer(minLength: 8)
                        StoreMacGameFixControls(appID: appID)
                    }
                    if let fix = row.fix {
                        Text("\(fix.title): \(fix.symptom)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Status: \(fix.state)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let recomp = row.recomp {
                        Text("\(recomp.title): \(recomp.summary)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let version = recomp.version {
                            Text("Installer: \(version)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    if let message = row.message, !message.isEmpty {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
            }
        }
    }

    // MARK: LuaTools fixes

    private var luaFixesCard: some View {
        GlassCard(cornerRadius: 24) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label("LuaTools Fixes", systemImage: "bandage.fill")
                        .font(.headline)
                    if model.luaBusy {
                        ProgressView().controlSize(.small)
                    }
                    Spacer(minLength: 8)
                    if !model.luaFixes.isEmpty {
                        StorePill(text: "\(model.luaFixes.count) available",
                                  symbol: "wrench.adjustable")
                    }
                }

                if !model.luaState.isEmpty {
                    Text(model.luaState)
                        .font(.callout)
                        .foregroundStyle(luaStateColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !model.luaMessage.isEmpty {
                    Text(model.luaMessage)
                        .font(.caption)
                        .foregroundStyle(luaMessageColor)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !model.luaFixes.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(model.luaFixes.enumerated()), id: \.element.id) { index, fix in
                            luaFixRow(fix)
                            if index < model.luaFixes.count - 1 {
                                Divider().opacity(0.4)
                            }
                        }
                    }
                } else if !model.luaNativeMac && model.luaState.isEmpty {
                    Text("Loading LuaTools fixes…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Text("LuaTools fixes are Windows DLL patches. When Steam has a native macOS build, "
                     + "they are not offered because the Mac build launches instead. "
                     + "Installing one requires the game to be installed in Steam.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
    }

    private var luaStateColor: Color {
        switch model.luaStateTone {
        case .warn: .orange
        case .bad: .red
        case .ok: .green
        case .neutral: .secondary
        }
    }

    private var luaMessageColor: Color {
        switch model.luaMessageTone {
        case .ok: .green
        case .warn: .orange
        case .bad: .red
        case .neutral: .secondary
        }
    }

    private func luaFixRow(_ fix: StoreLuaFix) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(fix.title)
                        .font(.callout.weight(.semibold))
                    if fix.includesOnlineFix {
                        StorePill(text: "OnlineFix", symbol: "bolt.fill", tint: .orange)
                    }
                    if fix.applied {
                        StorePill(text: fix.drifted ? "Changed" : "Applied",
                                  symbol: fix.drifted ? "exclamationmark.triangle.fill" : "checkmark",
                                  tint: fix.drifted ? .orange : .green)
                    }
                }
                if !fix.description.isEmpty {
                    Text(fix.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if fix.hasManifest {
                    Button(model.luaManifestInstalled ? "Manifest installed" : "Install manifest") {
                        model.installLuaManifest(fix)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(model.luaManifestInstalled || model.luaBusy)
                }
                if fix.hasFix && (!fix.applied || fix.drifted) {
                    Button(fix.drifted ? "Reinstall fix" : "Install fix") {
                        model.installLuaFix(fix)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
                    .disabled(!model.luaGameInstalled || model.luaBusy)
                }
                if fix.applied {
                    Button("Uninstall", role: .destructive) {
                        model.uninstallLuaFix(fix)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(model.luaBusy)
                }
            }
            .fixedSize()
        }
        .padding(.vertical, 10)
    }
}

// MARK: - Image viewer

struct StoreViewerItem: Identifiable {
    let id = UUID()
    let urlString: String
    let title: String
    var appID: Int? = nil
}

struct StoreImageViewerSheet: View {
    let item: StoreViewerItem
    @Environment(\.dismiss) private var dismiss
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 12)
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)
            Divider()
            ZStack {
                Color.black
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(8)
                } else if failed {
                    VStack(spacing: 8) {
                        Image(systemName: "photo")
                            .font(.system(size: 34))
                            .foregroundStyle(.secondary)
                        Text("Couldn’t load this image.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 780, minHeight: 540)
        .task(id: item.urlString) {
            image = nil
            failed = false
            var data = await SteamStoreClient.shared.imageData(for: item.urlString)
            if data == nil, let appID = item.appID, appID > 0 {
                if let cached = await SteamStoreClient.shared.cachedHeaderURL(for: appID) {
                    if cached != item.urlString {
                        data = await SteamStoreClient.shared.imageData(for: cached)
                    }
                    if data == nil,
                       let refreshed = await SteamStoreClient.shared.refreshHeaderURL(for: appID) {
                        data = await SteamStoreClient.shared.imageData(for: refreshed)
                    }
                } else if let resolved = await SteamStoreClient.shared.resolvedHeaderURL(
                    for: appID, fallback: nil),
                    resolved != item.urlString {
                    data = await SteamStoreClient.shared.imageData(for: resolved)
                }
            }
            guard !Task.isCancelled else { return }
            if let data, let loaded = NSImage(data: data) {
                image = loaded
            } else {
                failed = true
            }
        }
    }
}

// MARK: - Flow layout

/// Wrapping row of pills / chips whose widths vary.
struct StoreFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews,
                      cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            maxX = max(maxX, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
                       cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                          proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
