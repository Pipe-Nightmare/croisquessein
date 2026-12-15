import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let midway = Repository.fixture("state/handoff-midway.json")
private let failed = Repository.fixture("state/handoff-failed.json")
private let english = Locale(identifier: "en")

private func snapshot(_ url: URL = midway) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: url))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The Sessions table lives with the portable presentation (S-102).
private func sessionsLocalisation(_ locale: String) throws -> Bundle {
    try #require(SessionsStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

/// The opaque pixels that are exactly `color`, as their x positions.
private func columns(_ color: HexColor, in bitmap: CaptureBitmap) -> [Int] {
    var found: [Int] = []
    for i in stride(from: 0, to: bitmap.pixels.count, by: 4)
    where bitmap.pixels[i] == color.red && bitmap.pixels[i + 1] == color.green && bitmap.pixels[i + 2] == color.blue
        && bitmap.pixels[i + 3] == 255 {
        found.append((i / 4) % bitmap.width)
    }
    return found
}

/// How many of the bitmap's pixels are exactly `color`.
private func count(_ color: HexColor, in bitmap: CaptureBitmap) -> Int {
    columns(color, in: bitmap).count
}

/// The mean y of the pixels that are exactly `color`, or nil when there are none.
private func meanY(_ color: HexColor, in bitmap: CaptureBitmap) -> Double? {
    var rows: [Int] = []
    for i in stride(from: 0, to: bitmap.pixels.count, by: 4)
    where bitmap.pixels[i] == color.red && bitmap.pixels[i + 1] == color.green && bitmap.pixels[i + 2] == color.blue
        && bitmap.pixels[i + 3] == 255 {
        rows.append((i / 4) / bitmap.width)
    }
    return rows.isEmpty ? nil : Double(rows.reduce(0, +)) / Double(rows.count)
}

/// The mean x of the pixels that are exactly `color`, or nil when there are none.
private func meanX(_ color: HexColor, in bitmap: CaptureBitmap) -> Double? {
    let xs = columns(color, in: bitmap)
    return xs.isEmpty ? nil : Double(xs.reduce(0, +)) / Double(xs.count)
}

/// The anchor names a preference last carried.
private final class Keys: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var names: [String] { lock.withLock { stored } }
    func set(_ names: [String]) { lock.withLock { stored = names } }
}

@Suite struct HandoffTravelTests {
    // MARK: The travel

    @Test func theMidwayFixtureHasOneTravelFromClaudeCodeToCodex() throws {
        let travels = HandoffTravel.travels(in: try snapshot())
        #expect(travels.count == 1)
        let travel = try #require(travels.first)
        #expect(travel.from == .claudeCode)
        #expect(travel.to == .codex)
        #expect(travel.source == AccountAnchor(provider: .claudeCode))
        #expect(travel.destination == AccountAnchor(provider: .codex))
    }

    @Test func thePathStartsAtTheSourceCardsAnchorAndEndsAtTheDestinations() throws {
        let travel = try #require(HandoffTravel.travels(in: try snapshot()).first)
        let claude = CGPoint(x: 220, y: 300), codex = CGPoint(x: 640, y: 300)
        let anchors = [AccountAnchor(provider: .claudeCode): claude, AccountAnchor(provider: .codex): codex]
        let path = try #require(travel.path(anchors: anchors))
        #expect(path.position(at: 0) == claude)
        #expect(path.position(at: 1) == codex)
        // It bows upwards on the way, as S-05's travel does, left to right.
        #expect(path.position(at: 0.5).y < claude.y)
        // Without both anchors there is no path to draw.
        #expect(travel.path(anchors: [AccountAnchor(provider: .claudeCode): claude]) == nil)
    }

    @MainActor @Test func eachAccountCardPublishesItsHandOffAnchorAndKeepsItsCentreAnchor() throws {
        let handoff = Keys(), centre = Keys()
        let view = AccountsView(snapshot: try snapshot())
            .onPreferenceChange(HandoffAnchorKey.self) { value in handoff.set(value.keys.map(\.name).sorted()) }
            .onPreferenceChange(AccountAnchorKey.self) { value in centre.set(value.keys.map(\.name).sorted()) }
            .frame(width: 1280, height: 800)
        _ = ImageRenderer(content: view).nsImage
        #expect(handoff.names == ["account.claude-code", "account.codex"])
        #expect(centre.names == ["account.claude-code", "account.codex"])
    }

