import AppKit

// A normal window keeps the launch event loop free for additional Finder
// open requests. Nothing is saved if the user closes it without choosing.
final class LanguagePicker: NSWindow {
    private let onChoose: (AppLanguage) -> Void

    init(onChoose: @escaping (AppLanguage) -> Void) {
        self.onChoose = onChoose
        super.init(contentRect: NSRect(x: 0, y: 0, width: 432, height: 296),
                   styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        title = "看图 · KanTu"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        isRestorable = false
        tabbingMode = .disallowed
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        guard let root = contentView else { return }

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        let heading = NSTextField(labelWithString: "选择语言  ·  Choose a Language")
        heading.font = .systemFont(ofSize: 20, weight: .semibold)
        let choices = NSStackView()
        choices.orientation = .horizontal
        choices.distribution = .fillEqually
        choices.spacing = 14
        for (index, language) in AppLanguage.allCases.enumerated() {
            let button = NSButton(title: language.name, target: self, action: #selector(choose(_:)))
            button.controlSize = .large
            button.bezelStyle = .rounded
            button.font = .systemFont(ofSize: 16, weight: .medium)
            button.tag = index
            choices.addArrangedSubview(button)
        }

        let chinese = NSTextField(labelWithString: "稍后可在设置中更改语言")
        let english = NSTextField(labelWithString: "You can change the language later in Settings.")
        for label in [chinese, english] {
            label.font = .systemFont(ofSize: 12)
            label.textColor = .secondaryLabelColor
        }
        for view in [icon, heading, choices, chinese, english] as [NSView] {
            root.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.centerXAnchor.constraint(equalTo: root.centerXAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            icon.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            icon.heightAnchor.constraint(equalToConstant: 92),
            icon.widthAnchor.constraint(equalTo: icon.heightAnchor),
            heading.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 8),
            choices.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 24),
            choices.widthAnchor.constraint(equalToConstant: 344),
            chinese.topAnchor.constraint(equalTo: choices.bottomAnchor, constant: 24),
            english.topAnchor.constraint(equalTo: chinese.bottomAnchor, constant: 3)
        ])
        center()
    }

    @objc private func choose(_ button: NSButton) {
        onChoose(AppLanguage.allCases[button.tag])
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}
