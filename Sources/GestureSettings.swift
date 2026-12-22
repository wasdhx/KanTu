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
    let followSwitch = NSSwitch()
    private let followHint = NSTextField(labelWithString: "")
    private let panSwitch = NSSwitch()
    private let pageSwitch = NSSwitch()
    let nativeSwitch = NSSwitch()
    let gaps = NSSegmentedControl(labels: ["柔化背景", "等比铺满"], trackingMode: .selectOne, target: nil, action: nil)
    private let gapLabel = NSTextField(labelWithString: "照片未铺满时")
    private let nativeHint = NSTextField(labelWithString: "")
    private let panHint = NSTextField(labelWithString: "")
    private let pageHint = NSTextField(labelWithString: "")

    init(onChange: @escaping (GestureDirections) -> Void) {
        self.onChange = onChange
        let size = NSSize(width: 422, height: 421)
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.titled], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        guard let root = contentView else { return }
        let heading = NSTextField(labelWithString: "浏览设置")
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        let separator = NSBox()
        separator.boxType = .separator
        let done = NSButton(title: "完成", target: self, action: #selector(dismissSettings))
        done.keyEquivalent = "\r"
        let note = NSTextField(labelWithString: "自动保存，适用于所有看图窗口")
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        for view in [heading, separator, note, done] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            // AppKit sizes a sheet from its content constraints on presentation.
            root.widthAnchor.constraint(equalToConstant: size.width),
            root.heightAnchor.constraint(equalToConstant: size.height),
            heading.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            heading.topAnchor.constraint(equalTo: root.topAnchor, constant: 19),
            separator.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            separator.topAnchor.constraint(equalTo: root.topAnchor, constant: 159),
            separator.heightAnchor.constraint(equalToConstant: 1),
            done.trailingAnchor.constraint(equalTo: separator.trailingAnchor),
            done.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -17),
            done.widthAnchor.constraint(greaterThanOrEqualToConstant: 74),
            note.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            note.centerYAnchor.constraint(equalTo: done.centerYAnchor)
        ])

        func row(_ name: String, _ control: NSSwitch, _ hint: NSTextField, top: CGFloat) {
            let label = NSTextField(labelWithString: name)
            label.font = .systemFont(ofSize: 14, weight: .medium)
            hint.font = .systemFont(ofSize: 12)
            hint.textColor = .secondaryLabelColor
            control.setAccessibilityLabel(name)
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

        row("按原始尺寸查看", nativeSwitch, nativeHint, top: 57)
        gaps.target = self
        gaps.action = #selector(changed)
        gaps.setAccessibilityLabel("照片未铺满时")
        gaps.segmentStyle = .rounded
        gapLabel.font = .systemFont(ofSize: 13)
        for item in [gapLabel, gaps] as [NSView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(item)
        }
        NSLayoutConstraint.activate([
            gapLabel.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            gapLabel.centerYAnchor.constraint(equalTo: gaps.centerYAnchor),
            gaps.topAnchor.constraint(equalTo: root.topAnchor, constant: 111),
            gaps.trailingAnchor.constraint(equalTo: separator.trailingAnchor),
            gaps.widthAnchor.constraint(equalToConstant: 184)
        ])
        row("窗口跟随照片比例", followSwitch, followHint, top: 175)
        row("反转上下平移方向", panSwitch, panHint, top: 239)
        row("反转左右翻页方向", pageSwitch, pageHint, top: 303)
    }

    func sync(_ directions: GestureDirections) {
        followSwitch.state = directions.followPhoto ? .on : .off
        followHint.stringValue = directions.followPhoto ? "可自由拉伸，翻页时按新照片比例调整。" : "翻页时保持当前窗口大小。"
        gaps.selectedSegment = directions.fillGaps ? 1 : 0
        gaps.isEnabled = directions.openAtNativeSize
        gapLabel.textColor = directions.openAtNativeSize ? .labelColor : .secondaryLabelColor
        nativeSwitch.state = directions.openAtNativeSize ? .on : .off
        nativeHint.stringValue = directions.openAtNativeSize
            ? (directions.fillGaps ? "优先以 100% 显示，留白时放大至铺满窗口。" : "保持 100%，用照片的柔化背景填充留白。")
            : "打开和翻页时自动适应窗口，显示整张照片。"
        panSwitch.state = directions.reverseVerticalPan ? .on : .off
        pageSwitch.state = directions.reversePaging ? .on : .off
        panHint.stringValue = directions.reverseVerticalPan
            ? "放大后，图片上下移动的方向与系统滚动相反。"
            : "放大后，图片上下移动的方向跟随系统滚动。"
        pageHint.stringValue = directions.reversePaging
            ? "整图时，双指左滑看上一张，右滑看下一张。"
            : "整图时，双指左滑看下一张，右滑看上一张。"
    }

    @objc private func changed() {
        var directions = GestureDirections()
        directions.openAtNativeSize = nativeSwitch.state == .on
        directions.followPhoto = followSwitch.state == .on
        directions.fillGaps = gaps.selectedSegment == 1
        directions.reverseVerticalPan = panSwitch.state == .on
        directions.reversePaging = pageSwitch.state == .on
        sync(directions)
        onChange(directions)
    }

    @objc private func dismissSettings() { sheetParent?.endSheet(self) }

    override func cancelOperation(_ sender: Any?) { dismissSettings() }
}
