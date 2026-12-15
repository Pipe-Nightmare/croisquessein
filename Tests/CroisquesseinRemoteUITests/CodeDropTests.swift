import CroisquesseinRemote
import Foundation
import Testing
@testable import CroisquesseinRemoteUI

/// H-03: a client enrolls from a code file dropped beside it, with nobody at the device, exactly as from a
/// pasted code, and the file is read at most once.
@Suite @MainActor struct CodeDropTests {
    private let folder: URL
    private let drop: CodeDrop

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-drop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        drop = CodeDrop(file: folder.appendingPathComponent(CodeDrop.fileName), requirePrivate: true)
    }

    private func place(_ text: String, mode: Int = 0o600) throws {
        try Data(text.utf8).write(to: drop.file)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: drop.file.path)
    }

    private func code(_ ip: String = "127.0.0.1") throws -> String {
        try Enrollment(address: StudioAddress(ip: ip, port: 7482), pin: Data(repeating: 1, count: 32), client: UUID(),
                       secret: Data(repeating: 2, count: 32)).code()
    }

    private var exists: Bool { FileManager.default.fileExists(atPath: drop.file.path) }
    private var result: String? { try? String(contentsOf: drop.result, encoding: .utf8) }

    private struct Client: StudioConnecting {
        var failure: RemoteFailure?
        func connect(_ enrollment: Enrollment) throws -> StudioIdentity {
            if let failure { throw failure }
            return StudioIdentity(version: 1, name: "Studio")
        }
    }

    @Test func takesAPrivateCodeOnceAndRemovesIt() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(drop.take() == .none)
        let value = try code()
        try place(value + "\n")
        #expect(drop.take() == .code(value))
        #expect(!exists)
        #expect(drop.take() == .none)
        #expect(!String(describing: CodeDrop.Taken.code(value)).contains(value))
    }

    @Test func refusesAndRemovesAFileOthersCouldRead() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try place(try code(), mode: 0o644)
        #expect(drop.take() == .refused)
        #expect(!exists)
        // Inside an iOS app container the operating system keeps it private instead.
        try place(try code(), mode: 0o644)
        let container = CodeDrop(file: drop.file, requirePrivate: false)
        if case .code = container.take() {} else { Issue.record("an app-container drop was refused") }
    }

    @Test func refusesALinkWithoutTouchingItsTargetAndAnOversizedOrEmptyFile() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("elsewhere")
        try Data(try code().utf8).write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        try FileManager.default.createSymbolicLink(at: drop.file, withDestinationURL: target)
        #expect(drop.take() == .refused)
        #expect(!exists && FileManager.default.fileExists(atPath: target.path))
        try place(String(repeating: "A", count: CodeDrop.largest + 1))
        #expect(drop.take() == .refused)
        #expect(!exists)
        try place(" \n")
        #expect(drop.take() == .refused)
        #expect(!exists)
    }

    @Test func aDroppedCodeEnrollsAsAPastedOneAndReplacesTheSavedEnrollment() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = MemoryStorage()
        let mode = RemoteMode(storage: storage, client: Client())
        let first = try code("127.0.0.2")
        await mode.connect(code: first)
        let saved = try #require(storage.read())
        let value = try code()
        try place(value)
        await mode.restore(from: drop)
        #expect(mode.status == .connected && mode.host == "Studio")
        #expect(!exists)
        #expect(result == "connected Studio\n")
        let stored = try JSONDecoder().decode(Enrollment.self, from: try #require(storage.read()))
        #expect(stored.client == (try Enrollment(code: value)).client)
        #expect(stored.client != (try JSONDecoder().decode(Enrollment.self, from: saved)).client)
        // Nothing dropped: the saved enrollment restores.
        await mode.restore(from: drop)
        #expect(mode.status == .connected)
    }

    @Test func aDroppedCodeTheStudioRefusesSavesNothing() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = MemoryStorage()
        let refusing = RemoteMode(storage: storage, client: Client(failure: .refused))
        try place(try code())
        await refusing.restore(from: drop)
        #expect(refusing.status == .refused && storage.read() == nil && !exists)
        #expect(result == "refused\n")
        let mode = RemoteMode(storage: storage, client: Client())
        try place("not a code")
        await mode.restore(from: drop)
        #expect(mode.status == .refused && storage.read() == nil && !exists)
    }

    @Test func aRefusedFileLeavesTheSavedEnrollmentInUse() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = MemoryStorage()
        let mode = RemoteMode(storage: storage, client: Client())
        await mode.connect(code: try code())
        let saved = storage.read()
        try place(try code("127.0.0.2"), mode: 0o640)
        await mode.restore(from: drop)
        #expect(mode.status == .connected && storage.read() == saved && !exists)
        #expect(result == "refused-file\n")
    }
}
