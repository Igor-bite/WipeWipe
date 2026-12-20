import CryptoKit
import Foundation

public enum Hashing {
    /// Потоковый SHA-256 (hex lowercase).
    public final class Streaming {
        private var hasher = SHA256()
        public init() {}
        public func update(_ data: Data) { hasher.update(data: data) }
        public func finalize() -> String {
            hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }

    public static func sha256(fileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let s = Streaming()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            s.update(chunk)
        }
        return s.finalize()
    }
}
