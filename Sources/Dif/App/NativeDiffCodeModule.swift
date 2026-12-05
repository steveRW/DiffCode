import AppKit

/// The same Objective-C entry contract used by native AppKit module hosts.
/// Not registered in any production host until isolated native qualification.
@MainActor
@objc(NativeDiffCodeModule)
public final class NativeDiffCodeModule: NSObject {
    private var owner: AppDelegate?
    private var menu: NSMenu?

    @objc public func show() {
        if let owner {
            owner.showMainWindow()
        } else {
            let created = AppEnvironment.makeHostedOwner()
            owner = created
            menu = created.startHosted()
        }
    }

    @objc public func ownsWindow(_ window: NSWindow) -> NSNumber {
        NSNumber(value: owner?.ownsWindow(window) ?? false)
    }

    @objc public func moduleMenu() -> NSMenu? { menu }

    @objc public func terminationReply() -> NSNumber {
        NSNumber(value: (owner?.applicationShouldTerminate(NSApp) ?? .terminateNow).rawValue)
    }

    @objc public func cancelTermination() {
        owner?.quitConfirmed = false
        owner?.relaunchAfterQuit = false
    }

    @objc public func terminate() {
        owner?.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApp))
    }

    @objc public func diagnostics() -> NSDictionary {
        var result: [String: Any] = ["initialized": owner != nil,
         "preferences": AppEnvironment.preferencesDomain,
         "windows": owner?.ownedWindows.count ?? 0,
         "windowNumbers": owner?.ownedWindows.map(\.windowNumber) ?? []]
        if let owner { result.merge(owner.hostedProjectDiagnostics) { existing, _ in existing } }
        return result as NSDictionary
    }
}
