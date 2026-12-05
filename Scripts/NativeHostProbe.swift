// Isolated AppKit host for the actual packaged DiffCodeNative library.
import AppKit

@MainActor
final class ProbeTerminationToken: NSObject {
    private(set) var answers: [Bool] = []
    @objc func resolve(_ approved: NSNumber) { answers.append(approved.boolValue) }
}

@MainActor
final class Host: NSObject, NSApplicationDelegate {
    private var hostWindow: NSWindow?
    private var failures = 0
    private var retainedBundle: Bundle?
    private var module: NSObject?
    private var unexpectedHostQuits = 0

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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Modules must never independently request process termination.
        unexpectedHostQuits += 1
        return .terminateCancel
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

    func rootWindows(_ instance: NSObject) -> [NSWindow] {
        let numbers = Set(diagnostics(instance)["windowNumbers"] as? [Int] ?? [])
        return NSApp.windows.filter { numbers.contains($0.windowNumber) && owns($0, on: instance) }
    }

    func describeWindows(_ instance: NSObject) {
        print("OBSERVED windows: " + NSApp.windows.map {
            "\($0.windowNumber) \(type(of: $0)) visible=\($0.isVisible) key=\($0.isKeyWindow) owned=\(owns($0, on: instance)) title=\($0.title)"
        }.joined(separator: "; "))
    }

