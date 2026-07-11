import AppKit
import CoreGraphics
import Foundation
import ServiceManagement

private let preferenceKey = "com.apple.keyboard.fnState"

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var shortcutIsDown = false
    private var standardFunctionKeys = false
    private var modeHUD: ModeHUD?
    private var inputMonitoringItem: NSMenuItem?
    private var permissionTimer: Timer?
    private var launchAtLoginItem: NSMenuItem?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        standardFunctionKeys = readPreference()
        makeMenuBarItem()
        refreshInputMonitoring(requestAccess: true)
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.refreshInputMonitoring()
        }
    }

    private func makeMenuBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        updateStatus()

        let menu = NSMenu()
        menu.delegate = self
        let toggle = NSMenuItem(title: "切り替える (Shift + fn)", action: #selector(toggleFromMenu), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        let permission = NSMenuItem(title: "入力監視を許可…", action: #selector(requestInputMonitoring), keyEquivalent: "")
        permission.target = self
        inputMonitoringItem = permission
        menu.addItem(permission)
        let launchAtLogin = NSMenuItem(title: "ログイン時に起動", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLogin.target = self
        launchAtLoginItem = launchAtLogin
        menu.addItem(launchAtLogin)
        updateLaunchAtLoginItem()
        menu.addItem(.separator())
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
        let versionItem = NSMenuItem(title: "バージョン \(version)", action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)
        let quit = NSMenuItem(title: "終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshInputMonitoring()
        updateLaunchAtLoginItem()
    }

    private func installEventTap() {
        guard CGPreflightListenEventAccess() else { return }
        if let eventTap, CFMachPortIsValid(eventTap) { return }

        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let app = Unmanaged<AppDelegate>.fromOpaque(userInfo).takeUnretainedValue()

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = app.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }

            let flags = event.flags
            let comboDown = flags.contains(.maskShift) && flags.contains(.maskSecondaryFn)
            if comboDown && !app.shortcutIsDown {
                app.shortcutIsDown = true
                DispatchQueue.main.async { app.toggle() }
            } else if !comboDown {
                app.shortcutIsDown = false
            }
            return Unmanaged.passUnretained(event)
        }

        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )

        guard let eventTap else {
            updateInputMonitoringItem()
            return
        }
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }

    private func removeEventTap() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            self.runLoopSource = nil
        }
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            CFMachPortInvalidate(eventTap)
            self.eventTap = nil
        }
        shortcutIsDown = false
    }

    private func refreshInputMonitoring(requestAccess: Bool = false) {
        var allowed = CGPreflightListenEventAccess()
        if requestAccess && !allowed {
            allowed = CGRequestListenEventAccess()
        }

        if allowed {
            installEventTap()
        } else if eventTap != nil {
            removeEventTap()
        }
        updateInputMonitoringItem(allowed: allowed)
    }

    private func updateInputMonitoringItem(allowed: Bool? = nil) {
        let isAllowed = allowed ?? CGPreflightListenEventAccess()
        inputMonitoringItem?.title = isAllowed ? "入力監視: 許可済み" : "入力監視を許可…"
        inputMonitoringItem?.state = isAllowed ? .on : .off
    }

    @objc private func toggleFromMenu() { toggle() }

    private func toggle() {
        let newValue = !readPreference()
        guard writePreference(newValue) else {
            NSSound.beep()
            return
        }
        standardFunctionKeys = newValue
        updateStatus()
        if modeHUD == nil { modeHUD = ModeHUD() }
        modeHUD?.show(standardFunctionKeys: newValue)
    }

    private func readPreference() -> Bool {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        task.arguments = ["read", "-g", preferenceKey]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try? task.run()
        task.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return value == "1" || value.lowercased() == "true"
    }

    private func writePreference(_ enabled: Bool) -> Bool {
        let defaults = Process()
        defaults.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        defaults.arguments = ["write", "-g", preferenceKey, "-bool", enabled ? "true" : "false"]
        try? defaults.run()
        defaults.waitUntilExit()
        guard defaults.terminationStatus == 0 else { return false }

        let activate = Process()
        activate.executableURL = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings")
        activate.arguments = ["-u"]
        try? activate.run()
        activate.waitUntilExit()
        return activate.terminationStatus == 0
    }

    private func updateStatus() {
        statusItem.button?.title = standardFunctionKeys ? "F1" : "☀︎"
        statusItem.button?.toolTip = standardFunctionKeys
            ? "標準ファンクションキー (F1、F2…として動作)"
            : "特殊機能キー (明るさ、音量…として動作)"
    }

    @objc private func requestInputMonitoring() {
        refreshInputMonitoring(requestAccess: true)
        if !CGPreflightListenEventAccess() { openInputMonitoring() }
    }

    private func openInputMonitoring() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
        NSWorkspace.shared.open(url)
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            updateLaunchAtLoginItem()

            if SMAppService.mainApp.status == .requiresApproval {
                showLaunchAtLoginApprovalAlert()
            }
        } catch {
            updateLaunchAtLoginItem()
            let alert = NSAlert()
            alert.messageText = "ログイン時の起動設定を変更できませんでした"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    private func updateLaunchAtLoginItem() {
        launchAtLoginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    private func showLaunchAtLoginApprovalAlert() {
        let alert = NSAlert()
        alert.messageText = "ログイン項目の承認が必要です"
        alert.informativeText = "システム設定の「ログイン項目」で FnSwitch を許可してください。"
        alert.addButton(withTitle: "設定を開く")
        alert.addButton(withTitle: "あとで")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}

private final class ModeHUD {
    private let window: NSWindow
    private let symbolView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private var hideWorkItem: DispatchWorkItem?

    init() {
        let content = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 300, height: 150))
        content.material = .hudWindow
        content.blendingMode = .behindWindow
        content.state = .active
        content.wantsLayer = true
        content.layer?.cornerRadius = 20
        content.layer?.masksToBounds = true

        symbolView.imageScaling = .scaleProportionallyUpOrDown
        symbolView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        detailLabel.font = .systemFont(ofSize: 13, weight: .regular)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.alignment = .center
        detailLabel.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(symbolView)
        content.addSubview(titleLabel)
        content.addSubview(detailLabel)
        NSLayoutConstraint.activate([
            symbolView.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            symbolView.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            symbolView.widthAnchor.constraint(equalToConstant: 48),
            symbolView.heightAnchor.constraint(equalToConstant: 48),
            titleLabel.topAnchor.constraint(equalTo: symbolView.bottomAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            detailLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            detailLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16)
        ])

        window = NSWindow(
            contentRect: content.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = content
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
    }

    func show(standardFunctionKeys: Bool) {
        hideWorkItem?.cancel()

        let symbolName = standardFunctionKeys ? "f.square.fill" : "sun.max.fill"
        let configuration = NSImage.SymbolConfiguration(pointSize: 42, weight: .medium)
        symbolView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        symbolView.contentTintColor = standardFunctionKeys ? .systemBlue : .systemOrange
        titleLabel.stringValue = standardFunctionKeys ? "標準ファンクションキー" : "特殊機能キー"
        detailLabel.stringValue = standardFunctionKeys ? "F1、F2…として動作" : "明るさ、音量…として動作"

        let screen = NSScreen.main ?? NSScreen.screens.first
        if let frame = screen?.visibleFrame {
            window.setFrameOrigin(NSPoint(
                x: frame.midX - window.frame.width / 2,
                y: frame.midY - window.frame.height / 2
            ))
        }

        window.alphaValue = 1
        window.orderFrontRegardless()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.window.animator().alphaValue = 0
            } completionHandler: {
                self.window.orderOut(nil)
            }
        }
        hideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: workItem)
    }
}
