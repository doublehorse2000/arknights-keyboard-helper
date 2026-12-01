import AppKit
import Carbon
import CoreGraphics
import OSLog
import ScreenCaptureKit
import ServiceManagement
import SwiftUI

let gameID = "com.hypergryph.arknights"
let gameURL = URL(fileURLWithPath: "/Applications/Arknights.app")
let logger = Logger(subsystem: "local.arknights.keys", category: "Hotkeys")

struct GameWindow: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let bounds: CGRect

    static func find(pid: pid_t) -> GameWindow? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        return windows.compactMap { info -> GameWindow? in
            guard let owner = info[kCGWindowOwnerPID as String] as? Int, owner == Int(pid),
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let number = info[kCGWindowNumber as String] as? UInt32,
                  let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw),
                  bounds.width >= 360, bounds.height >= 200 else { return nil }
            return GameWindow(id: number, pid: pid, bounds: bounds)
        }.max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }

    func globalPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: bounds.minX + point.x * bounds.width, y: bounds.minY + point.y * bounds.height)
    }
}

@MainActor
final class Capture {
    private var cached: (GameWindow, SCContentFilter)?

    func image(of game: GameWindow, maxWidth: Int) async throws -> CGImage {
        let filter: SCContentFilter
        if let cached, cached.0 == game {
            filter = cached.1
        } else {
            let available = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let window = available.windows.first(where: { $0.windowID == game.id }) else {
                throw CaptureError.window
            }
            filter = SCContentFilter(desktopIndependentWindow: window)
            cached = (game, filter)
        }
        let configuration = SCStreamConfiguration()
        configuration.width = maxWidth
        configuration.height = Int((Double(maxWidth) * game.bounds.height / game.bounds.width).rounded())
        configuration.ignoreShadowsSingleWindow = true
        configuration.showsCursor = false
        configuration.capturesAudio = false
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            cached = nil
            throw error
        }
    }

    enum CaptureError: LocalizedError {
        case window
        var errorDescription: String? { "找不到游戏画面。请打开《明日方舟》并保持窗口未最小化。" }
    }
}

final class Hotkeys {
    private var handler: EventHandlerRef?
    private var entries: [(EventHotKeyRef, UInt64)] = []
    private var held = Set<UInt32>()
    var action: ((UInt64) -> Void)?

    init() {
        var eventTypes = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                          EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotkeyID = EventHotKeyID()
            let result = GetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkeyID)
            guard result == noErr, hotkeyID.signature == 0x41524B4E else { return OSStatus(eventNotHandledErr) }
            let hotkeys = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
            hotkeys.receive(hotkeyID.id, pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, eventTypes.count, &eventTypes, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    private func receive(_ id: UInt32, pressed: Bool) {
        guard id > 0, Int(id) <= entries.count else { return }
        if pressed {
            guard held.insert(id).inserted else { return }
            action?(entries[Int(id) - 1].1)
        } else {
            held.remove(id)
        }
    }

    func replace(with shortcuts: [Shortcut]) -> [String] {
        for entry in entries { UnregisterEventHotKey(entry.0) }
        entries.removeAll()
        held.removeAll()
        var seen = Set<UInt64>()
        var errors: [String] = []
        for key in shortcuts where seen.insert(key.identity).inserted {
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x41524B4E, id: UInt32(entries.count + 1))
            let result = RegisterEventHotKey(key.code, key.modifiers, id, GetApplicationEventTarget(),
                                             OptionBits(kEventHotKeyExclusive), &reference)
            if result == noErr, let reference {
                entries.append((reference, key.identity))
            } else {
                errors.append(key.label)
                logger.error("Hotkey registration \(key.label, privacy: .public) failed: \(result)")
            }
        }
        return errors
    }

    deinit {
        for entry in entries { UnregisterEventHotKey(entry.0) }
        if let handler { RemoveEventHandler(handler) }
    }
}

struct BattleView {
    let pixels: Pixels
    let detector: Detector

    var speed: CGPoint? { detector.point(for: [.speed1, .speed2], in: pixels) }
    var hud: CGPoint? { detector.point(for: [.hud], in: pixels) }
    var menuBack: CGPoint? { detector.point(for: [.back], in: pixels) }
    var retreat: CGPoint? { detector.point(for: [.retreat, .retreatPaused], in: pixels) }
    var skill: CGPoint? { detector.point(for: [.ready], in: pixels) }

