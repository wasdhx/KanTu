import AppKit
import Vision
import VisionKit

// The older Vision API is synchronous. Keep its work off the UI thread.
private func recognizeLines(_ pixels: CGImage) async throws -> String {
    try Task.checkCancellation()
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US", "zh-Hant"]
    if #available(macOS 13, *) {
        request.automaticallyDetectsLanguage = true
        request.recognitionLanguages.append("ja-JP")
    }
    try VNImageRequestHandler(cgImage: pixels, options: [:]).perform([request])
    return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
}

final class TextRecognitionPanel: NSView {
    private let heading = NSTextField(labelWithString: "识别文字")
    private let closeButton = NSButton()
    private let scroll = NSTextView.scrollableTextView()
    private let message = NSTextField(labelWithString: "正在识别…")
    private let hint = NSTextField(labelWithString: "")
    private let copyButton = NSButton()
    private var feedbackTask: Task<Void, Never>?
    private var selectionHint = ""
    var textView: NSTextView { scroll.documentView as! NSTextView }
    var onClose: (() -> Void)?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 310, height: 400))
        heading.font = .systemFont(ofSize: 16, weight: .semibold)
        heading.textColor = .white
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭文字识别")
        closeButton.isBordered = false
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.symbolConfiguration = .init(pointSize: 17, weight: .regular)
        closeButton.target = self
        closeButton.action = #selector(closePanel)
        closeButton.toolTip = "关闭文字识别  Esc"
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.isHidden = true
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 0, height: 5)
        textView.setAccessibilityLabel("识别结果")
        message.alignment = .center
        message.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .white.withAlphaComponent(0.74)
        copyButton.title = "复制全文"
        copyButton.bezelStyle = .rounded
        copyButton.isEnabled = false
        copyButton.target = self
        copyButton.action = #selector(copyAll)
        for view in [heading, closeButton, scroll, message, hint, copyButton] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        heading.frame = NSRect(x: 16, y: h - 40, width: w - 65, height: 24)
        closeButton.frame = NSRect(x: w - 42, y: h - 41, width: 28, height: 28)
        scroll.frame = NSRect(x: 11, y: 54, width: w - 22, height: max(0, h - 105))
        message.frame = NSRect(x: 10, y: h / 2 - 11, width: w - 20, height: 22)
        hint.frame = NSRect(x: 16, y: 18, width: w - 130, height: 20)
        copyButton.frame = NSRect(x: w - 109, y: 10, width: 100, height: 36)
    }

    func finish(_ text: String?, live: Bool = false) {
        let value = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        textView.textStorage?.setAttributedString(NSAttributedString(string: value, attributes: [
            .font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.white, .paragraphStyle: paragraph,
        ]))
        message.stringValue = text == nil ? "识别失败，请重试" : "未识别到文字"
        message.isHidden = !value.isEmpty
        scroll.isHidden = value.isEmpty
        copyButton.isEnabled = !value.isEmpty
        selectionHint = live ? "可直接在图上选字" : "可选中文字复制"
        if !value.isEmpty { hint.stringValue = selectionHint }
    }

    func selectAllText() {
        guard !scroll.isHidden else { return }
        window?.makeFirstResponder(textView)
        textView.selectAll(nil)
    }

    @objc private func closePanel() { onClose?() }
    @objc private func copyAll() { _ = copyText(textView.string, to: .general) }

    func copyText(_ text: String, to pasteboard: NSPasteboard) -> Bool {
        guard !text.isEmpty else { return false }
        pasteboard.clearContents()
        let success = pasteboard.setString(text, forType: .string)
        hint.stringValue = success ? "已复制 ✓" : "复制失败"
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled, let self else { return }
            self.hint.stringValue = self.selectionHint
        }
        return success
    }
}

extension ViewerController {
    @objc func toggleTextRecognition() {
        if recognition != nil {
            dismissRecognition()
            return
        }
        guard !isLoading, cropView == nil, let root = window.contentView, !deferUntilOriginal(.text),
              let pixels = imageView.image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        clearConfirmation()
        infoPanel.isHidden = true
        let panel = TextRecognitionPanel()
        panel.onClose = { [weak self] in self?.dismissRecognition() }
        let surface = recognitionSurface(panel)
        recognition = (panel, surface)
        updateGIFPlayback()
        updateSidebarButtons()
        root.addSubview(surface)
        wakeControls()
        root.layoutSubtreeIfNeeded()

        recognitionTask = Task { @MainActor [weak self, weak panel] in
            guard !Task.isCancelled else { return }
            if #available(macOS 13, *), ImageAnalyzer.isSupported,
               let analysis = try? await ImageAnalyzer().analyze(
                    pixels, orientation: .up, configuration: ImageAnalyzer.Configuration(.text)) {
                guard !Task.isCancelled, let self, let panel, self.recognition?.panel === panel else { return }
                if !analysis.transcript.isEmpty { self.imageView.installTextOverlay(analysis) }
                panel.finish(analysis.transcript, live: true)
                self.recognitionTask = nil
                return
            }
            let lines = try? await recognizeLines(pixels)
            guard !Task.isCancelled, let self, let panel, self.recognition?.panel === panel else { return }
            panel.finish(lines)
            self.recognitionTask = nil
        }
    }

    func dismissRecognition(recheckResolution: Bool = true) {
        guard let recognition else { return }
        recognitionTask?.cancel()
        recognitionTask = nil
        window.makeFirstResponder(nil)
        imageView.removeTextOverlay()
        recognition.surface.removeFromSuperview()
        self.recognition = nil
        if recheckResolution { checkDisplayResolution() }
        updateGIFPlayback()
        updateSidebarButtons()
        refreshControls()
        scheduleHide()
    }

    func copyRecognizedText(to pasteboard: NSPasteboard) -> Bool {
        guard let panel = recognition?.panel else { return false }
        let view = panel.textView
        if window.firstResponder !== view, #available(macOS 13, *),
           let overlay = imageView.textOverlay as? ImageAnalysisOverlayView, overlay.hasActiveTextSelection {
            // On macOS 13 let the system handle Copy for a Live Text selection.
            guard #available(macOS 14, *) else { return false }
            return panel.copyText(overlay.selectedText, to: pasteboard)
        }
        let range = view.selectedRange()
        let text = range.length > 0 ? (view.string as NSString).substring(with: range) : view.string
        return panel.copyText(text, to: pasteboard)
    }
}
