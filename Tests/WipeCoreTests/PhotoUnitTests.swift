import Foundation
import Testing
@testable import WipeCore

struct PhotoUnitTests {
    @Test func groupBecomesOneUnitLedByStill() {
        let mov = PhotoItem.fixture(name: "L.MOV", size: 5, uti: "com.apple.quicktime-movie", group: "L")
        let heic = PhotoItem.fixture(name: "L.HEIC", size: 7, group: "L")
        let solo = PhotoItem.fixture(name: "S.HEIC", size: 1)
        let units = photoUnits([mov, solo, heic])
        #expect(units.map(\.id) == [heic.key, solo.key])
        #expect(units[0].bytes == 12)
        #expect(Set(units[0].members.map(\.key)) == [mov.key, heic.key])
    }

    @Test func monthsNewestFirstAndSizeIsOneSection() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let dec = Date(timeIntervalSince1970: 1_765_000_000), nov = Date(timeIntervalSince1970: 1_762_500_000)
        let units = photoUnits([
            .fixture(name: "a", size: 10, created: nov), .fixture(name: "b", size: 30, created: dec),
            .fixture(name: "c", size: 20, created: dec + 60),
        ])
        let byDate = photoSections(units, order: .date, calendar: cal)
        #expect(byDate.map(\.title) == ["Декабрь 2025", "Ноябрь 2025"])
        #expect(byDate[0].units.map(\.lead.key.name) == ["c", "b"])
        #expect(byDate[0].bytes == 50)
        let bySize = photoSections(units, order: .size, calendar: cal)
        #expect(bySize.count == 1)
        #expect(bySize[0].units.map(\.lead.key.name) == ["b", "c", "a"])
    }
}
