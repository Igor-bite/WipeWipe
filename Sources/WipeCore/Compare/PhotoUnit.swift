import Foundation
import UniformTypeIdentifiers

/// То, что человек считает одним фото: одиночный файл или целая группа (Live Photo = кадр + видео).
public struct PhotoUnit: Identifiable, Hashable, Sendable {
    /// Что показывать: кадр группы, а не её видео.
    public let lead: PhotoItem
    public let members: [PhotoItem]
    public let bytes: Int64
    public var id: PhotoKey { lead.key }

    init(members: [PhotoItem]) {
        lead = members.first { !$0.isVideoFile } ?? members[0]
        self.members = members
        bytes = members.reduce(0) { $0 + $1.key.size }
    }
}

extension PhotoItem {
    /// Файл — видео (в том числе видео-часть Live Photo).
    public var isVideoFile: Bool { UTType(uti)?.conforms(to: .audiovisualContent) ?? (kind == .video) }
}

/// Порядок — по первому члену группы в `items`.
public func photoUnits(_ items: [PhotoItem]) -> [PhotoUnit] {
    var order: [[PhotoItem]] = []
    var position: [String: Int] = [:]
    for item in items {
        if let group = item.groupID {
            if let i = position[group] { order[i].append(item); continue }
            position[group] = order.count
        }
        order.append([item])
    }
    return order.map(PhotoUnit.init(members:))
}

/// Раздел сетки: месяц (по дате) или всё сразу (по размеру).
public struct PhotoSection: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let units: [PhotoUnit]
    public let bytes: Int64

    init(id: String, title: String, units: [PhotoUnit]) {
        self.id = id
        self.title = title
        self.units = units
        bytes = units.reduce(0) { $0 + $1.bytes }
    }
}

private let monthNames = [
    "Январь", "Февраль", "Март", "Апрель", "Май", "Июнь",
    "Июль", "Август", "Сентябрь", "Октябрь", "Ноябрь", "Декабрь",
]

public func photoSections(
    _ units: [PhotoUnit], order: PhotoSortOrder, calendar: Calendar = .current
) -> [PhotoSection] {
    guard !units.isEmpty else { return [] }
    if order == .size {
        let sorted = units.sorted {
            $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.lead.key.name < $1.lead.key.name
        }
        return [PhotoSection(id: "size", title: "Сначала большие", units: sorted)]
    }
    let byID = Dictionary(units.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var result: [PhotoSection] = []
    var current: [PhotoUnit] = []
    var month = (year: 0, month: 0)
    func flush() {
        guard !current.isEmpty else { return }
        result.append(PhotoSection(
            id: "\(month.year)-\(month.month)", title: "\(monthNames[month.month - 1]) \(month.year)", units: current))
        current = []
    }
    for unit in order.sorted(units.map(\.lead)).compactMap({ byID[$0.key] }) {
        let c = calendar.dateComponents([.year, .month], from: unit.lead.key.created)
        let m = (year: c.year ?? 0, month: c.month ?? 1)
        if m != month { flush(); month = m }
        current.append(unit)
    }
    flush()
    return result
}