    @Test func theTokenCarriesTheItemsIDAndItsTiersColourRole() throws {
        let travel = try #require(HandoffTravel.travels(in: try snapshot()).first)
        #expect(travel.item == "S-44")
        #expect(travel.id == "S-44")
        #expect(travel.tierRole == Palette.tier2)
        #expect(travel.accessibilityText(bundle: try localisation("en"), locale: english)
            == "S-44 handing off from Claude Code to Codex")
        // An item the queue does not list, or lists untiered, travels in the untiered role.
        var state = try snapshot()
        state.queue.items = []
        #expect(HandoffTravel.travels(in: state).first?.tierRole == Palette.textSecondary)
        #expect(HandoffTravel.tierRole(.untiered) == Palette.textSecondary)
        #expect(HandoffTravel.tierRole(.tier(3)) == Palette.tier3)
    }

    @Test func aCaptureDrawsTheFramesPhaseAndTheWindowTheSnapshots() throws {
        let travel = try #require(HandoffTravel.travels(in: try snapshot()).first)
        // A frame pins the phase.
        #expect(travel.phase(motionPhase: 0.25, drawsForCapture: true, now: nil) == 0.25)
        #expect(travel.phase(motionPhase: 7, drawsForCapture: true, now: nil) == 1)
        // The window reads the time since the hand-off from the snapshot: 0.6 s of a 1.2 s travel.
        let start = try #require(travel.startedAt)
        #expect(abs(travel.phase(motionPhase: 1, drawsForCapture: false, now: start.addingTimeInterval(0.6)) - 0.5) < 1e-6)
        #expect(travel.phase(motionPhase: 0, drawsForCapture: false, now: start.addingTimeInterval(60)) == 1)
        // Without a "now", the token rests on the destination.
        #expect(travel.phase(motionPhase: 0, drawsForCapture: false, now: nil) == 1)
    }

    @Test(arguments: [SessionHandoff.State.arrived, .failed])
    func onlyATravellingHandOffTravels(state handoffState: SessionHandoff.State) throws {
        var state = try snapshot()
        state.sessions.sessions[0].handoff?.state = handoffState
        #expect(HandoffTravel.travels(in: state).isEmpty)
    }

    @Test func aHandOffToTheSameAccountCrossesNothing() throws {
        var state = try snapshot()
        state.sessions.sessions[0].handoff?.to = .claudeCode
        #expect(HandoffTravel.travels(in: state).isEmpty)
        state.sessions.sessions[0].handoff = nil
        #expect(HandoffTravel.travels(in: state).isEmpty)
    }

    // MARK: The Sessions row

    @Test func theSessionsRowReadsHandingOffDuringTheHandOffAndTheNewAccountAfter() throws {
        let en = try sessionsLocalisation("en")
        var state = try snapshot()
        let during = try #require(SessionsViewModel(sessions: state.sessions, now: state.now).row("S-44"))
        #expect(during.accountText(bundle: en, locale: english) == "Handing off to Codex")
        #expect(during.provider == .claudeCode)
        #expect(during.status == .running)
        state.sessions.sessions[0].handoff?.state = .arrived
        let after = try #require(SessionsViewModel(sessions: state.sessions, now: state.now).row("S-44"))
        #expect(after.accountText(bundle: en, locale: english) == "Codex")
        #expect(after.provider == .codex)
        #expect(after.hue == Palette.accountCodex)
        // A session with no hand-off names its own account.
        state.sessions.sessions[0].handoff = nil
        #expect(SessionsViewModel(sessions: state.sessions).row("S-44")?.accountText(bundle: en, locale: english)
            == "Claude Code")
    }

    @Test func aFailedHandOffProducesNoTravelAndAParkedRow() throws {
        let state = try snapshot(failed)
        #expect(HandoffTravel.travels(in: state).isEmpty)
        let row = try #require(SessionsViewModel(sessions: state.sessions, now: state.now).row("S-44"))
        #expect(row.status == .parked)
        #expect(!row.breathes)
        #expect(!row.canStop)
        #expect(row.accountText(bundle: try sessionsLocalisation("en"), locale: english) == "Claude Code")
    }

    // MARK: State

    @Test func aHandOffRoundTripsThroughItsJSONAndABadStartNamesItsField() throws {
        let state = try snapshot()
        #expect(state.sessions.sessions[0].handoff
            == SessionHandoff(to: .codex, state: .travelling, startedAt: date("2026-12-11T09:59:59Z")))
        #expect(try CroisquesseinSnapshot.decode(from: JSONEncoder().encode(state)) == state)
        let json = #"{"version": 1, "sessions": {"sessions": [{"item": "S-1", "provider": "codex", "status": "running", "handoff": {"to": "claude-code", "state": "travelling", "startedAt": "soon"}}]}}"#
        do {
            _ = try CroisquesseinSnapshot.decode(from: Data(json.utf8))
            Issue.record("a bad start time decoded")
        } catch {
            #expect(error.field == "sessions.sessions[0].handoff.startedAt")
        }
    }

    // MARK: Strings

    @Test func theHandOffStringsCarryAllFiveLocales() throws {
        for table in ["CroisquesseinRemoteUI/Resources/Sessions", "CroisquesseinUI/Resources/Accounts"] {
            let catalog = Repository.url("Sources/\(table).xcstrings")
            #expect(try missingValues(in: catalog).isEmpty, "\(table)")
        }
        var state = try snapshot()
        let travel = try #require(HandoffTravel.travels(in: state).first)
        let row = try #require(SessionsViewModel(sessions: state.sessions).row("S-44"))
        for locale in requiredLocales {
            let bundle = try localisation(locale)
            let words = row.accountText(bundle: try sessionsLocalisation(locale), locale: Locale(identifier: locale))
            #expect(words.contains("Codex") && words != "Codex", "\(locale): \(words)")
            let label = travel.accessibilityText(bundle: bundle, locale: Locale(identifier: locale))
            #expect(label.contains("S-44") && label.contains("Claude Code") && label.contains("Codex"), "\(locale): \(label)")
        }
        state.sessions.sessions = []
        #expect(HandoffTravel.travels(in: state).isEmpty)
    }

    // MARK: Capture

    @MainActor @Test(arguments: [CaptureAppearance.light, .dark])
    func theStripShowsTheTokenCrossingFromClaudeCodesCardToCodexs(appearance: CaptureAppearance) throws {
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let tier = Palette.tier2.value(in: scheme)
        let state = try snapshot()
        let frames = try [0, 0.5, 1].map { phase in
            try #require(Capture.render(view: "accounts", snapshot: state, appearance: appearance, phase: phase))
        }
        // The token is drawn in its tier's hue at every frame, and moves between them.
        for frame in frames {
            #expect(count(tier, in: frame) > 200, "\(appearance)")
        }
        #expect(frames[0] != frames[1])
        #expect(frames[1] != frames[2])
        // The token's colour sits on the Claude Code card's half at the start and Codex's at the end.
        let start = try #require(meanX(tier, in: frames[0]))
        let end = try #require(meanX(tier, in: frames[2]))
        #expect(start < Double(frames[0].width) / 2)
        #expect(start < end)
        // The token rests on each card's bottom edge, and is lifted at mid-flight.
        let rest = try #require(meanY(tier, in: frames[0]))
        let flight = try #require(meanY(tier, in: frames[1]))
        #expect(flight < rest)
        // A failed hand-off draws no token at any frame, so nothing moves.
        let parked = try snapshot(failed)
        let a = try #require(Capture.render(view: "accounts", snapshot: parked, appearance: appearance, phase: 0))
        let b = try #require(Capture.render(view: "accounts", snapshot: parked, appearance: appearance, phase: 1))
        #expect(a == b)
        #expect(count(tier, in: a) == 0)
    }

    @MainActor @Test func theSessionsCaptureOfTheMidwayStateReadsHandingOff() throws {
        let state = try snapshot()
        let travelling = try #require(Capture.render(view: "sessions", snapshot: state, appearance: .light))
        var arrived = state
        arrived.sessions.sessions[0].handoff?.state = .arrived
        let after = try #require(Capture.render(view: "sessions", snapshot: arrived, appearance: .light))
        #expect(travelling != after)
        // While it travels, the row's arrow is in Codex's hue.
        #expect(count(Palette.accountCodex.light, in: travelling) > 50)
    }
}
