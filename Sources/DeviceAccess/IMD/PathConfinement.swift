import WipeCore

/// Нормализует путь: абсолютный, без ".", "..", повторных "/" и хвостового "/".
func normalizeRemotePath(_ path: String) -> String {
    var parts: [Substring] = []
    for part in path.split(separator: "/", omittingEmptySubsequences: true) {
        switch part {
        case ".": continue
        case "..": if !parts.isEmpty { parts.removeLast() }
        default: parts.append(part)
        }
    }
    return "/" + parts.joined(separator: "/")
}

/// Возвращает нормализованный путь, если он равен корню или лежит под ним; иначе `.service("path outside allowed root")`.
func confineRemotePath(_ path: String, to root: String) throws -> String {
    let normalized = normalizeRemotePath(path)
    guard normalized == root || normalized.hasPrefix(root + "/") else {
        throw DeviceError.service("path outside allowed root")
    }
    return normalized
}

/// Как `confineRemotePath`, но корень удалять нельзя: путь должен лежать строго под ним.
func confineForRemoval(_ path: String, root: String) throws -> String {
    let confined = try confineRemotePath(path, to: root)
    guard confined != root else { throw DeviceError.service("path outside allowed root") }
    return confined
}
