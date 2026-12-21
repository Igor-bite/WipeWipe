import CLibIMobileDevice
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

// Финальное ревью (M5): из Documents удаляются только файлы, нерекурсивно; папка — ошибка, ничего не удалено.
@Test func removeFileRefusesDirectory() {
    var removed: [String] = []
    #expect(throws: DeviceError.service("не файл: /Documents/a")) {
        try AFCCore.removeFile(
            "/Documents/a", info: { RemoteEntry(path: $0, isDirectory: true, size: 0) },
            removePath: { removed.append($0); return AFC_E_SUCCESS })
    }
    #expect(removed.isEmpty)
}

@Test func removeFileRemovesExactlyThatFile() throws {
    var removed: [String] = []
    try AFCCore.removeFile(
        "/Documents/a.txt", info: { RemoteEntry(path: $0, isDirectory: false, size: 3) },
        removePath: { removed.append($0); return AFC_E_SUCCESS })
    #expect(removed == ["/Documents/a.txt"])
}

@Test func removeFileMapsAFCErrors() {
    #expect(throws: DeviceError.disconnected) {
        try AFCCore.removeFile(
            "/Documents/a.txt", info: { RemoteEntry(path: $0, isDirectory: false, size: 3) },
            removePath: { _ in AFC_E_MUX_ERROR })
    }
    #expect(throws: DeviceError.disconnected) {
        try AFCCore.removeFile(
            "/Documents/a.txt", info: { _ in throw DeviceError.disconnected }, removePath: { _ in AFC_E_SUCCESS })
    }
}
