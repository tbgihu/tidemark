import AppKit
import ServiceManagement

/// The guided sheet for a permission only the user can give in System Settings (`Approval`): numbered steps, a button
/// that opens the exact pane, Tidemark's icon to drag into a list there, and a check every second while it is open
/// that closes it by itself, and reports it, once the permission is given. Cancel closes it without.
@MainActor
final class ApprovalSheet: NSObject {
    private let approval: Approval
    private let granted: () async -> Bool
    private let done: (Bool) -> Void
    private let sheet: NSWindow
    private weak var parent: NSWindow?
    private var timer: Timer?
    private var checking = false
    private static var shown: ApprovalSheet?

    /// Shows the sheet over `window`, unless one is already shown or `granted` already holds. `done` gets whether it
    /// was granted.
    static func show(_ approval: Approval, over window: NSWindow, granted: @escaping () async -> Bool,
                     done: @escaping (Bool) -> Void = { _ in }) {
        guard shown == nil else { return }
        let sheet = ApprovalSheet(approval, granted: granted, done: done)
        shown = sheet
        sheet.parent = window
        window.beginSheet(sheet.sheet)
        sheet.start()
    }

    private init(_ approval: Approval, granted: @escaping () async -> Bool, done: @escaping (Bool) -> Void) {
        self.approval = approval
        self.granted = granted
        self.done = done
        sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300), styleMask: [.titled], backing: .buffered,
                         defer: true)
        super.init()
        build()
    }

    private func build() {
        let title = NSTextField(labelWithString: approval.title)
        title.font = .systemFont(ofSize: NSFont.systemFontSize + 2, weight: .semibold)
        var rows: [NSView] = [title]
        for (index, step) in approval.steps.enumerated() {
            let number = NSTextField(labelWithString: "\(index + 1).")
            number.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            number.setContentHuggingPriority(.required, for: .horizontal)
            let text = NSTextField(wrappingLabelWithString: step)
            text.textColor = .labelColor
            text.preferredMaxLayoutWidth = 380
            let row = NSStackView(views: [number, text])
            row.alignment = .firstBaseline
            rows.append(row)
        }
        if approval.dragsApp {
            let icon = DraggableApp()
            let hint = NSTextField(wrappingLabelWithString: "Drag this into the Open at Login list")
            hint.textColor = .secondaryLabelColor
            hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            let drag = NSStackView(views: [icon, hint])
            drag.alignment = .centerY
            rows.append(drag)
        }
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        let waiting = NSTextField(labelWithString: approval.waiting)
        waiting.textColor = .secondaryLabelColor
        let status = NSStackView(views: [spinner, waiting])
        status.alignment = .centerY
        rows.append(status)
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let open = NSButton(title: approval.button, target: self, action: #selector(openSettings))
        open.keyEquivalent = "\r"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [spacer, cancel, open])
        rows.append(buttons)

        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.setCustomSpacing(14, after: title)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: 460),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        sheet.contentView = content
        sheet.setContentSize(content.fittingSize)
    }

    /// Checks every second while the sheet is open: nothing runs once it is closed.
    private func start() {
        let timer = Timer(timeInterval: Approval.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func poll() {
        guard !checking else { return }
        checking = true
        Task {
            let ok = await granted()
            checking = false
            if ok { finish(true) }
        }
    }

    @objc private func openSettings() {
        switch approval {
        case .loginItem: SMAppService.openSystemSettingsLoginItems()
        case .notifications: NSWorkspace.shared.open(approval.pane(identifier: Paths.identifier))
        }
    }

    @objc private func cancel() { finish(false) }

    private func finish(_ ok: Bool) {
        guard Self.shown === self else { return }
        timer?.invalidate()
        timer = nil
        parent?.endSheet(sheet)
        Self.shown = nil
        if ok { NSApp.activate() }
        done(ok)
    }
}

/// Tidemark's icon, which drags as the app itself: dropped into a list of apps in System Settings, it adds Tidemark.
private final class DraggableApp: NSImageView, NSDraggingSource {
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 56, height: 56))
        image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        imageScaling = .scaleProportionallyUpOrDown
        widthAnchor.constraint(equalToConstant: 56).isActive = true
        heightAnchor.constraint(equalToConstant: 56).isActive = true
        setAccessibilityLabel("Tidemark app, to drag into the Open at Login list")
        toolTip = "Drag into the Open at Login list in System Settings"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }
}