    func searchField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField,
           let placeholder = field.placeholderString,
           placeholder.hasPrefix("Go to file") || placeholder.hasPrefix("查找文件") {
            return field
        }
        for child in view.subviews {
            if let result = searchField(in: child) { return result }
        }
        return nil
    }

    func sendKey(_ characters: String, code: UInt16, to window: NSWindow) {
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil,
                                         characters: characters, charactersIgnoringModifiers: characters,
                                         isARepeat: false, keyCode: code) {
            NSApp.sendEvent(event)
        }
    }

    func qualifyBusyQuit(_ instance: NSObject, window: NSWindow) async {
        let pending = NSApplication.TerminateReply.terminateLater.rawValue
        guard instance.responds(to: NSSelectorFromString("prepareQuitProbeFixture")),
              instance.responds(to: NSSelectorFromString("quitProbeState")) else {
            check(false, "explicit debug quit fixture available")
            return
        }
        func state() -> NSDictionary {
            invoke("quitProbeState", on: instance) as? NSDictionary ?? [:]
        }
        func prepare(_ token: ProbeTerminationToken) -> UInt? {
            (instance.perform(NSSelectorFromString("prepareTermination:"), with: token)?.takeUnretainedValue() as? NSNumber)?.uintValue
        }
        func valid() -> Bool {
            (invoke("validateTermination", on: instance) as? NSNumber)?.boolValue == true
        }
        func cancel() { _ = invoke("cancelTermination", on: instance) }
        let started = (invoke("prepareQuitProbeFixture", on: instance) as? NSNumber)?.boolValue == true
        check(started, "real bounded PTY fixture created")
        guard started else { return }
        let busy = await until {
            let snapshot = state()
            return snapshot["busy"] as? Int == 1 &&
                (snapshot["processes"] as? [String] ?? []).contains("sleep")
        }
        print("OBSERVED quit fixture: \(state())")
        check(busy, "foreground fixture job detected by real PTY")
        guard busy else { return }

        let first = ProbeTerminationToken()
        check(prepare(first) == pending && state()["dialog"] as? String == "power" && !valid(),
              "busy terminal defers host quit until its own answer")
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(300))
        sendKey("\u{1b}", code: 53, to: window)
        let dismissed = await until { first.answers == [false] && state()["dialog"] as? String == "" }
        check(dismissed, "Escape resolves actual native confirmation as refusal")
        cancel()
        check(state()["busy"] as? Int == 1, "cancel leaves fixture running")
        guard dismissed, state()["busy"] as? Int == 1 else { return }

        let second = ProbeTerminationToken()
        check(prepare(second) == pending && state()["dialog"] as? String == "power",
              "second attempt still asks about running job")
        try? await Task.sleep(for: .milliseconds(300))
        sendKey("\r", code: 36, to: window)
        let confirmed = await until { second.answers == [true] }
        check(confirmed && valid(), "confirmation resolves host token with valid readiness")
        check(unexpectedHostQuits == 0, "module does not independently request host quit")
        cancel() // Simulate a subsequent participant's veto.
        check(!valid() && state()["busy"] as? Int == 1, "host veto invalidates approval and preserves job")
        let third = ProbeTerminationToken()
        check(prepare(third) == pending && state()["dialog"] as? String == "power",
              "after veto a fresh attempt needs fresh approval")
        cancel()
        let canceled = await until { state()["dialog"] as? String == "" }
        check(canceled && third.answers.isEmpty && !valid(), "host cancellation dismisses only its own pending question")
        guard canceled, state()["busy"] as? Int == 1 else { return }

        let fourth = ProbeTerminationToken()
        check(prepare(fourth) == pending, "new attempt waits for busy-terminal approval")
        try? await Task.sleep(for: .milliseconds(300))
        sendKey("\r", code: 36, to: window)
        let approved = await until { fourth.answers == [true] }
        check(approved && valid(), "fresh approval valid before new unsaved work")
        guard approved else { return }
        let prepared = (invoke("prepareUnsavedQuitProbeFixture", on: instance) as? NSNumber)?.boolValue == true
        check(prepared, "real editor save failure retains unsaved fixture text")
        guard prepared else { return }
        check(!valid(), "new unsaved work invalidates earlier busy-terminal approval")
        cancel()
        let combinedToken = ProbeTerminationToken()
        check(prepare(combinedToken) == pending && state()["dialog"] as? String == "exclamationmark.triangle",
              "unsaved text and active job prevent immediate quit")
        let combined = state()
        print("OBSERVED combined quit fixture: \(combined)")
        let symbols = combined["dialogSymbols"] as? [String] ?? []
        let items = combined["dialogItems"] as? [String] ?? []
        check(symbols.contains("doc.text") && symbols.contains("terminal") &&
              items.contains("Plain.swift") && items.contains("sleep"),
              "one native confirmation explicitly lists both hazards")
        try? await Task.sleep(for: .milliseconds(300))
        sendKey("\u{1b}", code: 53, to: window)
        let combinedDismissed = await until { combinedToken.answers == [false] && state()["dialog"] as? String == "" }
        check(combinedDismissed, "combined quit canceled")
        cancel()
        check(unexpectedHostQuits == 0 && !valid(), "refused attempt has no process authority")
        check(state()["busy"] as? Int == 1 &&
              (state()["unsaved"] as? [String] ?? []).contains("Plain.swift"),
              "cancel preserves running job and retained unsaved edit")
        // The harness owns only this bounded synthetic job. Cleanup is explicit,
        // regardless of assertions; no user's terminal session is involved.
    }

    func run(menu: NSMenu) async {
        do {
            let identity = Bundle.main.bundleIdentifier!
            let suiteName = identity + ".diffcode"
            let suite = UserDefaults(suiteName: suiteName)!
            UserDefaults.standard.set("light", forKey: "appearance")
            suite.set("dark", forKey: "appearance")
            guard CommandLine.arguments.count >= 2 else { throw CocoaError(.fileNoSuchFile) }
            let testQuit = CommandLine.arguments.dropFirst(2).contains("--quit")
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
            let selectors = ["show", "ownsWindow:", "moduleMenu", "prepareTermination:", "validateTermination", "commitTermination", "cancelTermination", "terminate", "diagnostics"]
            guard selectors.allSatisfy({ instance.responds(to: NSSelectorFromString($0)) }) else {
                check(false, "principal implements selector contract")
                exit(1)
            }
            check(true, "principal implements selector contract")
            check(Set(NSApp.windows.map(\.windowNumber)) == originalWindowNumbers, "principal creation does not create windows")
            _ = invoke("show", on: instance)
            // Transient sheets and SwiftUI auxiliary windows can belong to the
            // module too. Assert the actual retained root, not all descendants.
            let rootVisible = await until {
                let roots = self.rootWindows(instance)
                return roots.count == 1 && roots.first?.isVisible == true
            }
            let owned = rootWindows(instance)
            describeWindows(instance)
            check(rootVisible, "native root window opened")
            check(hostWindow.map { !owns($0, on: instance) } == true, "host window excluded from ownership")
            check(NSApp.delegate === self, "host delegate unchanged")
            check(NSApp.mainMenu === menu, "module does not install its own main menu")
            check(NSApp.appearance?.name == .aqua, "host appearance unchanged")
            check(owned.first?.appearance?.name == .darkAqua, "native window uses independent appearance")
            let moduleMenu = invoke("moduleMenu", on: instance) as? NSMenu
            check(moduleMenu?.items.contains(where: { $0.identifier?.rawValue == "native.windows" }) == true, "native window menu role")
            check(moduleMenu?.items.contains(where: { $0.title == "File" || $0.title == "文件" }) == true, "native File menu supplied")
            let initialDiagnostics = diagnostics(instance)
            check(initialDiagnostics["preferences"] as? String == suiteName, "host-derived separate preferences domain")
            _ = invoke("show", on: instance)
            check(rootWindows(instance).map(\.windowNumber) == owned.map(\.windowNumber), "show reuses the owned root window")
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
            // Verify the exact Go to File control is mounted and has focus.
            // An arbitrary NSTextView can be a different field's field editor.
            let searchFocused = await until {
                guard let field = self.searchField(in: nativeWindow.contentView),
                      let editor = field.currentEditor() else { return false }
                return self.diagnostics(instance)["popup"] as? String == "quickOpen" &&
                    nativeWindow.firstResponder === editor
            }
            check(searchFocused, "actual Go to File field focused automatically")
            if let field = searchField(in: nativeWindow.contentView) {
                if !searchFocused { _ = nativeWindow.makeFirstResponder(field) }
                let editorReady = await until {
                    guard let editor = field.currentEditor() else { return false }
                    return nativeWindow.firstResponder === editor && nativeWindow.isKeyWindow
                }
                if editorReady {
                    field.currentEditor()?.selectAll(nil)
                    // Real individual keyboard events through AppKit, not direct
                    // programmatic mutation of a shared NSTextView field editor.
                    for (character, code) in [("p", UInt16(35)), ("l", 37), ("a", 0), ("i", 34), ("n", 45)] {
                        sendKey(character, code: code, to: nativeWindow)
                        try? await Task.sleep(for: .milliseconds(60))
                    }
                }
            }
            let found = await until {
                let state = self.diagnostics(instance)
                return state["quickQuery"] as? String == "plain" &&
                    (state["quickFiles"] as? [String] ?? []).first == "Plain.swift"
            }
            let searchState = diagnostics(instance)
            print("OBSERVED search query=\(searchState["quickQuery"] ?? "?") results=\(searchState["quickFiles"] ?? []) field=\(searchField(in: nativeWindow.contentView)?.stringValue ?? "<missing>")")
            check(found, "search finds unchanged tracked source")
            if found { sendKey("\r", code: 36, to: nativeWindow) }
            let plain = await until {
                let state = self.diagnostics(instance)
                return state["viewerPath"] as? String == "Plain.swift" &&
                    state["viewerLoaded"] as? Bool == true &&
                    state["viewerPlainFile"] as? Bool == true
            }
            check(plain, "unchanged source opened as plain file by native search")
            // Independently test stale-menu isolation even if the search failed
            // and left a popup open. Do not assume popup was previously empty.
            hostWindow?.makeKeyAndOrderFront(nil)
            let hostFocused = await until { NSApp.keyWindow === self.hostWindow }
            check(hostFocused, "host window is actually key before stale menu test")
            let beforePopup = diagnostics(instance)["popup"] as? String
            let beforeAppearance = nativeWindow.appearance?.name
            _ = sendMenu("nav.file", in: nativeMenu)
            _ = sendMenu("view.theme", in: nativeMenu)
            check(hostFocused && diagnostics(instance)["popup"] as? String == beforePopup &&
                  nativeWindow.appearance?.name == beforeAppearance,
                  "native commands do not change module state on host focus")
            NSApp.mainMenu = menu
            nativeWindow.makeKeyAndOrderFront(nil)
            let idleToken = ProbeTerminationToken()
            let reply = instance.perform(NSSelectorFromString("prepareTermination:"), with: idleToken)?.takeUnretainedValue() as? NSNumber
            check(reply?.uintValue == NSApplication.TerminateReply.terminateNow.rawValue &&
                  (invoke("validateTermination", on: instance) as? NSNumber)?.boolValue == true &&
                  idleToken.answers.isEmpty, "idle native module prepares and validates immediately")
            check(!instance.responds(to: NSSelectorFromString("terminationReply")), "legacy process-quit selector removed")
            _ = invoke("cancelTermination", on: instance)
            if testQuit {
                NSApp.mainMenu = nativeMenu
                await qualifyBusyQuit(instance, window: nativeWindow)
                NSApp.mainMenu = menu
            } else {
                check(!instance.responds(to: NSSelectorFromString("prepareQuitProbeFixture")), "normal library excludes debug fixture selector")
                let finalToken = ProbeTerminationToken()
                let finalReply = instance.perform(NSSelectorFromString("prepareTermination:"), with: finalToken)?.takeUnretainedValue() as? NSNumber
                check(finalReply?.uintValue == NSApplication.TerminateReply.terminateNow.rawValue &&
                      (invoke("validateTermination", on: instance) as? NSNumber)?.boolValue == true,
                      "ordinary module ready for final commit")
                _ = invoke("commitTermination", on: instance)
            }
            _ = invoke("terminate", on: instance)
            if testQuit {
                let final = invoke("quitProbeState", on: instance) as? NSDictionary
                check(final?["live"] as? Int == 0, "native cleanup ends synthetic terminal")
            }
            check(UserDefaults.standard.string(forKey: "appearance") == "light", "host preference unchanged after module save")
            check(suite.persistentDomain(forName: suiteName)?["appearance"] as? String == "dark", "native preference saved independently")
            check(hostWindow?.isVisible == true, "host window survives native cleanup")
        } catch {
            if let module { _ = invoke("terminate", on: module) }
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