    func point(for action: Builtin) -> CGPoint? {
        switch action {
        case .back:
            if let next = detector.point(for: [.continueScreen], in: pixels) { return next }
            if let back = menuBack { return back }
            guard let hud else { return nil }
            return CGPoint(x: hud.x + 0.5291, y: hud.y + 0.0168 * Double(pixels.width) / Double(pixels.height))
        case .speed:
            return speed
        case .retreat:
            return hud == nil && speed == nil ? nil : retreat
        case .skill:
            guard hud != nil || speed != nil, let ready = skill else { return nil }
            return CGPoint(x: ready.x - 0.0015, y: ready.y - 0.036 * Double(pixels.width) / Double(pixels.height))
        }
    }

    func scope() -> Scope? {
        if hud != nil || speed != nil {
            return retreat == nil && skill == nil ? .battle : .selected
        }
        if menuBack != nil || detector.point(for: [.home], in: pixels) != nil { return .menu }
        return nil
    }
}

@MainActor
final class Assistant: NSObject, NSApplicationDelegate, ObservableObject {
    private static let supportURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Arknights Keys", isDirectory: true)
    private static let preferences = supportURL.appendingPathComponent("bindings.json")
    @Published var configuration: Configuration = Configuration() {
        didSet {
            let activeKeysChanged = oldValue.enabled != configuration.enabled ||
                oldValue.shortcuts.map(\.identity) != configuration.shortcuts.map(\.identity)
            save()
            if activeKeysChanged { refreshHotkeys() }
        }
    }
    @Published private(set) var accessibility = false
    @Published private(set) var screenRecording = false
    @Published private(set) var loginEnabled = false
    @Published private(set) var message = ""
    @Published private(set) var preview: CGImage?
    @Published private(set) var previewLoading = false
    private let pointEditor = PointEditor()
    private let capture = Capture()
    private let hotkeys = Hotkeys()
    private var busy = false
    private var activation = 0
    private var status: NSStatusItem!
    private var window: NSWindow?
    private var notification: NSObjectProtocol?
    private var permissionsTimer: Timer?
    private var blockedKeys: [String] = []
    private let detector = Detector(resources: Bundle.main.resourceURL!)
    private var isGameFrontmost: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == gameID }

    private static let menuBarIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()

            let bell = NSBezierPath()
            bell.move(to: NSPoint(x: 1, y: 8.7))
            bell.curve(to: NSPoint(x: 9.2, y: 16.6), controlPoint1: NSPoint(x: 1.7, y: 13.7),
                       controlPoint2: NSPoint(x: 4.9, y: 16.6))
            bell.curve(to: NSPoint(x: 17.1, y: 8.8), controlPoint1: NSPoint(x: 13.7, y: 16.6),
                       controlPoint2: NSPoint(x: 16.6, y: 12.7))
            bell.curve(to: NSPoint(x: 12, y: 8.6), controlPoint1: NSPoint(x: 15.9, y: 7.2),
                       controlPoint2: NSPoint(x: 13.9, y: 7.1))
            bell.curve(to: NSPoint(x: 6.6, y: 8.5), controlPoint1: NSPoint(x: 10.7, y: 7.1),
                       controlPoint2: NSPoint(x: 8, y: 7.1))
            bell.curve(to: NSPoint(x: 1, y: 8.7), controlPoint1: NSPoint(x: 4.5, y: 6.9),
                       controlPoint2: NSPoint(x: 2.5, y: 7.3))
            bell.close()
            // A single cutout catches the light on the translucent canopy.
            bell.move(to: NSPoint(x: 3.9, y: 10.3))
            bell.curve(to: NSPoint(x: 9.2, y: 14.9), controlPoint1: NSPoint(x: 4.1, y: 13),
                       controlPoint2: NSPoint(x: 6.9, y: 15.2))
            bell.curve(to: NSPoint(x: 3.9, y: 10.3), controlPoint1: NSPoint(x: 7.2, y: 14),
                       controlPoint2: NSPoint(x: 5.5, y: 12.2))
            bell.close()
            bell.windingRule = .evenOdd
            bell.fill()

            let tendrils = NSBezierPath()
            tendrils.move(to: NSPoint(x: 4.4, y: 8.1))
            tendrils.curve(to: NSPoint(x: 2.9, y: 2.9), controlPoint1: NSPoint(x: 3, y: 6.3),
                           controlPoint2: NSPoint(x: 6.3, y: 4.6))
            tendrils.move(to: NSPoint(x: 9.2, y: 8))
            tendrils.curve(to: NSPoint(x: 8.1, y: 1.3), controlPoint1: NSPoint(x: 6.7, y: 5.6),
                           controlPoint2: NSPoint(x: 11.2, y: 3.4))
            tendrils.move(to: NSPoint(x: 13.9, y: 8.1))
            tendrils.curve(to: NSPoint(x: 13.5, y: 2.9), controlPoint1: NSPoint(x: 11.5, y: 6.4),
                           controlPoint2: NSPoint(x: 15.7, y: 4.7))
            tendrils.lineWidth = 1.55
            tendrils.lineCapStyle = .round
            NSColor.black.setStroke()
            tendrils.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "明日方舟键位助手"
        return image
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bytes = try? Data(contentsOf: Self.preferences) {
            do {
                configuration = try JSONDecoder().decode(Configuration.self, from: bytes)
            } catch {
                message = "键位配置读取失败，已使用默认键位。"
            }
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = Self.menuBarIcon
        status.button?.toolTip = "明日方舟键位助手"
        hotkeys.action = { [weak self] key in self?.handle(key) }
        self.notification = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.activation += 1
                self?.refreshHotkeys()
            }
        }
        refreshPermissions()
        refreshHotkeys()
        permissionsTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPermissions() }
        }
        if !UserDefaults.standard.bool(forKey: "openedSettings") {
            UserDefaults.standard.set(true, forKey: "openedSettings")
            openSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: Self.supportURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(configuration).write(to: Self.preferences, options: .atomic)
        } catch {
            message = "无法保存键位。\(error.localizedDescription)"
        }
    }

    private func refreshPermissions() {
        let accessible = AXIsProcessTrusted()
        let recording = CGPreflightScreenCaptureAccess()
        let login = SMAppService.mainApp.status == .enabled
        if accessibility != accessible { accessibility = accessible }
        if screenRecording != recording { screenRecording = recording }
        if loginEnabled != login { loginEnabled = login }
    }

    private func refreshHotkeys() {
        let active = configuration.enabled && isGameFrontmost
        blockedKeys = hotkeys.replace(with: active ? configuration.shortcuts : [])
        guard status != nil else { return }
        status.button?.appearsDisabled = !configuration.enabled
        let menu = NSMenu()
        let toggle = NSMenuItem(title: configuration.enabled ? "暂停键位助手" : "启用键位助手",
                                action: #selector(toggleEnabled), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        let settings = NSMenuItem(title: "键位设置…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        let launch = NSMenuItem(title: "打开明日方舟", action: #selector(openGame), keyEquivalent: "")
        launch.target = self
        menu.addItem(launch)
        if !blockedKeys.isEmpty {
            let conflict = NSMenuItem(title: "键位被占用：\(blockedKeys.joined(separator: "、"))",
                                      action: nil, keyEquivalent: "")
            menu.addItem(conflict)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出键位助手", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        status.menu = menu
    }

    @objc private func toggleEnabled() { configuration.enabled.toggle() }

    @objc func openGame() {
        NSWorkspace.shared.openApplication(at: gameURL, configuration: .init())
    }

    @objc func openSettings() {
        refreshPermissions()
        if window == nil {
            let controller = NSHostingController(rootView: SettingsView(model: self, editor: pointEditor))
            let settings = NSWindow(contentViewController: controller)
            settings.title = "明日方舟键位助手"
            settings.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            settings.setContentSize(NSSize(width: 850, height: 600))
            settings.minSize = NSSize(width: 750, height: 520)
            settings.isReleasedWhenClosed = false
            settings.center()
            window = settings
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            refreshPermissions()
            if SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch {
            message = "登录项设置失败。\(error.localizedDescription)"
        }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        NSWorkspace.shared.open(URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func requestScreen() {
        _ = CGRequestScreenCaptureAccess()
        NSWorkspace.shared.open(URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    func updatePreview() {
        refreshPermissions()
        guard !previewLoading else { return }
        guard screenRecording else { message = "请先开启屏幕录制权限。"; return }
        guard let game = NSRunningApplication.runningApplications(withBundleIdentifier: gameID).first,
              let window = GameWindow.find(pid: game.processIdentifier) else {
            message = "请先打开《明日方舟》并保持窗口未最小化。"
            return
        }
        previewLoading = true
        Task {
            defer { previewLoading = false }
            do {
                preview = try await capture.image(of: window, maxWidth: 1140)
                message = "在预览里单击要绑定的位置。"
            } catch { message = error.localizedDescription }
        }
    }

    private func handle(_ identity: UInt64) {
        guard configuration.enabled, !busy,
              let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == gameID,
              let game = GameWindow.find(pid: front.processIdentifier) else { return }
        guard AXIsProcessTrusted() else {
            logger.info("Accessibility permission missing")
            return
        }
        let binding = configuration.smart.first { $0.key?.identity == identity }
        let custom = configuration.custom.filter { $0.key?.identity == identity && $0.point != nil }
        let defaultPoint = custom.last(where: { $0.scope == .anywhere })?.point
        let needsFrame = binding != nil || custom.contains { $0.scope != .anywhere }
        let activeWindow = activation
        busy = true
        Task {
            defer { busy = false }
            var target = defaultPoint
            var label = "自定义点位"
            if needsFrame && CGPreflightScreenCaptureAccess() {
                do {
                    let frame = try await capture.image(of: game, maxWidth: Detector.frameWidth)
                    let detector = self.detector
                    let result = await Task.detached(priority: .userInitiated) { () -> (CGPoint?, String)? in
                        guard let pixels = Pixels(frame) else { return nil }
                        let battle = BattleView(pixels: pixels, detector: detector)
                        if custom.contains(where: { $0.scope != .anywhere }) {
                            let scope = battle.scope()
                            if let scope, let entry = custom.last(where: { $0.scope == scope }) {
                                return (entry.point, entry.name.isEmpty ? "自定义点位" : entry.name)
                            }
                            if scope == .selected, let entry = custom.last(where: { $0.scope == .battle }) {
                                return (entry.point, entry.name.isEmpty ? "自定义点位" : entry.name)
                            }
                        }
                        if let defaultPoint { return (defaultPoint, "自定义点位") }
                        if let binding { return (battle.point(for: binding.action), binding.action.rawValue) }
                        return nil
                    }.value
                    target = result?.0
                    label = result?.1 ?? label
                } catch {
                    logger.warning("Game window capture failed: \(error.localizedDescription, privacy: .public)")
                    return
                }
            }
            guard let target, (0...1).contains(target.x), (0...1).contains(target.y),
                  activation == activeWindow, configuration.enabled,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == game.pid,
                  GameWindow.find(pid: game.pid) == game else {
                logger.info("No visible target for \(label, privacy: .public)")
                return
            }
            guard await click(game.globalPoint(target), in: game) else { return }
            logger.info("Clicked \(label, privacy: .public) at \(Int(game.globalPoint(target).x)), \(Int(game.globalPoint(target).y))")
        }
    }

    private func click(_ point: CGPoint, in game: GameWindow) async -> Bool {
        guard game.bounds.contains(point),
              !CGEventSource.buttonState(.combinedSessionState, button: .left),
              let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown,
                                 mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp,
                               mouseCursorPosition: point, mouseButton: .left) else { return false }
        let original = CGEvent(source: nil)?.location
        CGWarpMouseCursorPosition(point)
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        down.flags = []
        up.flags = []
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(45))
        up.post(tap: .cghidEventTap)
        if let original, let current = CGEvent(source: nil)?.location,
           hypot(current.x - point.x, current.y - point.y) < 3 {
            CGWarpMouseCursorPosition(original)
            CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                    mouseCursorPosition: original, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        return true
    }

}

@main
enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Assistant()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
