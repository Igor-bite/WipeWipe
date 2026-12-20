import Testing
import CLibIMobileDevice
@testable import DeviceAccess

@Test func plistLibraryIsLinked() {
    let dict = plist_new_dict()
    #expect(dict != nil)
    plist_free(dict)
}
