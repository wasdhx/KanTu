import AppKit

// The glass parent provides the material. Draw only the selected capsule
// here so a second, opaque segmented-control bezel never covers the glass.
final class CropRatioPicker: NSControl {
    private let labels = ["自由", "原始", "1:1", "4:3", "16:9"]
    private var buttons: [NSButton] = []
    var selectedSegment = 0 {
        didSet {
            for button in buttons {
                let selected = button.tag == selectedSegment
                button.setAccessibilityValue(selected ? 1 : 0)
                button.font = .systemFont(ofSize: 13, weight: selected ? .semibold : .medium)
                button.contentTintColor = .white.withAlphaComponent(selected ? 1 : 0.88)
            }
            needsDisplay = true
        }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 38))
        setAccessibilityLabel("裁切比例")
        for (index, label) in labels.enumerated() {
            let button = NSButton(title: label, target: self, action: #selector(choose(_:)))
            button.frame = NSRect(x: index * 56, y: 3, width: 56, height: 32)
            button.isBordered = false
            button.tag = index
            button.setAccessibilityLabel("裁切比例 " + label)
            addSubview(button)
            buttons.append(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func choose(_ button: NSButton) {
        selectedSegment = button.tag
        if let action { sendAction(action, to: target) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard buttons.indices.contains(selectedSegment) else { return }
        let rect = buttons[selectedSegment].frame.insetBy(dx: 0.5, dy: 0.5)
        let pill = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        NSGradient(starting: .white.withAlphaComponent(0.22),
                   ending: .white.withAlphaComponent(0.10))?.draw(in: pill, angle: -90)
        NSColor.white.withAlphaComponent(0.26).setStroke()
        pill.lineWidth = 0.5
        pill.stroke()
    }
}
