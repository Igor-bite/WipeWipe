import Foundation

/// Перемещение стрелками по сетке из групп, у каждой из которых строки начинаются заново.
public enum GridNavigation {
    public enum Move: Sendable { case left, right, up, down }

    /// Куда перейти; nil — дальше некуда. Без текущего элемента — первый.
    public static func target<ID: Hashable>(
        from current: ID?, move: Move, groups: [[ID]], columns: Int
    ) -> ID? {
        let groups = groups.filter { !$0.isEmpty }
        let columns = max(1, columns)
        guard let current, let g = groups.firstIndex(where: { $0.contains(current) }),
              let i = groups[g].firstIndex(of: current) else { return groups.first?.first }
        let group = groups[g]
        switch move {
        case .left: return i > 0 ? group[i - 1] : g > 0 ? groups[g - 1].last : nil
        case .right: return i + 1 < group.count ? group[i + 1] : g + 1 < groups.count ? groups[g + 1].first : nil
        case .up:
            if i >= columns { return group[i - columns] }
            guard g > 0 else { return nil }
            let previous = groups[g - 1]
            let lastRow = (previous.count - 1) / columns * columns
            return previous[min(lastRow + i, previous.count - 1)]
        case .down:
            if i + columns < group.count { return group[i + columns] }
            // В последней, неполной строке под элементом пусто — к её концу.
            if i / columns < (group.count - 1) / columns { return group.last }
            guard g + 1 < groups.count else { return nil }
            return groups[g + 1][min(i % columns, groups[g + 1].count - 1)]
        }
    }
}
