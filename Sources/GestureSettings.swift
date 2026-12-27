import AppKit

struct GestureDirections: Equatable {
    var reverseVerticalPan = false
    var reversePaging = false
    var openAtNativeSize = false
    var followPhoto = true
    var fillGaps = false

    private static let verticalKey = "viewerReverseVerticalPan"
    private static let pagingKey = "viewerReversePaging"

    init() {}

    init(defaults: UserDefaults) {
        reverseVerticalPan = defaults.bool(forKey: Self.verticalKey)
        followPhoto = !defaults.bool(forKey: "viewerFixedWindow")
        fillGaps = defaults.bool(forKey: "viewerFillGaps")
        openAtNativeSize = defaults.bool(forKey: "viewerNativeSize")
        reversePaging = defaults.bool(forKey: Self.pagingKey)
    }

    func save(to defaults: UserDefaults) {
        defaults.set(reverseVerticalPan, forKey: Self.verticalKey)
        defaults.set(!followPhoto, forKey: "viewerFixedWindow")
        defaults.set(fillGaps, forKey: "viewerFillGaps")
        defaults.set(openAtNativeSize, forKey: "viewerNativeSize")
        defaults.set(reversePaging, forKey: Self.pagingKey)
    }
}

final class GestureSettingsPanel: NSPanel {
    private let onChange: (GestureDirections) -> Void
    private let onLanguageChange: (AppLanguage) -> Void
    private var language = AppLanguage.simplifiedChinese
    private let heading = NSTextField(labelWithString: "")
    private let note = NSTextField(labelWithString: "")
    private let done = NSButton()
    private let languageLabel = NSTextField(labelWithString: "")
    let languagePicker = NSSegmentedControl(labels: AppLanguage.allCases.map(\.name),
                                            trackingMode: .selectOne, target: nil, action: nil)
    private var rows: [(NSTextField, NSSwitch, KeyPath<AppLanguage, String>)] = []
    let followSwitch = NSSwitch()
    private let followHint = NSTextField(labelWithString: "")
    private let panSwitch = NSSwitch()
    private let pageSwitch = NSSwitch()
    let nativeSwitch = NSSwitch()
    let gaps = NSSegmentedControl(labels: ["", ""], trackingMode: .selectOne, target: nil, action: nil)
    private let gapLabel = NSTextField(labelWithString: "")
    private let nativeHint = NSTextField(labelWithString: "")
    private let panHint = NSTextField(labelWithString: "")
    private let pageHint = NSTextField(labelWithString: "")

