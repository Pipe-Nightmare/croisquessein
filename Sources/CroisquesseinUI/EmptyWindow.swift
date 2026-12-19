import CroisquesseinKit
import Foundation
import SwiftUI

/// The names the app's scenes use. The app target reads them from here so the
/// window and the menu bar item are both titled from `AppIdentity.name`, and tests can check it.
public enum AppScenes {
    /// The main window's title.
    public static var windowTitle: String { AppIdentity.name }
    /// The menu bar item's title, which is also its accessibility label.
    public static var menuBarTitle: String { AppIdentity.name }
    /// The main window group's identifier.
    public static let mainWindowID = "main"
}

/// What the window shows, centred in the detail, while a destination has nothing true to draw
/// (S-174). Each state says what is happening and offers only its own remedy: a service that has
/// not answered is never reported as a missing work source, and a missing work source is only
/// claimed once the service has answered that no queue command is set.
public struct EmptyWindow: View {
    /// Why there is nothing to draw.
    public enum State: Equatable, Sendable {
        /// The service has not answered yet and has not failed: progress only.
        case connecting
        /// The service has never answered, and the last request failed for `reason`: Retry.
        case serviceFailed(String)
        /// The service answered that no queue command is set: Connect a project.
        case noSource
        /// A queue command is set and its first read has not finished: progress only.
        case readingSource

        /// Whether the state is a wait with nothing to do but watch it.
        public var isProgress: Bool { self == .connecting || self == .readingSource }
    }

    let state: State
    @Environment(\.drawsForCapture) private var drawsForCapture
    /// Whether a Retry is in flight: the button gives way to progress until the service answers.
    var retrying = false
    var retry: (() -> Void)?
    var connect: (() -> Void)?

    public init(state: State, retrying: Bool = false, retry: (() -> Void)? = nil, connect: (() -> Void)? = nil) {
        self.state = state
        self.retrying = retrying
        self.retry = retry
        self.connect = connect
    }

    /// Strings in the `App` table, `Resources/App.xcstrings`.
    public enum Strings {
        public static let table = "App"
        public static let noWorkSourceKey = "empty.noWorkSource"
        /// "No work source set yet", looked up in this package's bundle, never the app's.
        public static func noWorkSource() -> String {
            noWorkSource(bundle: .module)
        }
        /// The same string from `bundle`, so a test can pick one localisation's folder.
        public static func noWorkSource(bundle: Bundle) -> String {
            bundle.localizedString(forKey: noWorkSourceKey, value: nil, table: table)
        }
    }

    public var body: some View {
        VStack(spacing: 14) {
            mark
                .frame(height: 40)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(PolishShellStrings.title(state))
                    .typeStyle(.title)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(PolishShellStrings.detail(state))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                if case .serviceFailed(let reason) = state {
                    // The service's own words, as the menu gives them.
                    Text(verbatim: reason)
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                        .textSelection(.enabled)
                }
            }
            .multilineTextAlignment(.center)
            action
        }
        .frame(maxWidth: 440)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.ground)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var mark: some View {
        switch state {
        case .connecting, .readingSource:
            if drawsForCapture {
                // ImageRenderer draws AppKit's spinner as a placeholder; a capture shows its glyph.
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(StatusRole.running.role)
            } else {
                ProgressView().controlSize(.regular)
            }
        case .serviceFailed:
            Image(systemName: StatusRole.failed.symbol)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(StatusRole.failed.role)
        case .noSource:
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Color.accentColor)
        }
    }

    @ViewBuilder private var action: some View {
        switch state {
        case .connecting, .readingSource:
            EmptyView()
        case .serviceFailed:
            RetryButton(retrying: retrying, prominent: true) { retry?() }
                .padding(.top, 4)
        case .noSource:
            Button { connect?() } label: {
                Label(PolishShellStrings.text("shell.connect"), systemImage: "link")
            }
            .buttonStyle(ShellActionStyle(prominent: true))
            .accessibilityHint(PolishShellStrings.text("shell.connect.hint"))
            .padding(.top, 4)
        }
    }
}

/// Retry, for a service that did not answer (S-174): it asks once more and changes nothing else.
/// While the request is in flight it shows progress in its place and cannot be pressed again.
struct RetryButton: View {
    let retrying: Bool
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if retrying {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
                Text(PolishShellStrings.text(retrying ? "shell.retrying" : "shell.retry"))
            }
        }
        .buttonStyle(ShellActionStyle(prominent: prominent))
        .disabled(retrying)
        .accessibilityHint(PolishShellStrings.text("shell.retry.hint"))
    }
}

/// The shell's buttons: the accent fill for the one remedy, a quiet outline beside a status line.
/// At least 28 points high, and its words wrap rather than clip in a longer language.
private struct ShellActionStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typeStyle(.body)
            .fontWeight(.semibold)
            .multilineTextAlignment(.center)
            .foregroundStyle(prominent ? AnyShapeStyle(Color.white) : AnyShapeStyle(Palette.textPrimary))
            .padding(.horizontal, prominent ? 16 : 10)
            .padding(.vertical, prominent ? 7 : 4)
            .frame(minHeight: 28)
            .background {
                let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
                if prominent {
                    shape.fill(Color.accentColor)
                } else {
                    shape.strokeBorder(Color(nsColor: .separatorColor))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.6)
    }
}

/// Strings in the `PolishShell` table, `Resources/PolishShell.xcstrings` (S-174): the window's
/// launch and recovery states and their remedies.
public enum PolishShellStrings {
    public static let table = "PolishShell"
    public static let keys = [
        "shell.connecting.title", "shell.connecting.detail", "shell.service.title", "shell.service.detail",
        "shell.noSource.title", "shell.noSource.detail", "shell.reading.title", "shell.reading.detail",
        "shell.retry", "shell.retrying", "shell.retry.hint", "shell.connect", "shell.connect.hint",
    ]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    static func key(_ state: EmptyWindow.State) -> String {
        switch state {
        case .connecting: "shell.connecting"
        case .serviceFailed: "shell.service"
        case .noSource: "shell.noSource"
        case .readingSource: "shell.reading"
        }
    }

    /// The state's heading: "Connecting to the background service…".
    public static func title(_ state: EmptyWindow.State, bundle: Bundle? = nil) -> String {
        text(key(state) + ".title", bundle: bundle)
    }

    /// The line under it: what happens next, or what the remedy does.
    public static func detail(_ state: EmptyWindow.State, bundle: Bundle? = nil) -> String {
        text(key(state) + ".detail", bundle: bundle)
    }
}
