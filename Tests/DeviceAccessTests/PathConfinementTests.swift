import Testing
import WipeCore
@testable import DeviceAccess

@Test func normalizeResolvesDotsAndSlashes() {
    #expect(normalizeRemotePath("/DCIM/100APPLE/./IMG.HEIC") == "/DCIM/100APPLE/IMG.HEIC")
    #expect(normalizeRemotePath("//DCIM///a/") == "/DCIM/a")
    #expect(normalizeRemotePath("/DCIM/../var") == "/var")
    #expect(normalizeRemotePath("/../..") == "/")
}

@Test func confinementAccepts() throws {
    #expect(try confineRemotePath("/DCIM/100APPLE/./IMG.HEIC", to: "/DCIM") == "/DCIM/100APPLE/IMG.HEIC")
    #expect(try confineRemotePath("/DCIM", to: "/DCIM") == "/DCIM")
    #expect(try confineRemotePath("/DCIM/a/../b", to: "/DCIM") == "/DCIM/b")
}

@Test(arguments: ["/DCIM/../var", "/DCIMX/a", "/", "/DCIM/../../etc", "/var/DCIM", "/DCIM/.."])
func confinementRejects(path: String) {
    #expect(throws: DeviceError.service("path outside allowed root")) {
        try confineRemotePath(path, to: "/DCIM")
    }
}

@Test(arguments: ["/Documents", "/Documents/", "/Documents/..", "/Documents/../x"])
func removalRejects(path: String) {
    #expect(throws: DeviceError.service("path outside allowed root")) {
        try confineForRemoval(path, root: "/Documents")
    }
}

@Test func removalAccepts() throws {
    #expect(try confineForRemoval("/Documents/a", root: "/Documents") == "/Documents/a")
    #expect(try confineForRemoval("/Documents/a/../b", root: "/Documents") == "/Documents/b")
}