    init(onChange: @escaping (GestureDirections) -> Void, onLanguageChange: @escaping (AppLanguage) -> Void) {
        self.onLanguageChange = onLanguageChange
        self.onChange = onChange
        let size = NSSize(width: 464, height: 470)
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.titled], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        guard let root = contentView else { return }
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        let separator = NSBox()
        separator.boxType = .separator
        languagePicker.target = self
        languagePicker.action = #selector(languageChanged)
        languagePicker.segmentStyle = .rounded
        languageLabel.font = .systemFont(ofSize: 14, weight: .medium)
        done.bezelStyle = .rounded
        done.target = self
        done.action = #selector(dismissSettings)
        done.keyEquivalent = "\r"
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        for view in [heading, languageLabel, languagePicker, separator, note, done] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            // AppKit sizes a sheet from its content constraints on presentation.
            root.widthAnchor.constraint(equalToConstant: size.width),
            root.heightAnchor.constraint(equalToConstant: size.height),
            heading.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            heading.topAnchor.constraint(equalTo: root.topAnchor, constant: 19),
            languageLabel.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            languageLabel.centerYAnchor.constraint(equalTo: languagePicker.centerYAnchor),
            languagePicker.topAnchor.constraint(equalTo: root.topAnchor, constant: 55),
            languagePicker.trailingAnchor.constraint(equalTo: separator.trailingAnchor),
            languagePicker.widthAnchor.constraint(equalToConstant: 216),
            separator.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            separator.topAnchor.constraint(equalTo: root.topAnchor, constant: 208),
            separator.heightAnchor.constraint(equalToConstant: 1),
            done.trailingAnchor.constraint(equalTo: separator.trailingAnchor),
            done.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -17),
            done.widthAnchor.constraint(greaterThanOrEqualToConstant: 74),
            note.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            note.centerYAnchor.constraint(equalTo: done.centerYAnchor)
        ])

        func row(_ name: KeyPath<AppLanguage, String>, _ control: NSSwitch, _ hint: NSTextField, top: CGFloat) {
            let label = NSTextField(labelWithString: "")
            label.font = .systemFont(ofSize: 14, weight: .medium)
            hint.font = .systemFont(ofSize: 12)
            hint.textColor = .secondaryLabelColor
            rows.append((label, control, name))
            control.target = self
            control.action = #selector(changed)
            for view in [label, hint, control] {
                view.translatesAutoresizingMaskIntoConstraints = false
                root.addSubview(view)
            }
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
                label.topAnchor.constraint(equalTo: root.topAnchor, constant: top),
                hint.leadingAnchor.constraint(equalTo: label.leadingAnchor),
                hint.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 4),
                control.trailingAnchor.constraint(equalTo: separator.trailingAnchor),
                control.centerYAnchor.constraint(equalTo: label.centerYAnchor, constant: 10)
            ])
        }

        row(\.native, nativeSwitch, nativeHint, top: 106)
        gaps.target = self
        gaps.action = #selector(changed)
        gaps.segmentStyle = .rounded
        gapLabel.font = .systemFont(ofSize: 13)
        for item in [gapLabel, gaps] as [NSView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(item)
        }
        NSLayoutConstraint.activate([
            gapLabel.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            gapLabel.centerYAnchor.constraint(equalTo: gaps.centerYAnchor),
            gaps.topAnchor.constraint(equalTo: root.topAnchor, constant: 160),
            gaps.trailingAnchor.constraint(equalTo: separator.trailingAnchor),
            gaps.widthAnchor.constraint(equalTo: languagePicker.widthAnchor)
        ])
        row(\.followPhoto, followSwitch, followHint, top: 224)
        row(\.reversePan, panSwitch, panHint, top: 288)
        row(\.reversePaging, pageSwitch, pageHint, top: 352)
    }

    func sync(_ directions: GestureDirections, language: AppLanguage) {
        self.language = language
        heading.stringValue = language.settings
        done.title = language.done
        note.stringValue = language.settingsNote
        languageLabel.stringValue = language.languageLabel
        languagePicker.setAccessibilityLabel(language.languageLabel)
        languagePicker.selectedSegment = AppLanguage.allCases.firstIndex(of: language)!
        gapLabel.stringValue = language.gaps
        gaps.setAccessibilityLabel(language.gaps)
        gaps.setLabel(language.blur, forSegment: 0)
        gaps.setLabel(language.fill, forSegment: 1)
        for (label, control, key) in rows {
            label.stringValue = language[keyPath: key]
            control.setAccessibilityLabel(label.stringValue)
        }
        followSwitch.state = directions.followPhoto ? .on : .off
        followHint.stringValue = directions.followPhoto ? language.followOn : language.followOff
        gaps.selectedSegment = directions.fillGaps ? 1 : 0
        gaps.isEnabled = directions.openAtNativeSize
        gapLabel.textColor = directions.openAtNativeSize ? .labelColor : .secondaryLabelColor
        nativeSwitch.state = directions.openAtNativeSize ? .on : .off
        nativeHint.stringValue = directions.openAtNativeSize
            ? (directions.fillGaps ? language.nativeFill : language.nativeBlur) : language.nativeFit
        panSwitch.state = directions.reverseVerticalPan ? .on : .off
        pageSwitch.state = directions.reversePaging ? .on : .off
        panHint.stringValue = directions.reverseVerticalPan ? language.panOn : language.panOff
        pageHint.stringValue = directions.reversePaging ? language.pagingOn : language.pagingOff
    }

    @objc private func languageChanged() {
        let index = languagePicker.selectedSegment
        guard AppLanguage.allCases.indices.contains(index) else { return }
        onLanguageChange(AppLanguage.allCases[index])
    }

    @objc private func changed() {
        var directions = GestureDirections()
        directions.openAtNativeSize = nativeSwitch.state == .on
        directions.followPhoto = followSwitch.state == .on
        directions.fillGaps = gaps.selectedSegment == 1
        directions.reverseVerticalPan = panSwitch.state == .on
        directions.reversePaging = pageSwitch.state == .on
        sync(directions, language: language)
        onChange(directions)
    }

    @objc private func dismissSettings() { sheetParent?.endSheet(self) }

    override func cancelOperation(_ sender: Any?) { dismissSettings() }
}
