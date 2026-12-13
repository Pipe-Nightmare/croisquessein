import CroisquesseinKit
import CroisquesseinRemote
import SwiftUI

private struct ModeChoice: View {
    @AppStorage(MacMode.key) var remote = false
    var preview: Bool? = nil
    var body: some View {
        if let preview {
            Label(RemoteText.remoteNext.text(), systemImage: preview ? "checkmark.square.fill" : "square")
        } else {
            Toggle(RemoteText.remoteNext.text(), isOn: $remote)
                .accessibilityHint(RemoteText.localNext.text())
        }
    }
}

public struct RemoteScene: View {
    @State private var model: RemoteMode
    @State private var code = ""
    private let preview: Bool
    public init() {
        preview = false
        _model = State(initialValue: RemoteMode())
    }

    init(model: RemoteMode) {
        preview = true
        _model = State(initialValue: model)
    }

    public var body: some View {
        VStack(spacing: 24) {
            Label(RemoteText.remote.text(), systemImage: "network")
                .font(.headline).foregroundStyle(Palette.textSecondary)
            VStack(spacing: 18) {
                Image(systemName: symbol).font(.system(size: 44, weight: .medium))
                    .foregroundStyle(model.status == .connected ? Palette.tier1 : Palette.tier3)
                    .accessibilityHidden(true)
                Text(model.status.text()).font(.title2.bold())
                    .accessibilityLabel(RemoteText.status.text() + " · " + model.status.text())
                if let host = model.host, let updated = model.updated {
                    Text(verbatim: host).font(.largeTitle.bold())
                    Text(RemoteText.update.text() + " · " + updated.formatted())
                        .foregroundStyle(Palette.textSecondary)
                }
                Divider()
                if preview {
                    FieldCaption(text: RemoteText.code.text())
                } else {
                    SecureField(RemoteText.code.text(), text: $code)
                        .textFieldStyle(.roundedBorder)
                }
                Button(RemoteText.connect.text()) {
                    let value = code
                    code = ""
                    Task { await model.connect(code: value) }
                }
                .disabled(model.status == .connecting)
                .buttonStyle(ConnectionButton())
                .keyboardShortcut(.defaultAction)
            }
            .multilineTextAlignment(.center)
            .padding(28).frame(width: 420)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 22))
            ModeChoice(preview: preview ? true : nil)
        }
        .padding(30).frame(minWidth: 520, maxWidth: .infinity, minHeight: 530, maxHeight: .infinity)
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .task {
            guard !preview else { return }
            #if DEBUG
            // An isolated walkthrough supplies a single enrollment through a pipe.
            if ServiceIdentity.label() != ServiceIdentity.label,
               UserDefaults.standard.bool(forKey: "CroisquesseinRemoteFixture") {
                model = RemoteMode(storage: MemoryStorage())
                let input = await Task.detached { readLine() }.value
                await model.connect(code: input ?? "")
                let summary = "Fixture connection " + model.status.rawValue + " " + (model.host ?? "—") + "\n"
                FileHandle.standardOutput.write(Data(summary.utf8))
                return
            }
            #endif
            await model.connect(code: "")
        }
    }

    private var symbol: String {
        switch model.status {
        case .connected: "checkmark.shield.fill"
        case .idle, .connecting: "desktopcomputer"
        default: "exclamationmark.shield.fill"
        }
    }
}

/// Local settings only. An enrollment is handed out once, not read back from the host.
public struct RemoteSettings: View {
    @State private var showing = false
    public init() {}
    public var body: some View {
        Button(RemoteText.title.text()) { showing = true }
            .padding(8)
            .sheet(isPresented: $showing) { HostPanel() }
    }
}

struct HostPanel: View {
    var preview = false
    @Environment(\.dismiss) private var dismiss
    @State private var ip = ""
    @State private var port = "7482"
    @State private var name = ""
    @State private var state: StudioStatus?
    @State private var error = false
    @State private var busy = false
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(RemoteText.title.text(), systemImage: "network").font(.title.bold())
            ModeChoice(preview: preview ? false : nil)
            Divider()
            HStack {
                Text(RemoteText.host.text()).font(.headline)
                Spacer()
                Text(status.text())
                Button(RemoteText.reload.text()) { perform(.status) }
            }
            if let address = state?.address {
                HStack {
                    Text(verbatim: "\(state?.name ?? "") · \(address.ip):\(address.port)")
                    Spacer()
                    Button(RemoteText.disable.text()) { perform(.disable) }
                }
                HStack {
                    Button(RemoteText.enroll.text()) { perform(.enroll) }
                        .disabled(state?.ready != true)
                    if let invitation = state?.invitation {
                        Button((copied ? RemoteText.copied : .copy).text()) {
                            guard let code = try? invitation.code() else { return }
                            let board = NSPasteboard.general
                            board.clearContents()
                            board.setString(code, forType: .string)
                            board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
                            copied = true
                        }
                        Text(verbatim: String(invitation.client.uuidString.prefix(8))).monospaced()
                    }
                }
                ScrollView {
                    ForEach(state?.clients ?? [], id: \.self) { client in
                        HStack {
                            Text(verbatim: client.uuidString).monospaced()
                            Spacer()
                            Button(RemoteText.revoke.text(), role: .destructive) { perform(.revoke(client)) }
                        }
                    }
                }.frame(height: 105)
            } else {
                if preview {
                    FieldCaption(text: RemoteText.name.text())
                    FieldCaption(text: RemoteText.address.text())
                    FieldCaption(text: port)
                } else {
                    TextField(RemoteText.name.text(), text: $name)
                    TextField(RemoteText.address.text(), text: $ip)
                    TextField(RemoteText.port.text(), text: $port)
                }
                Button(RemoteText.enable.text()) { perform(.enable(.init(ip: ip, port: UInt16(port) ?? 0), name)) }
                    .disabled(name.isEmpty || ip.isEmpty)
            }
            Button(RemoteText.close.text()) { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .buttonStyle(ConnectionButton())
        .disabled(busy)
        .padding(28).frame(width: 520)
        .frame(maxWidth: preview ? .infinity : nil, maxHeight: preview ? .infinity : nil)
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .onAppear { if !preview { perform(.status) } }
    }

    private var status: RemoteText {
        if error { return .unavailable }
        if state?.ready == true { return .enabled }
        return state?.address == nil ? .disabled : .pending
    }

    private func perform(_ action: StudioAdmin) {
        busy = true
        copied = false
        Task {
            defer { busy = false }
            do {
                state = try await action.submit()
                if case .enable = action {
                    try await Task.sleep(for: .milliseconds(250))
                    state = try await StudioAdmin.status.submit()
                }
                error = false
            } catch { self.error = true }
        }
    }
}

/// ImageRenderer cannot draw AppKit-backed input controls.
private struct FieldCaption: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(Palette.textSecondary)
            .padding(6).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct ConnectionButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).padding(.horizontal, 15).padding(.vertical, 8)
            .foregroundStyle(Palette.textPrimary)
            .background(Palette.raised, in: Capsule())
            .overlay(Capsule().stroke(Palette.tier2))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}
