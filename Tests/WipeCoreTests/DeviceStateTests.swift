import Testing
@testable import WipeCore

private let info = DeviceInfo(udid: "U", name: "iPhone", productType: "iPhone16,1", iosVersion: "26.2")

@Suite struct DeviceStateTests {
    @Test func noDeviceMessage() { #expect(combine(bridge: .none, camera: .absent).message == "Подключите iPhone кабелем") }
    @Test func notTrustedMessage() { #expect(combine(bridge: .error(.notTrusted), camera: .absent).message == "Разблокируйте iPhone и нажмите „Доверять“") }
    @Test func pairingPendingMessage() { #expect(DeviceState.pairingPending.message == "Разблокируйте iPhone и нажмите „Доверять“") }
    @Test func chooseAndFailedAndReadyMessages() {
        #expect(DeviceState.choose([info]).message == "Выберите iPhone")
        #expect(DeviceState.failed("x").message == "x")
        #expect(DeviceState.ready(info, photosAvailable: true).message == nil)
    }
    @Test func lockedWhileReady() {
        #expect(combine(bridge: .error(.locked), camera: .ready) == .locked)
        #expect(combine(bridge: .ready(info), camera: .restricted) == .locked)
        #expect(DeviceState.locked.message == "Разблокируйте iPhone")
    }
    @Test func errorMapping() {
        #expect(combine(bridge: .error(.notFound), camera: .absent) == .noDevice)
        #expect(combine(bridge: .error(.disconnected), camera: .absent) == .noDevice)
        #expect(combine(bridge: .error(.pairingPending), camera: .absent) == .pairingPending)
        #expect(combine(bridge: .error(.service("boom")), camera: .absent) == .failed("boom"))
    }
    @Test func readyWithoutCamera() { #expect(combine(bridge: .ready(info), camera: .absent) == .ready(info, photosAvailable: false)) }

    @MainActor @Test func sessionTransitionsOnFakeBridge() async {
        let fake = FakeBridge(udids: ["U"], info: info)
        let s = DeviceSession(bridge: fake, cameraStatus: { _ in .ready })
        await s.refreshNow(); #expect(s.state == .ready(info, photosAvailable: true))
        fake.infoError = .locked; await s.refreshNow(); #expect(s.state == .locked)
        fake.udids = []; await s.refreshNow(); #expect(s.state == .noDevice)
    }

    @MainActor @Test func pairingRequestedOncePerNotTrustedStreak() async {
        let fake = FakeBridge(udids: ["U"], info: info)
        fake.infoError = .notTrusted
        let s = DeviceSession(bridge: fake, cameraStatus: { _ in .ready })
        await s.refreshNow(); await s.refreshNow()
        #expect(s.state == .notTrusted)
        #expect(fake.pairingCalls == ["U"])
        fake.udids = []; await s.refreshNow()
        fake.udids = ["U"]; await s.refreshNow()
        #expect(fake.pairingCalls == ["U", "U"])
    }

    @MainActor @Test func multipleDevicesChooseThenSelect() async {
        let other = DeviceInfo(udid: "V", name: "iPad", productType: "iPad1,1", iosVersion: "26.0")
        let fake = FakeBridge(udids: ["U", "V"], info: info)
        fake.infos = ["U": info, "V": other]
        let s = DeviceSession(bridge: fake, cameraStatus: { _ in .absent })
        await s.refreshNow(); #expect(s.state == .choose([info, other]))
        s.selectedUDID = "V"; await s.refreshNow()
        #expect(s.state == .ready(other, photosAvailable: false))
        fake.udids = ["U"]; await s.refreshNow()
        #expect(s.selectedUDID == nil)
        #expect(s.state == .ready(info, photosAvailable: false))
    }

    @MainActor @Test func chooseKeepsDevicesWhoseInfoFails() async {
        let other = DeviceInfo(udid: "V", name: "iPad", productType: "iPad1,1", iosVersion: "26.0")
        let fake = FakeBridge(udids: ["U", "V"], info: info)
        fake.infos = ["V": other]
        fake.infoErrors = ["U": .locked]
        let s = DeviceSession(bridge: fake, cameraStatus: { _ in .absent })
        await s.refreshNow()
        let placeholder = DeviceInfo(udid: "U", name: "U", productType: "", iosVersion: "")
        #expect(s.state == .choose([placeholder, other]))
        s.selectedUDID = "U"; await s.refreshNow()
        #expect(s.state == .locked)
    }

    @MainActor @Test func failedPairingRequestIsRetriedAndSurfaced() async {
        let fake = FakeBridge(udids: ["U"], info: info)
        fake.infoError = .notTrusted
        fake.pairingResult = .failure(.service("usb"))
        let s = DeviceSession(bridge: fake, cameraStatus: { _ in .ready })
        await s.refreshNow()
        #expect(s.state == .failed("usb"))
        await s.refreshNow()
        #expect(fake.pairingCalls == ["U", "U"])
        fake.pairingResult = .success(())
        await s.refreshNow()
        #expect(s.state == .notTrusted)
        await s.refreshNow()
        #expect(fake.pairingCalls == ["U", "U", "U"])
    }

    @MainActor @Test func startIsIdempotentAndStopCancels() async {
        let fake = FakeBridge(udids: ["U"], info: info)
        let s = DeviceSession(bridge: fake, cameraStatus: { _ in .ready }, pollInterval: .seconds(3600))
        s.start(); s.start()
        for _ in 0..<1000 where fake.listCalls < 1 { await Task.yield() }
        for _ in 0..<50 { await Task.yield() }
        #expect(fake.listCalls == 1)
        s.stop()
        for _ in 0..<50 { await Task.yield() }
        s.start()  // после stop снова запускается
        for _ in 0..<1000 where fake.listCalls < 2 { await Task.yield() }
        #expect(fake.listCalls == 2)
        s.stop()
    }

    @MainActor @Test func pollFinishingAfterStopDoesNotWriteState() async {
        let fake = FakeBridge(udids: ["U"], info: info)
        let s = DeviceSession(bridge: fake, cameraStatus: { _ in .ready }, pollInterval: .seconds(3600))
        s.start()
        s.stop()  // отмена до завершения первого опроса
        for _ in 0..<100 { await Task.yield() }
        #expect(s.state == .noDevice)
    }

    @Test func analysisResetOnlyOnRealDeviceChange() {
        let other = DeviceInfo(udid: "V", name: "iPad", productType: "iPad1,1", iosVersion: "26.0")
        #expect(analysisStateAction(for: .noDevice, analyzedUDID: "U") == .reset)
        #expect(analysisStateAction(for: .choose([info, other]), analyzedUDID: "U") == .reset)
        #expect(analysisStateAction(for: .ready(other, photosAvailable: true), analyzedUDID: "U") == .reset)
        // Временные состояния того же iPhone: остановить анализ, подборку и находки не трогать.
        for state: DeviceState in [.locked, .notTrusted, .pairingPending, .failed("x")] {
            #expect(analysisStateAction(for: state, analyzedUDID: "U") == .cancel)
        }
        #expect(analysisStateAction(for: .ready(info, photosAvailable: true), analyzedUDID: "U") == .keep)
        #expect(analysisStateAction(for: .ready(info, photosAvailable: false), analyzedUDID: "U") == .keep)
        #expect(analysisStateAction(for: .ready(info, photosAvailable: true), analyzedUDID: nil) == .keep)
    }
}
