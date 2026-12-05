# Native hosting preparation

This branch prepares the existing macOS DifKit implementation for an
in-process AppKit host. It does not add a new application feature or replace
the standalone app.

The first stage exposes a dynamic library product (DiffCodeNative), factors
menu construction away from installation, gives the existing Undo/Redo
actions explicit targets, and routes app-owned operations through the
existing retained application owner rather than assuming NSApp.delegate.
Standalone startup still installs its own menu and delegate; neither
standalone executable is removed.

Build both `swift build --product Dif --jobs 4` and
`swift build --product DiffCodeNative --jobs 4`, then run `swift test --jobs 4`.
A linked dylib alone is NOT a qualified native module. No external host should
load/activate it yet. The next stage needs an explicit principal-class
contract, isolated preferences and storage, scoped window appearance and
event monitors, safe quit confirmation/retry, and explicit handling of
standalone system integrations (updater, command-line helper and services,
language restart). Do not install a different process delegate, mutate the
host's global appearance, migrate standalone preferences, or start an
updater in hosted mode. No feature changes, upstream merge, or standalone
installation are intended in this work.

## Stage two: retained owner and isolation

The principal class now implements show, ownsWindow, moduleMenu,
terminationReply, cancelTermination, terminate and diagnostics. It initializes
only on show, retains the original AppDelegate without replacing NSApp.delegate,
returns the original menus for host installation, scopes the local keyboard
monitor and uses a host-derived DiffCode defaults suite and theme directory.
Hosted startup skips standalone argument parsing, updater, legacy migration,
Services registration and debug hooks; appearance is per owned window.
Hosted language preferences take effect on the next host process launch;
standalone restart remains unchanged. The standalone CLI installation control
is not available to a hosted library until host-specific routing is qualified.

Do NOT enable this principal in production yet. Native compilation and an
isolated AppKit integration test are required. In particular: prove no host
preferences/menu/delegate/appearance mutations, qualify native frame restore,
About panel ownership and licenses/resources, terminal theme and inherited
child environment, focus/monitor scoping, and confirm/cancel with busy
terminals/unsaved edits. The host must consult every loaded module before
allowing termination, including when another module defers. No changes to
host lifecycle contracts, no upstream merge, no production registration.

Run `bash Scripts/probe-native-host.sh` on a Mac to build and package the
actual dylib inside a temporary signed AppKit host. The isolated run tests
principal selectors, lazy creation, menu ownership, host exclusion, per-window
appearance, separate defaults, repeated show, idle quit and host survival.
It uses no real project and no installed host. Busy-terminal/unsaved quit,
actual project selection, menu actions, bundled resources and combined native
modules still require separate qualification. No live EP Desktop is involved.

## Real Git project qualification

The bundle probe now restores a throwaway Git repository in its isolated
preferences suite. It verifies Git status and actual diff loading, dispatches
the original theme and Go to File commands through native menu items, enters
an unchanged source filename through the actual field editor, and checks the
plain-file viewer. It also exercises the hosted menu guard when the host
window is focused. The native diagnostics expose read-only current project,
viewer and quick-open state; no test-only write selectors were introduced.
The theme command now resolves the owning window's appearance rather than
the host's appearance in hosted mode. This remains an isolated host test,
not qualification of EP's menu switching or combined termination.

Run `bash Scripts/compare-native-regressions.sh` to compare PTYTests and
ShellPathTests against the exact upstream baseline. A separate local clone
and fresh scratch path protect the current checkout; the temporary baseline
is removed afterward. Compare test names and assertions, not only exit codes.
A matching failure is evidence of a preexisting issue, not a waiver.

## Project-probe follow-up

At 58836ae, the real Git fixture and diff succeeded; 27/31 checks passed.
The selected regression comparison reproduced the same three ShellPath
failures in both pinned upstream and candidate; PTY passed 6/6 in both.
The next probe distinguishes registered root windows from auxiliary owned
windows, waits for the actual search control and its field editor, sends
individual AppKit key events, logs window identities and query/results,
and verifies host key focus and unchanged module state independently of
whether the earlier search succeeded. These are qualification corrections,
not a claim that the previous four failures were only test defects. No
application source behavior changed in this follow-up.

## Active terminal quit qualification

At 05b3683 the real Git/project probe passed 32/32 assertions. The next
separate opt-in debug build (`bash Scripts/probe-native-host.sh --quit`)
adds a bounded real PTY fixture in the temporary Git project, using a
non-profile Bash with job control and a 45-second sleep, not the user's
login shell. It exercises the existing native quit dialog, Escape, Return,
actual NSApplication termination retry, and a simulated second-module veto.
The probe checks that cancellation and veto preserve the running job, that
approval is not reusable on a later request, and that fixture cleanup ends
its session. This is NOT a complete combined host termination test or an
unsaved-editor test. Ordinary builds do not include the fixture selectors;
the opt-in build has a separate scratch path and requires a unique probe
bundle identity and temporary fixture repository. No production catalog or
shared lifecycle change is made here.

The shared EP termination issue is independent: Strata's TransferQueue
currently calls NSApplication.reply(toApplicationShouldTerminate: true)
directly after canceling and awaiting its transfers. If that module is
consulted before others, a deferred result can bypass those later modules.
Any generic coordinator change must be reviewed separately, not patched by
hard-coded module ordering. Another review finding is that the upstream
DiffCode confirmation for unsaved text precedes the active-terminal check;
combined hazards require an explicit test before activation.

## Combined hazards

At ffe85f2 the opt-in native quit probe passed all 43 checks, including
actual busy PTY, cancellation, confirmation, host retry and simulated veto.
The next change collects both unsaved text and active terminals before a
quit confirmation. If both are present, the existing dialog explicitly
lists both and describes both consequences. This is a narrow vendor safety
correction shared by standalone and hosted modes, not an EP host contract
change. The debug fixture edits the real Plain.swift editor session, briefly
moves only the disposable file out of the temporary Git repository, invokes
the ordinary save-failure and unsaved retention paths, restores the fixture
file, opens Changed.swift and checks the combined dialog and cancellation.
It uses the same bounded job and debug-only guards. Native compile/runtime
and full standalone tests are pending. The broader combined module lifecycle
still requires explicit approval and independent qualification.

## Host-owned termination protocol

The old hosted terminationReply entry point is replaced with the generic
prepareTermination:, validateTermination, commitTermination and
cancelTermination selectors. The standalone application retains its quit
and retry path; both use the existing combined hazard question. Hosted
confirmation resolves only a retained per-attempt Objective-C token,
never NSApplication.terminate or reply(toApplicationShouldTerminate:).
Readiness records window identity, retained unsaved snapshot identity,
active editor identity/version and terminal session/foreground group
identity. Any change fails final validation; unknown live PTY foreground
or marked text fails closed. This is a point-in-time check, not a guarantee
against every possible external process transition. A host cancel clears
approval and dismisses only the associated pending dialog. The isolated
probe now exercises the new protocol, later veto, host cancellation and
new unsaved work after an earlier terminal approval, in addition to
previous Git/UI checks. Actual multi-module host validation remains pending.
