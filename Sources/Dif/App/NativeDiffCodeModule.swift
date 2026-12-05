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

    @objc public func prepareTermination(_ completion: NSObject) -> NSNumber {
        guard let owner else { return NSNumber(value: NSApplication.TerminateReply.terminateNow.rawValue) }
        let reply = owner.prepareHostedTermination { approved in
            completion.perform(NSSelectorFromString("resolve:"), with: NSNumber(value: approved))
        }
        return NSNumber(value: reply.rawValue)
    }

    @objc public func validateTermination() -> NSNumber {
        NSNumber(value: owner?.validateHostedTermination() ?? true)
    }

    @objc public func commitTermination() {}

    @objc public func cancelTermination() {
        owner?.cancelHostedTermination()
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
