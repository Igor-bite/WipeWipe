import Foundation
import Testing
@testable import WipeCore

struct ArchiveLayoutTests {
    @Test func layoutByYearMonth() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Moscow")!
        let d = cal.date(from: DateComponents(year: 2024, month: 3, day: 9))!
        let u = ArchiveLayout.photoURL(root: URL(filePath: "/A"), name: "IMG_1.HEIC", created: d, calendar: cal)
        #expect(u.path == "/A/Фото/2024/03/IMG_1.HEIC")
        #expect(ArchiveLayout.appFileURL(root: URL(filePath: "/A"), bundleID: "com.x", remotePath: "/Documents/a/b.pdf").path == "/A/Файлы/com.x/a/b.pdf")
    }

    @Test func layoutSuffixOnConflict() throws {
        let dir = tmpDir(); try Data().write(to: dir.appending(path: "IMG.HEIC")); try Data().write(to: dir.appending(path: "IMG (2).HEIC"))
        #expect(ArchiveLayout.uniqued(dir.appending(path: "IMG.HEIC")).lastPathComponent == "IMG (3).HEIC")
    }

    @Test func uniquedUnchangedWhenFree() {
        let url = tmpDir().appending(path: "IMG.HEIC")
        #expect(ArchiveLayout.uniqued(url) == url)
    }

    @Test func uniquedWithoutExtension() throws {
        let dir = tmpDir(); try Data().write(to: dir.appending(path: "README"))
        #expect(ArchiveLayout.uniqued(dir.appending(path: "README")).lastPathComponent == "README (2)")
    }

    @Test func appFileURLConfinedToArchive() {
        let root = URL(filePath: "/A")
        let u = ArchiveLayout.appFileURL(root: root, bundleID: "com.x", remotePath: "/Documents/../../etc/x")
        #expect(u.path.hasPrefix("/A/Файлы/com.x/"))
        #expect(!u.pathComponents.contains(".."))
        #expect(ArchiveLayout.appFileURL(root: root, bundleID: "com.x", remotePath: "/Documents/a/./b").path == "/A/Файлы/com.x/a/b")
        #expect(ArchiveLayout.appFileURL(root: root, bundleID: "com.x", remotePath: "/Documents/a//b").path == "/A/Файлы/com.x/a/b")
        let bad = ArchiveLayout.appFileURL(root: root, bundleID: "../x/y", remotePath: "/Documents/f")
        #expect(bad.path.hasPrefix("/A/Файлы/"))
        #expect(!bad.pathComponents.contains(".."))
        #expect(bad.deletingLastPathComponent().deletingLastPathComponent().path == "/A/Файлы")
    }
}
