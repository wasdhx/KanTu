import AppKit

private final class InspectorDocument: NSView {
    override var isFlipped: Bool { true }
}

// Reads are on demand. Both URL and task identity are checked before
// publishing, so fast navigation cannot show another photo's EXIF.
final class PhotoInspector: NSView {
    private let scroll = NSScrollView()
    private let body = InspectorDocument()
    private let close = NSButton()
    let gestureHelp = NSImageView()
    private var request: Task<Void, Never>?
    private(set) var url: URL?
    private(set) var metadata: PhotoMetadata?
    private var edit: PhotoEdit?
    private var y: CGFloat = 0
    private var width: CGFloat { bounds.width - 36 }
    var desiredHeight: CGFloat { max(155, y + 98) }
    var onChange: (() -> Void)?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 306, height: 300))
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.documentView = body
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(viewer: ViewerController, newButton: NSButton) {
        let title = NSTextField(labelWithString: "照片信息")
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        title.textColor = .white
        title.frame = NSRect(x: 18, y: bounds.height - 37, width: 180, height: 22)
        title.autoresizingMask = [.minYMargin]
        close.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭照片信息")
        close.isBordered = false
        close.contentTintColor = .white.withAlphaComponent(0.68)
        close.target = viewer
        close.action = #selector(ViewerController.toggleInfo)
        close.toolTip = "关闭照片信息  I"
        close.frame = NSRect(x: 266, y: bounds.height - 39, width: 28, height: 28)
        close.autoresizingMask = [.minYMargin, .minXMargin]
        viewer.rangePicker.frame.origin = CGPoint(x: 12, y: 10)
        newButton.frame.origin = CGPoint(x: 255, y: 4)
        for item in [title,close,viewer.rangePicker,newButton] { addSubview(item) }
        newButton.autoresizingMask = [.minXMargin]
        let help = gestureHelp
        help.autoresizingMask = [.minXMargin]
        help.frame = NSRect(x: 226, y: 15, width: 16, height: 16)
        help.image = NSImage(systemSymbolName:"hand.draw", accessibilityDescription:"手势提示")
        help.contentTintColor = .white.withAlphaComponent(0.7)
        addSubview(help)
        onChange = { [weak viewer] in viewer?.window.contentView?.needsLayout = true }
    }

    override func layout() {
        super.layout()
        if body.frame.width != bounds.width && url != nil { rebuild() }
        scroll.frame = NSRect(x: 0, y: 47, width: bounds.width, height: max(0, bounds.height - 95))
    }

    func clear() {
        request?.cancel()
        request = nil
        url = nil
        edit = nil
        metadata = nil
        body.subviews.forEach { $0.removeFromSuperview() }
    }

    func show(_ file: URL?, edit state: PhotoEdit?) {
        let changed = file != url
        if changed { clear() }
        guard changed || state != edit || body.subviews.isEmpty else { return }
        edit = state
        url = file
        rebuild()
        guard changed, let file else { return }
        request = Task { [weak self] in
            let data = await Self.read(file)
            guard !Task.isCancelled, let self, self.url == file else { return }
            self.metadata = data
            self.rebuild()
        }
    }

    nonisolated private static func read(_ file: URL) async -> PhotoMetadata {
        PhotoMetadata.read(from: file)
    }

    private func label(_ text: String, _ x: CGFloat, _ top: CGFloat, _ width: CGFloat,
                       font: NSFont = .systemFont(ofSize: 13), alpha: CGFloat = 1,
                       align: NSTextAlignment = .left, height: CGFloat = 20, toolTip: String? = nil) {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = .white.withAlphaComponent(alpha)
        field.alignment = align
        field.lineBreakMode = .byTruncatingMiddle
        field.maximumNumberOfLines = 1
        field.frame = NSRect(x: x, y: top, width: width, height: height)
        field.toolTip = toolTip ?? text
        body.addSubview(field)
    }

    private func separator() {
        let line = NSView(frame: NSRect(x: 18, y: y, width: width, height: 1))
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
        body.addSubview(line)
        y += 9
    }

    private func row(_ name: String, _ value: String?, toolTip: String? = nil) {
        guard let value else { return }
        let font = NSFont.systemFont(ofSize: 13)
        let labelWidth = CGFloat(name.count * 13 + 10)
        let valueWidth = (value as NSString).size(withAttributes: [.font: font]).width + 5
        label(name, 18, y, labelWidth, alpha: 0.68)
        if valueWidth > width - labelWidth {
            y += 19
            label(value, 18, y, width, align: .right, toolTip: toolTip)
        } else {
            label(value, 18 + labelWidth, y, width - labelWidth, align: .right, toolTip: toolTip)
        }
        y += 21
    }

    private func rebuild() {
        body.subviews.forEach { $0.removeFromSuperview() }
        y = 1
        label(url?.lastPathComponent ?? "请打开一张照片", 18, y, width, font: .systemFont(ofSize: 13,weight:.medium))
        y += 21
        if let url {
            let folder = url.deletingLastPathComponent()
            label(folder.lastPathComponent,18,y,width,font:.systemFont(ofSize:11),alpha:0.72,toolTip:folder.path)
            y += 21
            let exact = metadata?.fileBytes.map {
                NumberFormatter.localizedString(from: NSNumber(value: $0), number: .decimal) + " 字节"
            }
            row("文件大小", metadata?.fileSizeText ?? (metadata == nil ? "读取中…" : "无法读取"), toolTip: exact)
            if let edit {
                row("原始尺寸","\(Int(edit.source.width)) × \(Int(edit.source.height)) px")
                if edit.changed { row("当前尺寸","\(Int(edit.size.width)) × \(Int(edit.size.height)) px   \(edit.turn * 90)°") }
            }
            separator()
            if let data = metadata, !data.rows.isEmpty {
                if let camera = data.camera {
                    let icon = NSImageView(frame: NSRect(x: 18,y:y+1,width:19,height:18))
                    icon.image = NSImage(systemSymbolName: "camera", accessibilityDescription:"相机")
                    icon.contentTintColor = .white
                    body.addSubview(icon)
                    label(camera,44,y,width - 26,font:.systemFont(ofSize:14,weight:.semibold))
                    y += 26
                }
                row("镜头", data.lens)
                row("焦距", data.focalLength)
                let readings = [("光圈",data.aperture),("快门",data.shutter),("ISO",data.iso)].compactMap { key,value in value.map { (key,$0) } }
                let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
                let required = readings.map { max(36, ($0.1 as NSString).size(withAttributes: [.font: valueFont]).width.rounded(.up) + 8) }
                let remaining = width - required.reduce(0, +)
                if remaining < 0 {
                    for reading in readings { row(reading.0, reading.1) }
                } else if !readings.isEmpty {
                    let equalWidth = width / CGFloat(readings.count)
                    let strip = NSView(frame: NSRect(x:18,y:y+1,width:width,height:57))
                    strip.wantsLayer = true
                    strip.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
                    strip.layer?.cornerRadius = 12
                    body.addSubview(strip)
                    var x: CGFloat = 18
                    for (index,reading) in readings.enumerated() {
                        let cellWidth = (required.max() ?? 0) <= equalWidth ? equalWidth : required[index] + remaining / CGFloat(readings.count)
                        label(reading.0,x,y+8,cellWidth,font:.systemFont(ofSize:11),alpha:0.7,align:.center)
                        label(reading.1,x,y+26,cellWidth,font:valueFont,align:.center)
                        x += cellWidth
                    }
                    y += 65
                }
                row("曝光补偿", data.exposureBias)
                row("拍摄时间", data.captureDate)
            } else {
                label(metadata == nil ? "正在读取拍摄参数…" : "照片未包含拍摄参数",18,y,width,alpha:0.72)
                y += 25
            }
        }
        body.frame = NSRect(x:0,y:0,width:bounds.width,height:y)
        scroll.contentView.scroll(to: .zero)
        onChange?()
    }
}
