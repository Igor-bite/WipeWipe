import Foundation

/// Куски файла для быстрой сверки: начало, середина и конец по 64 КБ; маленький файл — целиком.
public enum FileSampling {
    public static let chunk: Int64 = 65_536

    public static func ranges(size: Int64) -> [Range<Int64>] {
        guard size > 0 else { return [] }
        guard size > chunk * 3 else { return [0..<size] }
        let middle = (size - chunk) / 2
        return [0..<chunk, middle..<(middle + chunk), (size - chunk)..<size]
    }

    /// Ровно `range`; файл короче — ошибка.
    @Sendable public static func read(_ url: URL, _ range: Range<Int64>) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(range.lowerBound))
        let wanted = Int(range.upperBound - range.lowerBound)
        var data = Data()
        while data.count < wanted, let part = try handle.read(upToCount: wanted - data.count), !part.isEmpty {
            data.append(part)
        }
        guard data.count == wanted else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }
}
