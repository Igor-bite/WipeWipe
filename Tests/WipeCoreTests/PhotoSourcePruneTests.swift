import Testing
import WipeCore

private let a = DeviceInfo(udid: "A", name: "a", productType: "", iosVersion: "")
private let b = DeviceInfo(udid: "B", name: "b", productType: "", iosVersion: "")

@Test func pruneNoDeviceDropsAll() {
    #expect(photoSourcesToKeep(for: .noDevice, cached: ["A", "B"]) == [])
}
@Test func pruneChooseKeepsListed() {
    #expect(photoSourcesToKeep(for: .choose([a]), cached: ["A", "B"]) == ["A"])
}
@Test func pruneTransientStatesKeepAll() {
    for s: DeviceState in [.locked, .notTrusted, .pairingPending, .failed("x"), .ready(a, photosAvailable: true), .ready(b, photosAvailable: false)] {
        #expect(photoSourcesToKeep(for: s, cached: ["A", "B"]) == ["A", "B"])
    }
}
