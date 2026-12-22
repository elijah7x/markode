import AppKit
import SwiftUI

struct OverlayNoteTextView: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let isDisabled: Bool
    let focusRequestToken: Int
    let blurRequestToken: Int
    let minHeight: CGFloat
    let maxHeight: CGFloat
    let onFocusChange: (Bool) -> Void
    let onHeightChange: (CGFloat) -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        scrollView.appearance = NSAppearance(named: .darkAqua)

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(
            containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false
        layoutManager.addTextContainer(textContainer)

        let textView = NoteTextView(
            frame: NSRect(x: 0, y: 0, width: 0, height: minHeight),
            textContainer: textContainer
        )
        textView.delegate = context.coordinator
        textView.isEditable = !isDisabled
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isFieldEditor = false
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.font = .systemFont(ofSize: 13.5)
        textView.textColor = NSColor(white: 0.96, alpha: 1.0)
        textView.insertionPointColor = NSColor(
            srgbRed: 0x58 / 255.0,
            green: 0x9F / 255.0,
            blue: 0xF0 / 255.0,
            alpha: 1.0
        )
        textView.appearance = NSAppearance(named: .darkAqua)
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.minSize = NSSize(width: 0, height: minHeight)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.placeholder = placeholder
        textView.string = text

        let coordinator = context.coordinator
        coordinator.textView = textView
        textView.onFocusChange = { [weak coordinator] isFocused in
            coordinator?.handleFocusChange(isFocused)
        }
        textView.onSubmit = { [weak coordinator] in
            coordinator?.handleSubmit()
        }
        textView.onCancel = { [weak coordinator] in
            coordinator?.handleCancel()
        }
        textView.onMoveToWindow = { [weak coordinator] in
            coordinator?.handleDidMoveToWindow()
        }
        textView.onWidthChange = { [weak coordinator] in
            coordinator?.handleWidthChange()
        }

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let textView = coordinator.textView else { return }

        coordinator.isUpdatingView = true
        defer { coordinator.isUpdatingView = false }

        textView.isEditable = !isDisabled
        textView.placeholder = placeholder
        if abs(textView.minSize.height - minHeight) > 0.5 {
            textView.minSize = NSSize(width: 0, height: minHeight)
        }

        var textChanged = false
        if !textView.hasMarkedText(), textView.string != text {
            textView.string = text
            textView.needsDisplay = true
            textChanged = true
        }

        coordinator.applyFocusTransitionsIfNeeded(on: textView)

        if textChanged || coordinator.lastReportedHeight == nil {
            coordinator.recomputeHeightIfNeeded(for: textView, deferCallback: true)
        } else if let lastHeight = coordinator.lastReportedHeight,
                  lastHeight < minHeight || lastHeight > maxHeight {
            coordinator.recomputeHeightIfNeeded(for: textView, deferCallback: true)
        }
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.isDismantled = true
        if let textView = coordinator.textView {
            textView.delegate = nil
            textView.onFocusChange = nil
            textView.onSubmit = nil
            textView.onCancel = nil
            textView.onMoveToWindow = nil
            textView.onWidthChange = nil
        }
        coordinator.textView = nil
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: OverlayNoteTextView
        fileprivate weak var textView: NoteTextView?
        var lastHandledFocusToken: Int = 0
        var lastHandledBlurToken: Int
        var lastReportedHeight: CGFloat?
        var lastReportedFocus: Bool?
        var isUpdatingView: Bool = false
        var isDismantled: Bool = false
        private var isMeasuringHeight: Bool = false

        init(parent: OverlayNoteTextView) {
            self.parent = parent
            self.lastHandledBlurToken = parent.blurRequestToken
        }

        func textDidChange(_ notification: Notification) {
            guard !isDismantled, let textView else { return }

            // Never overwrite textView.string while IME or dictation has active marked text.
            let currentText = textView.string
            if parent.text != currentText {
                parent.text = currentText
            }
            textView.needsDisplay = true
            recomputeHeightIfNeeded(for: textView, deferCallback: false)
        }

        fileprivate func applyFocusTransitionsIfNeeded(on textView: NoteTextView) {
            guard !isDismantled else { return }

            if parent.blurRequestToken != lastHandledBlurToken {
                lastHandledBlurToken = parent.blurRequestToken
                if let window = textView.window, window.firstResponder === textView {
                    window.makeFirstResponder(nil)
                }
            }

            if parent.focusRequestToken != lastHandledFocusToken,
               !parent.isDisabled,
               let window = textView.window {
                lastHandledFocusToken = parent.focusRequestToken
                if window.firstResponder !== textView {
                    window.makeFirstResponder(textView)
                }
            }
        }

        fileprivate func recomputeHeightIfNeeded(for textView: NoteTextView, deferCallback: Bool) {
            guard !isDismantled,
                  !isMeasuringHeight,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                return
            }

            isMeasuringHeight = true
            defer { isMeasuringHeight = false }

            if let scrollView = textView.enclosingScrollView {
                let contentWidth = scrollView.contentSize.width
                if contentWidth > 0, abs(textView.frame.width - contentWidth) > 0.5 {
                    textView.setFrameSize(
                        NSSize(
                            width: contentWidth,
                            height: max(textView.frame.height, parent.minHeight)
                        )
                    )
                }
            }

            guard textContainer.containerSize.width > 0 else { return }

            layoutManager.ensureLayout(for: textContainer)
            let usedRect = layoutManager.usedRect(for: textContainer)
            let verticalInsets = textView.textContainerInset.height * 2
            let contentHeight = ceil(usedRect.height + verticalInsets)
            let clampedHeight = min(max(contentHeight, parent.minHeight), parent.maxHeight)

            if let previous = lastReportedHeight, abs(clampedHeight - previous) < 0.5 {
                return
            }
            lastReportedHeight = clampedHeight

            if deferCallback || isUpdatingView {
                Task { @MainActor [weak self] in
                    guard let self, !self.isDismantled else { return }
                    self.parent.onHeightChange(clampedHeight)
                }
            } else {
                parent.onHeightChange(clampedHeight)
            }
        }

        func handleFocusChange(_ isFocused: Bool) {
            guard !isDismantled else { return }
            if lastReportedFocus == isFocused {
                return
            }
            lastReportedFocus = isFocused

            if isUpdatingView {
                Task { @MainActor [weak self] in
                    guard let self, !self.isDismantled else { return }
                    self.parent.onFocusChange(isFocused)
                }
            } else {
                parent.onFocusChange(isFocused)
            }
        }

        func handleDidMoveToWindow() {
            guard !isDismantled, let textView, textView.window != nil else { return }

            let wasUpdatingView = isUpdatingView
            isUpdatingView = true
            defer { isUpdatingView = wasUpdatingView }

            applyFocusTransitionsIfNeeded(on: textView)
            recomputeHeightIfNeeded(for: textView, deferCallback: true)
        }

        func handleWidthChange() {
            guard !isDismantled, let textView else { return }
            recomputeHeightIfNeeded(for: textView, deferCallback: true)
        }

        func handleSubmit() {
            guard !isDismantled else { return }
            parent.onSubmit()
        }

        func handleCancel() {
            guard !isDismantled else { return }
            parent.onCancel()
        }
    }
}

