// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Tests/SettingsKitTests/SettingsSegmentTests.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: the Turkish labels are General's theme choices and the sidebar's names from Dikiz's tr strings.
import AppKit
import Testing
@testable import DikizHost

/// `LensSegments` gives each choice its label's width plus an even share of the rest (`SegmentFit`).
@MainActor @Suite(.turkish) struct SettingsSegmentTests {
    @Test func theTurkishLabelsAreTheStrings() throws {
        #expect(SharedSettingsThemes.names == ["Otomatik", "Açık", "Koyu"])
        #expect(SettingsWindowSection.allCases.map(\.title) == ["Genel", "Aileler", "Dosya Dene", "Tanılama", "Hakkında"])
        #expect(try Languages.speaking("en") { SharedSettingsThemes.names } == ["Automatic", "Light", "Dark"])
    }

    /// The three theme labels fit their slots in the narrowest column at their full size, in Turkish.
    @Test func theThemeLabelsFitTheNarrowColumn() {
        let column = SettingsWindowMetrics.contentWidth(window: SettingsWindowMetrics.minimumSize.width)
        let fit = SegmentFit(labels: SegmentFit.measure(SharedSettingsThemes.names, size: 12.5), width: column)
        #expect(fit.scale == 1)
    }

    @Test func aShortLabelKeepsAUsableSlot() {
        let fit = SegmentFit(labels: [120, 12, 110], width: 280)
        #expect(fit.width(1) >= SegmentFit.leastLabel * fit.scale + 2 * SegmentFit.margin - 0.01)
        #expect(abs(fit.maxX(2) + SegmentFit.inset - 280) < 0.01)
    }

    @Test func labelsAreEvenlySpaced() {
        let labels: [CGFloat] = [56, 33, 43, 39, 35]
        let fit = SegmentFit(labels: labels, width: 308)
        #expect(fit.scale == 1)
        let gaps = (0 ..< labels.count - 1).map { i in (fit.midX(i + 1) - labels[i + 1] / 2) - (fit.midX(i) + labels[i] / 2) }
        #expect(gaps.allSatisfy { abs($0 - gaps[0]) < 0.01 }, "\(gaps)")
        let start = fit.midX(0) - labels[0] / 2 - SegmentFit.inset
        let end = 308 - SegmentFit.inset - (fit.midX(4) + labels[4] / 2)
        #expect(abs(start * 2 - gaps[0]) < 0.01 && abs(end * 2 - gaps[0]) < 0.01)
    }

    @Test func equalLabelsGetEqualSlotsAsBefore() {
        let fit = SegmentFit(labels: [40, 40, 40], width: 306)
        #expect((0 ..< 3).allSatisfy { abs(fit.width($0) - 100) < 0.01 })
        #expect(fit.minX(0) == 3 && abs(fit.maxX(2) - 303) < 0.01)
        let blank = SegmentFit(labels: [0, 0], width: 106)
        #expect(blank.width(0) == 50 && blank.width(1) == 50)
    }

    @Test func labelsThatDoNotFitShrinkTogetherThenShareInProportion() {
        let long: [CGFloat] = [104, 33, 77, 37, 60]
        let fit = SegmentFit(labels: long, width: 308)
        #expect(fit.scale == SegmentFit.smallest)
        for i in long.indices { #expect(long[i] * fit.scale < fit.width(i)) }
        #expect(abs(fit.maxX(4) - 305) < 0.01)
        let huge = SegmentFit(labels: [300, 100], width: 308)
        #expect(huge.scale == SegmentFit.smallest)
        #expect(abs(huge.width(0) - 3 * huge.width(1)) < 0.01 && abs(huge.maxX(1) - 305) < 0.01)
    }

    @Test func pointsFindTheirSlotAndTheLensWidthFollowsBetweenSlots() {
        let fit = SegmentFit(labels: [56, 33, 43], width: 200)
        for i in 0 ..< 3 {
            #expect(fit.slot(at: fit.midX(i)) == i)
            #expect(fit.slot(at: fit.minX(i) + 0.1) == i)
            #expect(abs(fit.width(around: fit.midX(i)) - fit.width(i)) < 0.001)
        }
        #expect(fit.slot(at: -40) == 0 && fit.slot(at: 900) == 2)
        #expect(fit.slot(at: fit.maxX(0)) == 1)
        let halfway = (fit.midX(0) + fit.midX(1)) / 2
        #expect(abs(fit.width(around: halfway) - (fit.width(0) + fit.width(1)) / 2) < 0.01)
        #expect(fit.width(around: -40) == fit.width(0) && fit.width(around: 900) == fit.width(2))
        let one = SegmentFit(labels: [50], width: 100)
        #expect(one.slot(at: 99) == 0 && one.width(around: 10) == one.width(0))
    }
}

/// General's theme choices as the segments show them.
@MainActor
enum SharedSettingsThemes {
    static var names: [String] { [L10n.text(.themeSystem), L10n.text(.themeLight), L10n.text(.themeDark)] }
}
