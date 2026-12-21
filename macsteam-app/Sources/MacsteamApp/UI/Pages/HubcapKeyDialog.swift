// Hubcap "Settings" dialog used by first-run sign-in and Settings.
import AppKit

// MARK: - Settings dialog

/// The Hubcap "Settings" dialog: an NSAlert with the API key field, a link to get a key,
/// and Connect / Disconnect / Cancel. Ported unchanged from the old view controller.
@MainActor
final class HubcapKeyDialog: NSObject {
    enum Result {
        case connect(String)
        case disconnect
        case cancel
    }

    private let openAPIKeys: () -> Void
    private let keyField = NSSecureTextField()
    private let alert = NSAlert()
    private var connectButton: NSButton!
    private var disconnectButton: NSButton!
    private var cancelButton: NSButton!
    private var accessoryView: NSView!

    init(apiKey: String?, openAPIKeys: @escaping () -> Void) {
        self.openAPIKeys = openAPIKeys
        super.init()

        alert.alertStyle = .informational
        alert.messageText = "Connect to Hubcap"
        alert.informativeText = "Enter your Hubcap API key to browse and install manifests."

        keyField.stringValue = apiKey ?? ""
        keyField.placeholderString = "Hubcap API key"
        keyField.font = .systemFont(ofSize: 13)
        keyField.controlSize = .large
        keyField.usesSingleLineMode = false
        keyField.maximumNumberOfLines = 0
        keyField.lineBreakMode = .byWordWrapping
        keyField.translatesAutoresizingMaskIntoConstraints = false
        keyField.setAccessibilityLabel("Hubcap API key")

        let getKeyButton = NSButton(title: "Get API key", target: self,
                                    action: #selector(openAPIKeysPressed))
        getKeyButton.translatesAutoresizingMaskIntoConstraints = false

        let helper = NSTextField(labelWithString: "Stored locally by macSteam.")
        helper.font = .systemFont(ofSize: 11)
        helper.textColor = .secondaryLabelColor
        helper.translatesAutoresizingMaskIntoConstraints = false

        accessoryView = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 128))
        accessoryView.addSubview(keyField)
        accessoryView.addSubview(helper)
        accessoryView.addSubview(getKeyButton)

        NSLayoutConstraint.activate([
            keyField.topAnchor.constraint(equalTo: accessoryView.topAnchor),
            keyField.leadingAnchor.constraint(equalTo: accessoryView.leadingAnchor),
            keyField.trailingAnchor.constraint(equalTo: accessoryView.trailingAnchor),
            keyField.heightAnchor.constraint(equalToConstant: 72),

            helper.topAnchor.constraint(equalTo: keyField.bottomAnchor, constant: 8),
            helper.leadingAnchor.constraint(equalTo: accessoryView.leadingAnchor),
            helper.trailingAnchor.constraint(equalTo: accessoryView.trailingAnchor),

            getKeyButton.topAnchor.constraint(equalTo: helper.bottomAnchor, constant: 8),
            getKeyButton.leadingAnchor.constraint(equalTo: accessoryView.leadingAnchor),
            getKeyButton.bottomAnchor.constraint(equalTo: accessoryView.bottomAnchor),
        ])

        alert.accessoryView = accessoryView

        // NSAlert places the first-added native button on the trailing edge.
        // Add in reverse visual order to get: Connect | Disconnect | Cancel.
        cancelButton = alert.addButton(withTitle: "Cancel")
        disconnectButton = alert.addButton(withTitle: "Disconnect")
        connectButton = alert.addButton(withTitle: "Connect")

        disconnectButton.isEnabled = apiKey != nil && !(apiKey?.isEmpty ?? true)
        connectButton.keyEquivalent = "\r"
    }

    func run() -> Result {
        alert.window.initialFirstResponder = keyField
        alert.layout()

        // Keep the native NSAlert response buttons exactly as AppKit creates them.
        // Match the multiline API input to the width of their response container.
        var responseContainer: NSView? = connectButton
        while let parent = responseContainer?.superview {
            if parent is NSStackView {
                responseContainer = parent
                break
            }
            responseContainer = parent
        }

        let responseWidth = responseContainer?.bounds.width
            ?? max(connectButton.frame.width,
                   max(disconnectButton.frame.width, cancelButton.frame.width))

        if responseWidth > 0 {
            var frame = accessoryView.frame
            frame.size.width = responseWidth
            accessoryView.frame = frame
            alert.layout()
        }

        switch alert.runModal() {
        case .alertFirstButtonReturn: return .cancel
        case .alertSecondButtonReturn: return .disconnect
        case .alertThirdButtonReturn: return .connect(keyField.stringValue)
        default: return .cancel
        }
    }

    @objc private func openAPIKeysPressed() {
        openAPIKeys()
    }
}