fileprivate final class NoteTextView: NSTextView {
    var placeholder: String = "" {
        didSet {
            if placeholder != oldValue {
                needsDisplay = true
            }
        }
    }
    var onFocusChange: ((Bool) -> Void)?
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onMoveToWindow: (() -> Void)?
    var onWidthChange: (() -> Void)?
    private var cursorTrackingArea: NSTrackingArea?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil, NSCursor.current == NSCursor.iBeam {
            NSCursor.arrow.set()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onMoveToWindow?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = cursorTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        NSCursor.arrow.set()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.width) > 0.5
        super.setFrameSize(newSize)
        if widthChanged {
            onWidthChange?()
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            onFocusChange?(false)
        }
        return resigned
    }

    override func setMarkedText(
        _ string: Any,
        selectedRange: NSRange,
        replacementRange: NSRange
    ) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        needsDisplay = true
    }

    override func unmarkText() {
        super.unmarkText()
        needsDisplay = true
    }

    override func doCommand(by selector: Selector) {
        if hasMarkedText() {
            super.doCommand(by: selector)
            return
        }

        if selector == #selector(NSResponder.insertNewline(_:)) {
            let modifiers = NSApp.currentEvent?.modifierFlags
                .intersection(.deviceIndependentFlagsMask) ?? []
            if modifiers.contains(.shift) || modifiers.contains(.option) {
                insertNewlineIgnoringFieldEditor(nil)
            } else {
                onSubmit?()
            }
            return
        }

        if selector == #selector(NSResponder.cancelOperation(_:)) {
            onCancel?()
            return
        }

        super.doCommand(by: selector)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        guard string.isEmpty, !hasMarkedText(), !placeholder.isEmpty else { return }

        let origin = textContainerOrigin
        let lineFragmentPadding = textContainer?.lineFragmentPadding ?? 5
        let insetWidth = textContainerInset.width
        let insetHeight = textContainerInset.height
        let availableWidth = max(0, bounds.width - insetWidth * 2 - lineFragmentPadding * 2)
        let availableHeight = max(0, bounds.height - insetHeight * 2)
        guard availableWidth > 0, availableHeight > 0 else { return }

        let drawRect = NSRect(
            x: origin.x + lineFragmentPadding,
            y: origin.y,
            width: availableWidth,
            height: availableHeight
        )
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 13.5),
            .foregroundColor: NSColor(white: 0.56, alpha: 1.0),
        ]
        (placeholder as NSString).draw(in: drawRect, withAttributes: attributes)
    }
}
