import AppKit
import ServiceManagement

// An accessory app has no Edit menu to dispatch Command-V.
private final class TokenField: NSSecureTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "v", let editor = currentEditor() {
            editor.paste(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private enum MenuIcon {
    static let syncing = make(red: 0.48, green: 0.20, blue: 0.94)
    static let inactive = make(red: 0.40, green: 0.42, blue: 0.47)

    private static func make(red: CGFloat, green: CGFloat, blue: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
            let tile = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.5, yRadius: 4.5)
            NSColor(srgbRed: red, green: green, blue: blue, alpha: 1).setFill()
            tile.fill()
            NSColor.white.withAlphaComponent(0.6).setStroke()
            tile.lineWidth = 0.75
            tile.stroke()

            NSColor.white.setFill()
            let beam = NSBezierPath()
            beam.move(to: NSPoint(x: 6, y: 13))
            beam.line(to: NSPoint(x: 14, y: 14.5))
            beam.line(to: NSPoint(x: 14, y: 12))
            beam.line(to: NSPoint(x: 6, y: 10.5))
            beam.close()
            beam.fill()
            for (x, y): (CGFloat, CGFloat) in [(3, 3.5), (9.5, 5)] {
                NSRect(x: x + 3, y: y + 2, width: 1.5, height: 7).fill()
                NSBezierPath(ovalIn: NSRect(x: x, y: y, width: 4.5, height: 3.75)).fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}

@main @MainActor final class App: NSObject, NSApplicationDelegate {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--music-read" {
            MusicReader.runOnce()
            return
        }
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    let loop = SyncLoop(read: MusicReader.read)
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var slack: Slack? {
        didSet { loop.profile = slack?.profile }
    }
    var account: String?
    var history: [String] = []
    var operation: Task<Void, Never>?
    var now: Int { loop.now() }
    var message: String {
        get { loop.message }
        set { loop.message = newValue }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!).count > 1 {
            NSApp.terminate(nil)
            return
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(event(_:)),
            name: .init("com.apple.Music.playerInfo"), object: nil, suspensionBehavior: .deliverImmediately)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didWakeNotification, NSWorkspace.willSleepNotification] {
            center.addObserver(self, selector: #selector(workspace(_:)), name: name, object: nil)
        }
        loop.report = { [weak self] in self?.log($0) }
        loop.invalidateAccount = { [weak self] in self?.account = nil }
        loop.render = { [weak self] in self?.render() }
        render()
        loop.refresh()
    }

    func log(_ line: String) {
        history.append(Date().formatted(date: .omitted, time: .standard) + " " + line)
        history = Array(history.suffix(20))
    }
    func render() {
        let mode = loop.sync.suspended ? "Manual override" : (loop.live ? "Syncing" : "Preview")
        item.button?.image = loop.live ? MenuIcon.syncing : MenuIcon.inactive
        item.button?.setAccessibilityLabel("SlackMusic, " + mode)
        item.button?.toolTip = "SlackMusic • " + mode
        let menu = NSMenu()
        func row(_ title: String, _ action: Selector? = nil) {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
        }
        row(mode)
        switch loop.playback {
        case let .playing(title, artist): row(String("\(title) — \(artist)".prefix(85)))
        case let .idle(state): row("Music • " + state)
        case .unknown: row("Music unverified • check Diagnostics")
        }
        if let account { row(String(account.prefix(65))) }
        row(message)
        menu.addItem(.separator())
        if slack != nil && account == nil {
            row("Verify Slack account…", #selector(verify))
        } else if loop.sync.suspended { row("Resume after override…", #selector(resumeSync)) }
        else if slack != nil { row(loop.enabled ? "Pause syncing" : "Enable syncing…", #selector(toggle)) }
        if slack == nil { row("Connect Slack…", #selector(connect)) }
        row("Disconnect and forget token…", #selector(disconnect))
        row("Stop now and quit", #selector(quit))
        menu.addItem(.separator())
        row(loop.sync.emoji == .purple ? "Use standard Slack note" : "Use purple Slack note…", #selector(toggleEmoji))
        row("Refresh Music", #selector(refresh))
        row("Diagnostics…", #selector(diagnostics))
        let login = SMAppService.mainApp.status
        row(login == .enabled || login == .requiresApproval ? "Disable Start at Login" : "Enable Start at Login…", #selector(loginToggle))
        row("Uninstall…", #selector(uninstall))
        row("Quit", #selector(quit))
        item.menu = menu
    }
    func ask(_ title: String, _ detail: String, _ button: String? = nil) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: button ?? "OK")
        if button != nil { alert.addButton(withTitle: "Cancel") }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
    @objc func diagnostics() {
        _ = ask("SlackMusic diagnostics", """
        \(ProcessInfo.processInfo.operatingSystemVersionString)
        \(message)
        Local events only. Refresh Music for a new read.
        \(history.joined(separator: "\n"))
        """)
    }
    @objc func workspace(_ note: Notification) {
        if note.name == NSWorkspace.willSleepNotification {
            loop.asleep = true
            operation?.cancel()
            return
        }
        if note.name == NSWorkspace.didWakeNotification { loop.asleep = false; return }
        else {
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == "com.apple.Music" else { return }
            if note.name == NSWorkspace.didTerminateApplicationNotification {
                loop.evidence = MusicEvidence()
            }
        }
        loop.refresh(after: 2)
    }
    @objc func event(_ note: Notification) {
        let fields = note.userInfo ?? [:]
        loop.event(state: fields["Player State"] as? String, title: fields["Name"] as? String,
                   artist: fields["Artist"] as? String)
    }
    @objc func toggleEmoji() {
        if loop.sync.emoji == .standard {
            guard ask("Use :slackmusic: in Slack?", "First upload Assets/slackmusic.png as slackmusic in your personal workspace. This choice lasts until quit or disconnect.", "Use purple note") else { return }
            loop.sync.emoji = .purple
        } else {
            loop.sync.emoji = .standard
        }
        render()
        if loop.live { loop.refresh() }
    }
    @objc func refresh() { loop.refresh() }
    func stop() {
        loop.enabled = false
        loop.cancel()
        operation?.cancel()
        message = "Paused • prior status expires within 3 min"
        render()
    }
    @objc func toggle() {
        if loop.enabled { stop(); return }
        guard let account, ask("Enable live Slack syncing?", "Confirm your personal workspace and account • \(account). Music titles will be visible there. Existing statuses are preserved.", "Enable syncing") else { return }
        loop.enabled = true
        message = "Connected • waiting for playback"
        refresh()
    }
    @objc func resumeSync() {
        guard ask("Resume live syncing?", "Clear your custom status in Slack first. An existing status will suspend syncing again.", "Resume") else { return }
        loop.sync.suspended = false
        loop.enabled = true
        refresh()
    }
    @objc func verify() {
        guard let client = slack, operation == nil else { return }
        if now < loop.sync.retryAt {
            message = "Wait \(loop.sync.retryAt - now)s before verifying"
            render()
            return
        }
        message = "Verifying Slack account…"
        render()
        operation = Task {
            defer { operation = nil; render() }
            do {
                let identity = try await client.account()
                guard !Task.isCancelled, slack === client else { return }
                account = identity
                message = "Connected • preview only"
                log("Account verified")
            } catch {
                guard !Task.isCancelled, slack === client else { return }
                let failure = error as? Failure ?? .retry(nil)
                if case .retry(let delay) = failure { loop.sync.failed(now: now, retryAfter: delay) }
                message = failure.label
                log(message)
            }
        }
    }
    @objc func connect() {
        do {
            if let stored = try Vault.load() {
                slack = Slack(stored)
            } else {
                let alert = NSAlert()
                alert.messageText = "Connect personal Slack"
                alert.informativeText = "Enter your personal workspace user token. Save stores it in this Mac’s Keychain. No Slack writes until you enable syncing."
                let field = TokenField(frame: NSRect(x: 0, y: 0, width: 360, height: 26))
                alert.accessoryView = field
                alert.window.initialFirstResponder = field
                alert.addButton(withTitle: "Save to Keychain")
                alert.addButton(withTitle: "Cancel")
                NSApp.activate(ignoringOtherApps: true)
                defer { field.stringValue = "" }
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard value.hasPrefix("xoxp-"), value.count > 10,
                      value.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else {
                    message = "Expected a Slack user token"
                    render()
                    return
                }
                try Vault.save(value)
                slack = Slack(value)
            }
            message = "Keychain connected • token unverified"
        } catch { message = (error as? Failure)?.label ?? "Keychain error" }
        render()
    }
    @objc func disconnect() {
        guard ask("Forget personal Slack?", "Stop requests and delete only SlackMusic’s Keychain item. An existing music status expires automatically.", "Disconnect") else { return }
        stop()
        slack = nil
        account = nil
        loop.sync = Sync(nextWrite: loop.sync.nextWrite, retryAt: loop.sync.retryAt)
        do { try Vault.remove(); message = "Slack disconnected" }
        catch { message = "Could not remove Keychain item" }
        render()
    }
    @objc func loginToggle() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled || service.status == .requiresApproval { try service.unregister() }
            else if ask("Start at Login?", "Register this build with macOS Login Items. It always opens in preview.", "Register") { try service.register() }
            if service.status == .requiresApproval { message = "Approve in System Settings → Login Items" }
        } catch { message = "Login item unavailable • see README" }
        render()
    }
    @objc func uninstall() {
        guard ask("Remove SlackMusic settings?", "Stops syncing, unregisters Start at Login and removes the SlackMusic token. After quitting, move SlackMusic.app to Trash.", "Remove settings and quit") else { return }
        stop()
        slack = nil
        let service = SMAppService.mainApp
        var failures = [String]()
        do { if service.status == .enabled || service.status == .requiresApproval { try service.unregister() } }
        catch { failures.append("Login Items") }
        do { try Vault.remove() } catch { failures.append("Keychain") }
        if !failures.isEmpty { _ = ask("Manual cleanup needed", failures.joined(separator: ", ") + " • see README") }
        quit()
    }
    @objc func quit() { stop(); NSApp.terminate(nil) }
}
