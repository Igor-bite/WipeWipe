import Foundation
import Testing
@testable import WipeCore

// Финальное ревью (M8): при запуске убираются остатки после аварии — только `.wipewipe-tmp/*` архива
// и временные папки анализа; тайник спутников и всё за символическими ссылками не трогается.
struct StaleTemporariesTests {
    private let fm = FileManager.default

    private func write(_ url: URL, _ text: String = "x") throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }

    @Test func removesArchiveTempAndAnalysisLeftoversOnly() throws {
        let root = tmpDir()
        let archive = root.appending(path: "Архив")
        let cache = root.appending(path: "Caches/WipeWipe/analysis")
        let tmp = archive.appending(path: ".wipewipe-tmp")
        try write(tmp.appending(path: "A/download-1/IMG_1.MOV"))
        try write(tmp.appending(path: "loose.bin"))
        let stash = archive.appending(path: ".wipewipe-attachments/S/IMG_1.AAE")
        try write(stash)
        let copy = archive.appending(path: "Фото/2024/01/IMG_1.HEIC")
        try write(copy)
        try write(cache.appending(path: "U/IMG_2.HEIC"))
        let cacheSibling = root.appending(path: "Caches/WipeWipe/other.txt")
        try write(cacheSibling)

        StaleTemporaries.remove(archiveRoot: archive, analysisCache: cache)

        #expect(try fm.contentsOfDirectory(atPath: tmp.path).isEmpty || !exists(tmp))
        #expect(exists(stash))
        #expect(exists(copy))
        #expect(exists(cache))
        #expect(try fm.contentsOfDirectory(atPath: cache.path).isEmpty)
        #expect(exists(cacheSibling))
    }

    @Test func doesNotFollowSymlinkedTempDirectory() throws {
        let root = tmpDir()
        let archive = root.appending(path: "Архив")
        let outside = root.appending(path: "outside/keep.txt")
        try write(outside)
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        try fm.createSymbolicLink(
            at: archive.appending(path: ".wipewipe-tmp"), withDestinationURL: outside.deletingLastPathComponent())
        let cacheOutside = root.appending(path: "outside2/keep.txt")
        try write(cacheOutside)
        let cache = root.appending(path: "Caches/analysis")
        try fm.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: cache, withDestinationURL: cacheOutside.deletingLastPathComponent())

        StaleTemporaries.remove(archiveRoot: archive, analysisCache: cache)

        #expect(exists(outside))
        #expect(exists(cacheOutside))
    }

    @Test func symlinkInsideTempIsRemovedWithoutTouchingTarget() throws {
        let root = tmpDir()
        let archive = root.appending(path: "Архив")
        let outside = root.appending(path: "outside/keep.txt")
        try write(outside)
        let tmp = archive.appending(path: ".wipewipe-tmp")
        try fm.createDirectory(at: tmp.appending(path: "A"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: tmp.appending(path: "link"), withDestinationURL: outside.deletingLastPathComponent())
        try fm.createSymbolicLink(at: tmp.appending(path: "A/inner"), withDestinationURL: outside.deletingLastPathComponent())

        StaleTemporaries.remove(archiveRoot: archive, analysisCache: nil)

        #expect(exists(outside))
        #expect((try? fm.destinationOfSymbolicLink(atPath: tmp.appending(path: "link").path)) == nil)
    }

    @Test func missingDirectoriesAreFine() {
        let root = tmpDir()
        StaleTemporaries.remove(archiveRoot: root.appending(path: "нет"), analysisCache: root.appending(path: "нет2"))
        StaleTemporaries.remove(archiveRoot: nil, analysisCache: nil)
    }
}
