#if DEBUG && DIF_NATIVE_QUIT_PROBE
import AppKit

// This file compiles only in the explicit, separate debug qualification build.
// The sole fixture command is fixed and bounded; no arbitrary command or path
// is accepted. Normal DiffCodeNative builds do not expose these selectors.
extension NativeDiffCodeModule {
    private var quitProbeStore: AppStore? {
        guard Bundle.main.bundleIdentifier?.hasPrefix("com.ep.native.diffcode-probe.") == true,
              AppEnvironment.hosted,
              let store = AppEnvironment.applicationOwner?.mainStoreForTesting,
              let project = store.currentProject,
              project.url.lastPathComponent == "fixture",
              project.url.deletingLastPathComponent().lastPathComponent.hasPrefix("diffcode-host-probe.") else { return nil }
        return store
    }

    @objc public func prepareQuitProbeFixture() -> NSNumber {
        guard let store = quitProbeStore, let project = store.currentProject,
              store.terminals.sessions.isEmpty else { return false as NSNumber }
        // No user's login shell/profile/history. Job control gives sleep its own
        // foreground process group, which exercises the actual PTY busy check.
        let start = TerminalStart(line: "exec /bin/bash --noprofile --norc -imc '/bin/sleep 45; :'",
                                  banner: "Bounded native quit qualification fixture")
        guard let session = store.terminals.open(in: project, start: start, takeFocus: true) else {
            return false as NSNumber
        }
        session.startIfNeeded()
        return true as NSNumber
    }

    @objc public func quitProbeState() -> NSDictionary {
        guard let store = quitProbeStore else { return [:] }
        let busy = store.terminals.busySessions
        busy.forEach { $0.pollForeground() }
        return ["busy": busy.count,
                "processes": busy.map(\.processName),
                "live": store.terminals.sessions.filter { $0.isStarted && !$0.hasEnded }.count,
                "dialog": store.dialog?.symbol ?? ""]
    }
}
#endif
