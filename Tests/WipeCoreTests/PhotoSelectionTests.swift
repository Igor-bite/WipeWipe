import Foundation
import Testing
@testable import WipeCore

private func key(_ name: String) -> PhotoKey { PhotoKey(name: name, size: 1, created: Date(timeIntervalSince1970: 0)) }
private let a = key("a"), b = key("b"), c = key("c"), d = key("d")

struct PhotoSelectionTests {
    @Test func suggestionFillsEmptyAndReplacesItself() {
        var s = PhotoSelection()
        s.suggest([a, b])
        #expect(s.ids == [a, b] && s.isAutomatic)
        s.suggest([c])
        #expect(s.ids == [c] && s.isAutomatic)
    }

    @Test func suggestionNeverTouchesManualChoice() {
        var s = PhotoSelection()
        s.suggest([a, b])
        s.setVisible([a], among: [a, b, c], keepHidden: true)
        s.suggest([b, c])
        #expect(s.ids == [a] && !s.isAutomatic)
        s.clear()
        s.suggest([b])
        #expect(s.ids == [b])
    }

    @Test func unchangedReportKeepsAutomatic() {
        var s = PhotoSelection()
        s.suggest([a])
        s.setVisible([a], among: [a, b], keepHidden: true)
        #expect(s.isAutomatic)
    }

    @Test func hiddenSurvivesOnlyWithModifier() {
        var s = PhotoSelection()
        s.setVisible([a, b], among: [a, b, c], keepHidden: false)
        s.setVisible([c], among: [c, d], keepHidden: true)
        #expect(s.ids == [a, b, c])
        s.setVisible([d], among: [c, d], keepHidden: false)
        #expect(s.ids == [d])
    }

    @Test func invertChangesOnlyVisible() {
        var s = PhotoSelection()
        s.setVisible([a, c], among: [a, b, c], keepHidden: false)
        s.invert(among: [c, d])
        #expect(s.ids == [a, d])
    }

    @Test func retainDropsMissing() {
        var s = PhotoSelection()
        s.suggest([a])
        s.retain([b])
        #expect(s.ids.isEmpty && !s.isAutomatic)
    }

    @Test func removingDownloadedKeepsOrigin() {
        var s = PhotoSelection()
        s.suggest([a, b])
        s.remove([a])
        #expect(s.ids == [b] && s.isAutomatic)
        s.remove([b, c])
        #expect(s.ids.isEmpty && !s.isAutomatic)
    }

    @Test func rangeWorksBothWays() {
        #expect(selectionRange(from: a, to: c, in: [a, b, c, d]) == [a, b, c])
        #expect(selectionRange(from: d, to: b, in: [a, b, c, d]) == [b, c, d])
        #expect(selectionRange(from: key("нет"), to: b, in: [a, b]) == [b])
    }
}

struct GridNavigationTests {
    private let groups = [[1, 2, 3, 4, 5], [], [6, 7], [8, 9, 10]]

    private func go(_ from: Int?, _ move: GridNavigation.Move) -> Int? {
        GridNavigation.target(from: from, move: move, groups: groups, columns: 3)
    }

    @Test func horizontalCrossesGroups() {
        #expect(go(nil, .right) == 1)
        #expect(go(1, .left) == nil)
        #expect(go(5, .right) == 6)
        #expect(go(6, .left) == 5)
        #expect(go(10, .right) == nil)
    }

    @Test func verticalKeepsColumn() {
        #expect(go(2, .down) == 5)
        #expect(go(3, .down) == 5)   // под третьим пусто — к концу строки
        #expect(go(5, .down) == 7)
        #expect(go(7, .up) == 5)
        #expect(go(10, .up) == 7)
        #expect(go(8, .up) == 6)
        #expect(go(1, .up) == nil)
        #expect(go(9, .down) == nil)
    }
}
