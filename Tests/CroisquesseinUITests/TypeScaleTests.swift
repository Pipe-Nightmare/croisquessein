import AppKit
import SwiftUI
import Testing
@testable import CroisquesseinUI

@Suite struct TypeScaleTests {
    @Test func theFourStylesExist() {
        #expect(TypeStyle.allCases == [.numeral, .title, .body, .detail])
        #expect(TypeStyle.allCases.map(\.size) == [TypeScale.numeral, TypeScale.title, TypeScale.body, TypeScale.detail])
    }

    @Test func theNumeralIsTheLargest() {
        for style in TypeStyle.allCases where style != .numeral {
            #expect(TypeStyle.numeral.size > style.size, "\(style) is \(style.size) pt")
            #expect(TypeStyle.numeral.nsFont.pointSize > style.nsFont.pointSize)
        }
        // Each step down is smaller: numeral, title, body, detail.
        let sizes = TypeStyle.allCases.map(\.size)
        #expect(sizes == sizes.sorted(by: >))
        #expect(Set(sizes).count == sizes.count)
    }

    /// Measured from the font's own glyph advances (Core Text), not `NSFont.isFixedPitch`, which
    /// read false for SF Mono when the suite ran alongside the others.
    @Test func theDetailStyleIsMonospacedAndTheOthersAreNot() {
        #expect(TypeStyle.detail.design == .monospaced)
        let detail = advances(of: "iM.W0l", in: TypeStyle.detail.nsFont)
        #expect(Set(detail).count == 1, "detail advances \(detail)")
        for style in TypeStyle.allCases where style != .detail {
            let widths = advances(of: "iM.W0l", in: style.nsFont)
            #expect(Set(widths).count > 1, "\(style) is monospaced: \(widths)")
        }
    }

    private func advances(of text: String, in font: NSFont) -> [Double] {
        let ctFont = font as CTFont
        var characters = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        #expect(CTFontGetGlyphsForCharacters(ctFont, &characters, &glyphs, characters.count))
        var sizes = [CGSize](repeating: .zero, count: glyphs.count)
        CTFontGetAdvancesForGlyphs(ctFont, .horizontal, glyphs, &sizes, glyphs.count)
        return sizes.map { Double($0.width) }
    }

    /// System fonts only: every style is one of macOS's own faces, at its scale size.
    @Test(arguments: TypeStyle.allCases)
    func everyStyleIsASystemFontAtItsSize(style: TypeStyle) {
        let font = style.nsFont
        #expect(font.pointSize == style.size)
        // The system faces (SF Pro, SF Mono, SF Pro Rounded) carry private names starting with ".".
        #expect(font.fontName.hasPrefix("."), "\(style) is \(font.fontName)")
    }

    @Test func theNumeralIsRoundedAndBold() {
        #expect(TypeStyle.numeral.design == .rounded)
        #expect(TypeStyle.numeral.weight == .bold)
        let traits = TypeStyle.numeral.nsFont.fontDescriptor.symbolicTraits
        #expect(traits.contains(.bold))
    }
}
