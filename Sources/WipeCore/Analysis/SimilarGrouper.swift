import Foundation

public enum SimilarGrouper {
    /// Группы ≥ 2 похожих кадров: сравниваются только пары в пределах `window` секунд (O(n·k)), связи по
    /// `distance <= threshold` (nil — неизвестно, не связывать) объединяются union-find.
    /// Члены групп отсортированы по дате, группы — по самой ранней дате.
    public static func groups(
        _ items: [(key: PhotoKey, date: Date)], window: TimeInterval, threshold: Float,
        distance: (PhotoKey, PhotoKey) -> Float?
    ) -> [[PhotoKey]] {
        let sorted = items.sorted {
            $0.date != $1.date ? $0.date < $1.date : $0.key.description < $1.key.description
        }
        let n = sorted.count
        var parent = Array(0..<n)
        func find(_ x: Int) -> Int {
            var root = x
            while parent[root] != root { root = parent[root] }
            var cur = x
            while parent[cur] != root { (parent[cur], cur) = (root, parent[cur]) }
            return root
        }
        for i in 0..<n {
            var j = i + 1
            while j < n, sorted[j].date.timeIntervalSince(sorted[i].date) <= window {
                if find(i) != find(j), let d = distance(sorted[i].key, sorted[j].key), d <= threshold {
                    parent[find(j)] = find(i)
                }
                j += 1
            }
        }
        var buckets: [Int: [PhotoKey]] = [:]
        var order: [Int] = []
        for i in 0..<n {
            let r = find(i)
            if buckets[r] == nil { order.append(r) }
            buckets[r, default: []].append(sorted[i].key)
        }
        return order.compactMap { buckets[$0].flatMap { $0.count >= 2 ? $0 : nil } }
    }
}
