import Foundation
import Testing
import WipeCore

private func makeDefaults() -> UserDefaults {
    let name = "wipewipe.tests.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

@Test func settingsDefaultsWhenEmpty() {
    let s = AppSettings.load(from: makeDefaults())
    #expect(s.archiveRoot == nil)
    #expect(s.largeVideoBytes == 200_000_000)
}

@Test func settingsRoundTrip() {
    let d = makeDefaults()
    var s = AppSettings()
    s.archiveRoot = URL(filePath: "/Volumes/Архив/iPhone")
    s.largeVideoBytes = 500_000_000
    s.save(to: d)
    #expect(d.string(forKey: "archiveRoot") == "/Volumes/Архив/iPhone")
    #expect(d.object(forKey: "largeVideoBytes") as? Int64 == 500_000_000 || d.integer(forKey: "largeVideoBytes") == 500_000_000)
    #expect(AppSettings.load(from: d) == s)
}

@Test func settingsSaveClearsArchiveRootAndRejectsNonPositiveThreshold() {
    let d = makeDefaults()
    d.set("/tmp/x", forKey: "archiveRoot")
    d.set(0, forKey: "largeVideoBytes")
    #expect(AppSettings.load(from: d).largeVideoBytes == 200_000_000)
    var s = AppSettings.load(from: d)
    s.archiveRoot = nil
    s.save(to: d)
    #expect(d.string(forKey: "archiveRoot") == nil)
}
