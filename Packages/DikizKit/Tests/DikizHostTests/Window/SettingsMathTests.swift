// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Tests/SettingsKitTests/SettingsMathTests.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: slider maths, the known contrast ratios and typed numbers only (no cards, so no arrows by geometry);
// the font size scale; Turkish readouts through Dikiz's strings.
import AppKit
import Testing
@testable import DikizHost

@Suite("Slider maths")
struct SliderScaleTests {
    private let opacity = SliderScale(0.5 ... 1, step: 0.01, magnets: [0.7, 0.8, 0.9], reach: 0.03)
    private let points = SliderScale.stops(11 ... 20, step: 1)

    @Test func fractionsAndValuesAreInverse() {
        #expect(opacity.fraction(of: 0.75) == 0.5)
        #expect(abs(opacity.value(at: 0.6) - 0.8) < 1e-12)
        #expect(opacity.value(at: -4) == 0.5)
        #expect(opacity.fraction(of: 7) == 1)
    }

    @Test func stepsHaveNoBinaryDust() {
        let line = SliderScale(1.1 ... 1.8, step: 0.05)
        #expect(line.settle(line.fraction(of: 1.4)) == 1.4)
        #expect(line.stepped(1.35, by: 1) == 1.4)
        #expect((0 ... 14).map { line.quantised(1.1 + Double($0) * 0.05) }.map { "\($0)".count }.max()! <= 4)
    }

    @Test func magnetsHoldAndLetGo() {
        let at = opacity.fraction(of: 0.8)
        #expect(opacity.settle(at + 0.014) == 0.8)
        #expect(opacity.holding(at + 0.02) == nil)
        #expect(opacity.settle(at + 0.02) == 0.81)
    }

    @Test func theThumbNeverJumps() {
        for scale in [opacity, points, SliderScale(0 ... 60, step: 1, magnets: [0, 10, 30, 60]), GeneralSection.fontScale] {
            var last = scale.pulled(0)
            for i in 1 ... 4000 {
                let next = scale.pulled(Double(i) / 4000)
                #expect(next >= last - 1e-9)
                #expect(next - last < 0.0015)
                last = next
            }
            #expect(scale.pulled(0) == 0 && scale.pulled(1) == 1)
        }
    }

    @Test func theThumbLingersAtAMagnet() {
        let at = opacity.fraction(of: 0.8)
        #expect(abs(opacity.pulled(at + 0.01) - at) < 0.004)
        #expect(opacity.pulled(at + 0.05) == at + 0.05)
    }

    @Test func stopsAreReachedFromHalfway() {
        #expect(points.magnets.count == 10)
        #expect(points.settle(points.fraction(of: 14.4)) == 14)
        #expect(points.settle(points.fraction(of: 14.6)) == 15)
    }

    @Test func keysUseTheirOwnStep() {
        let width = SliderScale(28 ... 100, step: 0.1, keyStep: 1)
        #expect(width.stepped(66.4, by: 1) == 67.4)
        #expect(width.stepped(99.5, by: 1) == 100)
        #expect(width.stepped(28, by: -1) == 28)
    }

    /// Dikiz's code font size: whole points from 9 to 24, 12 holds the thumb.
    @Test func theFontSizeScale() {
        let scale = GeneralSection.fontScale
        #expect(scale.range == 9 ... 24 && scale.step == 1 && scale.magnets == [12])
        #expect(scale.settle(scale.fraction(of: 12.3)) == 12)
        #expect(scale.stepped(24, by: 1) == 24 && scale.stepped(9, by: -1) == 9)
    }

    @Test func theRubberBandGivesLessAndLess() {
        let pulls = [10.0, 40, 200, 5000].map { SliderScale.rubberBand($0, limit: 11) }
        #expect(pulls == pulls.sorted())
        #expect(pulls.allSatisfy { $0 > 0 && $0 < 11 })
        #expect(SliderScale.rubberBand(-40, limit: 11) == -pulls[1])
        #expect(SliderScale.rubberBand(0, limit: 11) == 0)
    }
}

@Suite("Contrast")
struct ContrastTests {
    @Test func knownRatios() {
        #expect(abs(Contrast.ratio(Contrast.luminance(0xFFFFFF), Contrast.luminance(0x000000)) - 21) < 0.001)
        #expect(abs(Contrast.ratio(Contrast.luminance(0x777777), Contrast.luminance(0xFFFFFF)) - 4.48) < 0.01)
    }
}

@Suite("Typed numbers")
struct NumberEntryTests {
    @Test func theFirstDigitReplacesTheOldValue() {
        var entry = NumberEntry("14", decimals: 0)
        #expect(entry.value == 14)
        entry.type("1")
        entry.type("8")
        #expect(entry.text == "18" && entry.value == 18)
    }

    @Test func commaAndPointAreTheSame() {
        var entry = NumberEntry("1,40", decimals: 2)
        entry.type("1.555")
        #expect(entry.text == "1,55" && entry.value == 1.55)
        var bare = NumberEntry("", decimals: 1)
        bare.type(",5")
        #expect(bare.text == "0,5")
    }

    @Test func nothingElseGetsIn() {
        var entry = NumberEntry("14", decimals: 0)
        entry.type("ab-e½٣")
        #expect(entry.text == "14" && entry.isFresh)
        entry.type("1,5")
        #expect(entry.text == "15")
        entry.type("99999999")
        #expect(entry.text.count == 6)
    }

    @Test func deleting() {
        var entry = NumberEntry("14", decimals: 0)
        entry.deleteBackward()
        #expect(entry.text.isEmpty && entry.value == nil)
        entry.deleteBackward()
        entry.type("9")
        #expect(entry.value == 9)
    }

    @Test(.turkish) func turkishReadouts() {
        #expect(Readout.plain(1.4, decimals: 2) == "1,40")
        #expect(Readout.decimalMark == ",")
        #expect(L10n.format(.fontSizeValue, Readout.plain(12)) == "12 pt")
    }

    @Test(.english) func englishReadouts() {
        #expect(Readout.plain(1.4, decimals: 2) == "1.40")
        #expect(Readout.decimalMark == ".")
    }
}
