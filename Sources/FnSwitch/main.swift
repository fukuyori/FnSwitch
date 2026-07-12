import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import ServiceManagement

private let preferenceKey = "com.apple.keyboard.fnState"
private let shortcutKeyCodeKey = "shortcutKeyCode"
private let shortcutModifiersKey = "shortcutModifiers"

private let relevantModifiers: CGEventFlags = [
    .maskSecondaryFn, .maskShift, .maskControl, .maskAlternate, .maskCommand
]

struct Shortcut: Equatable {
    var keyCode: Int64?
    var modifiers: CGEventFlags

    static let fnEsc = Shortcut(keyCode: 53, modifiers: .maskSecondaryFn)
    static let shiftFn = Shortcut(keyCode: nil, modifiers: [.maskShift, .maskSecondaryFn])

    // keyCode == nil は修飾キーのみの組み合わせ。誤爆防止のため単独修飾キーは不可。
    var isValid: Bool {
        if keyCode != nil { return !modifiers.isEmpty }
        return modifiers.rawValue.nonzeroBitCount >= 2
    }

    static func load() -> Shortcut {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: shortcutModifiersKey) != nil else { return .fnEsc }
        let modifiers = CGEventFlags(rawValue: UInt64(defaults.integer(forKey: shortcutModifiersKey)))
            .intersection(relevantModifiers)
        let keyCode = (defaults.object(forKey: shortcutKeyCodeKey) as? Int).map(Int64.init)
        let shortcut = Shortcut(keyCode: keyCode, modifiers: modifiers)
        return shortcut.isValid ? shortcut : .fnEsc
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(Int(modifiers.rawValue), forKey: shortcutModifiersKey)
        if let keyCode {
            defaults.set(Int(keyCode), forKey: shortcutKeyCodeKey)
        } else {
            defaults.removeObject(forKey: shortcutKeyCodeKey)
        }
    }

    var displayName: String {
        var parts: [String] = []
        if modifiers.contains(.maskSecondaryFn) { parts.append("fn") }
        if modifiers.contains(.maskControl) { parts.append("⌃") }
        if modifiers.contains(.maskAlternate) { parts.append("⌥") }
        if modifiers.contains(.maskShift) { parts.append("⇧") }
        if modifiers.contains(.maskCommand) { parts.append("⌘") }
        if let keyCode { parts.append(Shortcut.keyName(for: keyCode)) }
        return parts.joined(separator: " + ")
    }

    static func keyName(for keyCode: Int64) -> String {
        let special: [Int64: String] = [
            36: "return", 48: "tab", 49: "space", 51: "delete", 53: "esc",
            76: "enter", 114: "help", 115: "home", 116: "page up", 117: "⌦",
            119: "end", 121: "page down", 123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
            105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17",
            79: "F18", 80: "F19", 90: "F20"
        ]
        if let name = special[keyCode] { return name }

        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutPointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return "キーコード \(keyCode)" }
        let layoutData = Unmanaged<CFData>.fromOpaque(layoutPointer).takeUnretainedValue() as Data

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = layoutData.withUnsafeBytes { buffer -> OSStatus in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else {
                return OSStatus(paramErr)
            }
            return UCKeyTranslate(
                layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState, chars.count, &length, &chars
            )
        }
        guard status == noErr, length > 0 else { return "キーコード \(keyCode)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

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
    fileprivate var shortcut = Shortcut.load()
    fileprivate var isRecordingShortcut = false
    private var toggleItem: NSMenuItem?
    private var fnEscItem: NSMenuItem?
    private var shiftFnItem: NSMenuItem?
    private var customShortcutItem: NSMenuItem?
    private var shortcutRecorder: ShortcutRecorder?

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
        let toggle = NSMenuItem(title: "", action: #selector(toggleFromMenu), keyEquivalent: "")
        toggle.target = self
        toggleItem = toggle
        menu.addItem(toggle)
        menu.addItem(.separator())

        let shortcutParent = NSMenuItem(title: "ショートカット", action: nil, keyEquivalent: "")
        let shortcutMenu = NSMenu()
        let fnEsc = NSMenuItem(title: "fn + esc", action: #selector(selectFnEsc), keyEquivalent: "")
        fnEsc.target = self
        fnEscItem = fnEsc
        shortcutMenu.addItem(fnEsc)
        let shiftFn = NSMenuItem(title: "⇧ + fn", action: #selector(selectShiftFn), keyEquivalent: "")
        shiftFn.target = self
        shiftFnItem = shiftFn
        shortcutMenu.addItem(shiftFn)
        shortcutMenu.addItem(.separator())
        let custom = NSMenuItem(title: "その他のキーを設定…", action: #selector(recordShortcut), keyEquivalent: "")
        custom.target = self
        customShortcutItem = custom
        shortcutMenu.addItem(custom)
        shortcutParent.submenu = shortcutMenu
        menu.addItem(shortcutParent)
        updateShortcutMenu()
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

        let mask = CGEventMask(
            (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        )
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let app = Unmanaged<AppDelegate>.fromOpaque(userInfo).takeUnretainedValue()

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = app.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            guard !app.isRecordingShortcut else { return Unmanaged.passUnretained(event) }

            let shortcut = app.shortcut
            let activeModifiers = event.flags.intersection(relevantModifiers)

            if let keyCode = shortcut.keyCode {
                if type == .keyDown,
                   event.getIntegerValueField(.keyboardEventKeycode) == keyCode,
                   event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
                   activeModifiers == shortcut.modifiers {
                    DispatchQueue.main.async { app.toggle() }
                }
            } else if type == .flagsChanged {
                let comboDown = activeModifiers == shortcut.modifiers
                if comboDown && !app.shortcutIsDown {
                    app.shortcutIsDown = true
                    DispatchQueue.main.async { app.toggle() }
                } else if !comboDown {
                    app.shortcutIsDown = false
                }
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

    @objc private func selectFnEsc() { setShortcut(.fnEsc) }

    @objc private func selectShiftFn() { setShortcut(.shiftFn) }

    @objc private func recordShortcut() {
        guard shortcutRecorder == nil else { return }
        isRecordingShortcut = true
        let recorder = ShortcutRecorder { [weak self] captured in
            guard let self else { return }
            self.isRecordingShortcut = false
            self.shortcutRecorder = nil
            if let captured { self.setShortcut(captured) }
        }
        shortcutRecorder = recorder
        recorder.begin()
    }

    private func setShortcut(_ newShortcut: Shortcut) {
        shortcut = newShortcut
        newShortcut.save()
        shortcutIsDown = false
        updateShortcutMenu()
    }

    private func updateShortcutMenu() {
        toggleItem?.title = "切り替える (\(shortcut.displayName))"
        fnEscItem?.state = shortcut == .fnEsc ? .on : .off
        shiftFnItem?.state = shortcut == .shiftFn ? .on : .off
        let isCustom = shortcut != .fnEsc && shortcut != .shiftFn
        customShortcutItem?.state = isCustom ? .on : .off
        customShortcutItem?.title = isCustom
            ? "その他のキーを設定… (現在: \(shortcut.displayName))"
            : "その他のキーを設定…"
    }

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

private final class ShortcutRecorder: NSObject {
    private let panel: NSPanel
    private let instructionLabel = NSTextField(labelWithString: "新しいショートカットのキーを押してください")
    private let previewLabel = NSTextField(labelWithString: " ")
    private var keyMonitor: Any?
    private var heldModifiers: CGEventFlags = []
    private let completion: (Shortcut?) -> Void
    private var finished = false

    init(completion: @escaping (Shortcut?) -> Void) {
        self.completion = completion
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 170),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.title = "ショートカットの設定"
        panel.isReleasedWhenClosed = false

        let content = NSView(frame: panel.contentLayoutRect)

        instructionLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        instructionLabel.alignment = .center
        instructionLabel.translatesAutoresizingMaskIntoConstraints = false

        previewLabel.font = .monospacedSystemFont(ofSize: 18, weight: .medium)
        previewLabel.alignment = .center
        previewLabel.textColor = .secondaryLabelColor
        previewLabel.translatesAutoresizingMaskIntoConstraints = false

        let hintLabel = NSTextField(
            wrappingLabelWithString: "修飾キー(fn、⇧、⌃、⌥、⌘)+キー、または修飾キーを2つ以上押して離すと設定されます。esc キー単独でキャンセルします。"
        )
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.alignment = .center
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        let cancelButton = NSButton(title: "キャンセル", target: self, action: #selector(cancel))
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(instructionLabel)
        content.addSubview(previewLabel)
        content.addSubview(hintLabel)
        content.addSubview(cancelButton)
        NSLayoutConstraint.activate([
            instructionLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            instructionLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            instructionLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            previewLabel.topAnchor.constraint(equalTo: instructionLabel.bottomAnchor, constant: 10),
            previewLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            previewLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            hintLabel.topAnchor.constraint(equalTo: previewLabel.bottomAnchor, constant: 10),
            hintLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            hintLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            cancelButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            cancelButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16)
        ])
        panel.contentView = content
    }

    func begin() {
        NSApp.activate(ignoringOtherApps: true)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            self?.handle(event)
            return nil
        }
    }

    private func handle(_ event: NSEvent) {
        let activeModifiers = (event.cgEvent?.flags ?? []).intersection(relevantModifiers)
        if event.type == .keyDown {
            if event.keyCode == 53 && activeModifiers.isEmpty {
                finish(nil)
                return
            }
            let candidate = Shortcut(keyCode: Int64(event.keyCode), modifiers: activeModifiers)
            if candidate.isValid {
                finish(candidate)
            } else {
                instructionLabel.stringValue = "修飾キーと組み合わせてください"
                NSSound.beep()
            }
        } else {
            heldModifiers.formUnion(activeModifiers)
            if activeModifiers.isEmpty {
                let candidate = Shortcut(keyCode: nil, modifiers: heldModifiers)
                heldModifiers = []
                previewLabel.stringValue = " "
                if candidate.isValid { finish(candidate) }
            } else {
                previewLabel.stringValue = Shortcut(keyCode: nil, modifiers: activeModifiers).displayName
            }
        }
    }

    @objc private func cancel() { finish(nil) }

    private func finish(_ shortcut: Shortcut?) {
        guard !finished else { return }
        finished = true
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        panel.orderOut(nil)
        completion(shortcut)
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
