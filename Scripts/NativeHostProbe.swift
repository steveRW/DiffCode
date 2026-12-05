// Isolated AppKit host for the actual packaged DiffCodeNative library.
import AppKit

@MainActor
final class Host: NSObject, NSApplicationDelegate {
    private var hostWindow: NSWindow?
    private var failures = 0
    private var retainedBundle: Bundle?
    private var module: NSObject?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 240),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Independent AppKit Host"
        window.isReleasedWhenClosed = false
        hostWindow = window
        window.makeKeyAndOrderFront(nil)
        let menu = NSMenu()
        let top = NSMenuItem(title: "Host", action: nil, keyEquivalent: "")
        top.submenu = NSMenu(title: "Host")
        menu.addItem(top)
        NSApp.mainMenu = menu
        NSApp.appearance = NSAppearance(named: .aqua)
        NSApp.activate()
        Task { @MainActor in await run(menu: menu) }
    }

    func check(_ condition: Bool, _ label: String) {
        print("\(condition ? "PASS" : "FAIL") \(label)")
        if !condition { failures += 1 }
    }

    func invoke(_ selector: String, on instance: NSObject) -> AnyObject? {
        instance.perform(NSSelectorFromString(selector))?.takeUnretainedValue()
    }

    func owns(_ window: NSWindow, on instance: NSObject) -> Bool {
        (instance.perform(NSSelectorFromString("ownsWindow:"), with: window)?.takeUnretainedValue() as? NSNumber)?.boolValue ?? false
    }

    func until(_ predicate: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return predicate()
    }

    func diagnostics(_ instance: NSObject) -> NSDictionary {
        invoke("diagnostics", on: instance) as? NSDictionary ?? [:]
    }

    func sendMenu(_ id: String, in menu: NSMenu) -> Bool {
        for item in menu.items {
            if item.identifier?.rawValue == id, let action = item.action {
                return NSApp.sendAction(action, to: item.target, from: item)
            }
            if let submenu = item.submenu, sendMenu(id, in: submenu) { return true }
        }
        return false
    }

    func run(menu: NSMenu) async {
        do {
            let identity = Bundle.main.bundleIdentifier!
            let suiteName = identity + ".diffcode"
            let suite = UserDefaults(suiteName: suiteName)!
            UserDefaults.standard.set("light", forKey: "appearance")
            suite.set("dark", forKey: "appearance")
            guard CommandLine.arguments.count == 2 else { throw CocoaError(.fileNoSuchFile) }
            let fixture = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
            suite.set([fixture.path], forKey: "projects")
            suite.set(fixture.path, forKey: "selectedProject")
            suite.set(false, forKey: "terminalVisible")
            let originalWindowNumbers = Set(NSApp.windows.map(\.windowNumber))
            let url = Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns/DiffCodeNative.bundle")
            guard let bundle = Bundle(url: url) else { throw CocoaError(.fileNoSuchFile) }
            check(!bundle.isLoaded, "library initially unloaded")
            try bundle.loadAndReturnError()
            retainedBundle = bundle
            guard let type = bundle.principalClass as? NSObject.Type else { throw CocoaError(.fileReadCorruptFile) }
            let instance = type.init()
            module = instance
            let selectors = ["show", "ownsWindow:", "moduleMenu", "terminationReply", "terminate", "diagnostics", "cancelTermination"]
            guard selectors.allSatisfy({ instance.responds(to: NSSelectorFromString($0)) }) else {
                check(false, "principal implements selector contract")
                exit(1)
            }
            check(true, "principal implements selector contract")
            check(Set(NSApp.windows.map(\.windowNumber)) == originalWindowNumbers, "principal creation does not create windows")
            _ = invoke("show", on: instance)
            try? await Task.sleep(for: .milliseconds(500))
            let owned = NSApp.windows.filter { owns($0, on: instance) }
            check(owned.count == 1 && owned.first?.isVisible == true, "native window opened")
            check(hostWindow.map { !owns($0, on: instance) } == true, "host window excluded from ownership")
            check(NSApp.delegate === self, "host delegate unchanged")
            check(NSApp.mainMenu === menu, "module does not install its own main menu")
            check(NSApp.appearance?.name == .aqua, "host appearance unchanged")
            check(owned.first?.appearance?.name == .darkAqua, "native window uses independent appearance")
            let moduleMenu = invoke("moduleMenu", on: instance) as? NSMenu
            check(moduleMenu?.items.contains(where: { $0.identifier?.rawValue == "native.windows" }) == true, "native window menu role")
            check(moduleMenu?.items.contains(where: { $0.title == "File" || $0.title == "文件" }) == true, "native File menu supplied")
            let diagnostics = invoke("diagnostics", on: instance) as? NSDictionary
            check(diagnostics?["preferences"] as? String == suiteName, "host-derived separate preferences domain")
            _ = invoke("show", on: instance)
            check(NSApp.windows.filter { owns($0, on: instance) }.map(\.windowNumber) == owned.map(\.windowNumber), "show reuses the owned window")
            let loaded = await until {
                let state = self.diagnostics(instance)
                return state["projectLoaded"] as? Bool == true &&
                    state["viewerLoaded"] as? Bool == true
            }
            check(loaded, "restored project and viewer finished loading")
            let state = diagnostics(instance)
            check(state["selectedProject"] as? String == fixture.path, "restored selected Git project")
            check(state["projectError"] as? String == "", "Git status succeeded")
            check(state["changedPaths"] as? [String] == ["Changed.swift"], "actual modified file detected")
            check(state["viewerPath"] as? String == "Changed.swift" &&
                  state["viewerPlainFile"] as? Bool == false &&
                  (state["viewerHunks"] as? Int ?? 0) > 0, "actual changed source opened as diff")
            guard let nativeMenu = moduleMenu, let nativeWindow = owned.first else {
                throw CocoaError(.fileReadCorruptFile)
            }
            NSApp.mainMenu = nativeMenu
            nativeWindow.makeKeyAndOrderFront(nil)
            check(sendMenu("view.theme", in: nativeMenu), "native theme command dispatched")
            check(nativeWindow.appearance?.name == .aqua && NSApp.appearance?.name == .aqua,
                  "theme command follows owned window, not host appearance")
            check(sendMenu("view.theme", in: nativeMenu), "native theme command dispatched again")
            check(nativeWindow.appearance?.name == .darkAqua, "native theme restored")
            check(sendMenu("nav.file", in: nativeMenu), "native Go to File command dispatched")
            let searchFocused = await until {
                self.diagnostics(instance)["popup"] as? String == "quickOpen" &&
                nativeWindow.firstResponder is NSTextView
            }
            check(searchFocused, "file search field focused")
            if searchFocused, let editor = nativeWindow.firstResponder as? NSTextView {
                editor.selectAll(nil)
                editor.insertText("Plain.swift", replacementRange: editor.selectedRange())
                let found = await until {
                    let state = self.diagnostics(instance)
                    return state["quickQuery"] as? String == "Plain.swift" &&
                        (state["quickFiles"] as? [String] ?? []).first == "Plain.swift"
                }
                check(found, "search finds unchanged tracked source")
                if found, let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: nativeWindow.windowNumber, context: nil,
                                                       characters: "\r", charactersIgnoringModifiers: "\r",
                                                       isARepeat: false, keyCode: 36) {
                    NSApp.sendEvent(event)
                }
                let plain = await until {
                    let state = self.diagnostics(instance)
                    return state["viewerPath"] as? String == "Plain.swift" &&
                        state["viewerLoaded"] as? Bool == true &&
                        state["viewerPlainFile"] as? Bool == true
                }
                check(plain, "unchanged source opened as plain file by native search")
            }
            // A stale native menu must not dispatch project commands while a host window is focused.
            hostWindow?.makeKeyAndOrderFront(nil)
            _ = sendMenu("nav.file", in: nativeMenu)
            check(diagnostics(instance)["popup"] as? String == "", "native command ignored on host window")
            NSApp.mainMenu = menu
            nativeWindow.makeKeyAndOrderFront(nil)
            let reply = invoke("terminationReply", on: instance) as? NSNumber
            check(reply?.uintValue == NSApplication.TerminateReply.terminateNow.rawValue, "idle native module permits quit")
            _ = invoke("terminate", on: instance)
            check(UserDefaults.standard.string(forKey: "appearance") == "light", "host preference unchanged after module save")
            check(suite.persistentDomain(forName: suiteName)?["appearance"] as? String == "dark", "native preference saved independently")
            check(hostWindow?.isVisible == true, "host window survives native cleanup")
        } catch {
            print("FAIL: \(error)")
            failures += 1
        }
        print("RESULT: \(failures == 0 ? "PASS" : "FAIL") (\(failures) failures)")
        exit(failures == 0 ? 0 : 1)
    }
}

@main
struct Runner {
    @MainActor static func main() {
        setbuf(stdout, nil)
        let host = Host()
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.delegate = host
        withExtendedLifetime(host) { app.run() }
    }
}
