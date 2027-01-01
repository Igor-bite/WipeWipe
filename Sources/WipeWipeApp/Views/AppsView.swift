import AppKit
import SwiftUI
import WipeCore

/// Снимок набора к удалению на момент нажатия «Удалить…»: лист и удаление работают только с ним
/// и только на том iPhone (`udid`), для которого его показали.
struct AppDeletionRequest: Identifiable {
    let id = UUID()
    let udid: String
    let apps: [AppInfo]
}

/// Снимок файлов к удалению на момент нажатия «Удалить файлы…» (на iPhone `udid`).
struct AppFilesDeletionRequest: Identifiable {
    let id = UUID()
    let udid: String
    let bundleID: String
    let nodes: [FileNode]
    var files: [FileNode] { FileTree.files(under: nodes) }
}

/// Строка таблицы: приложение, узел его Documents или служебная строка (чтение, ошибка, пусто).
struct AppRow: Identifiable, Hashable {
    enum Kind: Hashable {
        case app(AppInfo)
        case node(bundleID: String, FileNode)
        case loading(bundleID: String)
        case failed(bundleID: String, String)
        case empty(bundleID: String)
    }

    let id: String
    let kind: Kind
    var children: [AppRow]?

    var name: String {
        switch kind {
        case .app(let a): a.name
        case .node(_, let n): n.name
        default: ""
        }
    }
    var version: String { if case .app(let a) = kind { a.version } else { "" } }
    var staticBytes: Int64 { if case .app(let a) = kind { a.staticBytes } else { 0 } }
    var dynamicBytes: Int64 { if case .app(let a) = kind { a.dynamicBytes } else { 0 } }
    var totalBytes: Int64 {
        switch kind {
        case .app(let a): a.totalBytes
        case .node(_, let n): n.size
        default: 0
        }
    }

    static func nodeRow(_ node: FileNode, bundleID: String) -> AppRow {
        AppRow(
            id: "node:\(bundleID):\(node.path)", kind: .node(bundleID: bundleID, node),
            children: node.children.map { kids in
                kids.isEmpty ? [AppRow(id: "empty:\(bundleID):\(node.path)", kind: .empty(bundleID: bundleID), children: nil)]
                    : kids.map { nodeRow($0, bundleID: bundleID) }
            })
    }

    static func appRow(_ app: AppInfo, tree: AppFileTreeState?) -> AppRow {
        var children: [AppRow]?
        if app.fileSharingEnabled {
            switch tree {
            case nil, .loading?:
                children = [AppRow(id: "loading:\(app.bundleID)", kind: .loading(bundleID: app.bundleID), children: nil)]
            case .failed(let m)?:
                children = [AppRow(id: "failed:\(app.bundleID)", kind: .failed(bundleID: app.bundleID, m), children: nil)]
            case .loaded(let nodes)?:
                children = nodes.isEmpty
                    ? [AppRow(id: "empty:\(app.bundleID)", kind: .empty(bundleID: app.bundleID), children: nil)]
                    : nodes.map { nodeRow($0, bundleID: app.bundleID) }
            }
        }
        return AppRow(id: "app:\(app.bundleID)", kind: .app(app), children: children)
    }
}

/// Приложения iPhone: размеры, метки, иконки, выбор и удаление.
struct AppsView: View {
    let model: AppModel

    @State private var selection: Set<AppRow.ID> = []
    @State private var sortOrder = [KeyPathComparator(\AppRow.totalBytes, order: .reverse)]
    @State private var deletion: AppDeletionRequest?
    @State private var fileDeletion: AppFilesDeletionRequest?
    @State private var keepCopy = true
    @State private var labels: [String: Set<AppLabel>] = [:]

    private var busy: Bool { model.isBusy }
    private var rows: [AppRow] {
        model.apps.map { AppRow.appRow($0, tree: model.appFileTrees[$0.bundleID]) }.sorted(using: sortOrder)
    }
    private var sortedApps: [AppInfo] { rows.compactMap { if case .app(let a) = $0.kind { a } else { nil } } }
    /// Выбранные приложения.
    private var chosen: [AppInfo] {
        sortedApps.filter { selection.contains("app:\($0.bundleID)") }
    }
    private var selectionHasApps: Bool { selection.contains { $0.hasPrefix("app:") } }

    /// Выбранные файлы и папки одного приложения; nil, если выбор смешанный или из разных приложений.
    private var chosenFiles: (bundleID: String, nodes: [FileNode])? {
        guard !selectionHasApps else { return nil }
        var bundle: String?
        var nodes: [FileNode] = []
        func walk(_ rows: [AppRow]) {
            for row in rows {
                if case .node(let b, let n) = row.kind, selection.contains(row.id) {
                    if bundle == nil { bundle = b }
                    if b == bundle { nodes.append(n) } else { bundle = "" }
                }
                if let kids = row.children { walk(kids) }
            }
        }
        walk(rows)
        guard let bundle, !bundle.isEmpty, !nodes.isEmpty else { return nil }
        return (bundle, nodes)
    }

    var body: some View {
        content
            .navigationTitle("Приложения")
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { footer }
            .task(id: model.deviceInfo?.udid) { await model.loadAppsIfNeeded() }
            .onChange(of: model.apps, initial: true) {
                labels = Dictionary(uniqueKeysWithValues: model.apps.map { ($0.bundleID, AppLabels.labels(for: $0, among: model.apps)) })
                selection.formIntersection(allRowIDs)
            }
            .onChange(of: model.appFileTrees) { selection.formIntersection(allRowIDs) }
            .sheet(item: $deletion) { request in
                DeletionSheet(
                    title: RussianCopy.deleteApps(count: request.apps.count, bytes: request.apps.reduce(0) { $0 + $1.totalBytes }),
                    warning: nil, keepCopy: nil, confirmDisabledReason: nil,
                    onConfirm: { model.uninstallApps(request.apps, udid: request.udid) })
            }
            .sheet(item: $fileDeletion) { request in
                let files = request.files
                DeletionSheet(
                    title: RussianCopy.deleteFiles(count: files.count, bytes: files.reduce(0) { $0 + $1.size }),
                    warning: nil, keepCopy: $keepCopy,
                    confirmDisabledReason: model.appOperationsUnavailableReason
                        ?? (keepCopy ? model.copyUnavailableReason : nil),
                    onConfirm: {
                        model.deleteAppFiles(
                            bundleID: request.bundleID, nodes: request.nodes, keepCopy: keepCopy, udid: request.udid)
                    })
            }
            .focusedSceneValue(\.deleteAction, deleteAction)
            .onDeleteCommand { if deleteAction.isEnabled { deleteAction.run() } }
            .alert(
                model.appOperationResult?.title ?? "",
                isPresented: Binding(
                    get: { model.appOperationResult != nil },
                    set: { if !$0 { model.appOperationResult = nil } }),
                presenting: model.appOperationResult
            ) { _ in
                Button("OK") { model.appOperationResult = nil }
            } message: { result in
                Text(result.message)
            }
    }

    @ViewBuilder private var content: some View {
        if model.apps.isEmpty && model.appsLoading {
            ProgressView("Читаю список приложений…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = model.appsError, model.apps.isEmpty {
            ContentUnavailableView {
                Label("Приложения не прочитаны", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Повторить") { Task { await model.loadApps() } }
            }
        } else if model.apps.isEmpty && model.appsUDID != nil {
            ContentUnavailableView("На iPhone нет пользовательских приложений", systemImage: "square.grid.2x2")
        } else {
            table
        }
    }

    private var allRowIDs: Set<AppRow.ID> {
        var ids = Set<AppRow.ID>()
        func walk(_ rows: [AppRow]) { for r in rows { ids.insert(r.id); walk(r.children ?? []) } }
        walk(rows)
        return ids
    }

    private var table: some View {
        Table(rows, children: \.children, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("") { row in
                if case .app(let app) = row.kind { AppIconView(model: model, bundleID: app.bundleID) }
            }
            .width(32)
            TableColumn("Название", value: \.name) { row in
                nameCell(row)
            }
            TableColumn("Версия", value: \.version) { row in
                Text(row.version).foregroundStyle(.secondary)
            }
            .width(min: 50, ideal: 70)
            TableColumn("Приложение", value: \.staticBytes) { row in
                if case .app = row.kind { Text(RussianCopy.bytes(row.staticBytes)).monospacedDigit() }
            }
            .width(min: 70, ideal: 90)
            TableColumn("Данные", value: \.dynamicBytes) { row in
                if case .app = row.kind { Text(RussianCopy.bytes(row.dynamicBytes)).monospacedDigit() }
            }
            .width(min: 70, ideal: 90)
            TableColumn("Всего", value: \.totalBytes) { row in
                switch row.kind {
                case .app: Text(RussianCopy.bytes(row.totalBytes)).monospacedDigit().fontWeight(.medium)
                case .node: Text(RussianCopy.bytes(row.totalBytes)).monospacedDigit().foregroundStyle(.secondary)
                default: EmptyView()
                }
            }
            .width(min: 70, ideal: 90)
            TableColumn("Метки") { row in
                if case .app(let app) = row.kind {
                    HStack(spacing: 4) {
                        ForEach(Self.order(labels[app.bundleID] ?? []), id: \.self) { LabelBadge(label: $0) }
                    }
                }
            }
            .width(min: 120, ideal: 200)
        }
    }

    @ViewBuilder private func nameCell(_ row: AppRow) -> some View {
        switch row.kind {
        case .app(let app):
            Text(app.name).lineLimit(1)
        case .node(_, let node):
            Label(node.name, systemImage: node.isDirectory ? "folder" : "doc").lineLimit(1)
        case .loading(let bundleID):
            // Строка появляется только при раскрытии приложения: здесь дерево и читается.
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Читаю файлы…").foregroundStyle(.secondary) }
                .task { await model.loadAppFiles(bundleID) }
        case .failed(let bundleID, let message):
            HStack(spacing: 6) {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).lineLimit(2)
                Button("Повторить") { Task { await model.loadAppFiles(bundleID, force: true) } }
            }
        case .empty:
            Text("Пусто").foregroundStyle(.secondary)
        }
    }

    private static func order(_ set: Set<AppLabel>) -> [AppLabel] {
        [AppLabel.heavy, .bloated, .hasFiles].filter(set.contains)
    }

    private var canDeleteApps: Bool {
        !chosen.isEmpty && chosen.count == selection.count && !busy && model.appOperationsUnavailableReason == nil
    }
    private var canDeleteFiles: Bool {
        chosenFiles != nil && !busy && model.appOperationsUnavailableReason == nil
    }

    private func requestAppDeletion() {
        if let udid = model.deviceInfo?.udid { deletion = AppDeletionRequest(udid: udid, apps: chosen) }
    }

    private func requestFileDeletion() {
        guard let files = chosenFiles, let udid = model.deviceInfo?.udid else { return }
        keepCopy = true
        fileDeletion = AppFilesDeletionRequest(udid: udid, bundleID: files.bundleID, nodes: files.nodes)
    }

    /// ⌘⌫ и ⌫: удаляет то, что выбрано, — приложения или файлы.
    private var deleteAction: ScreenAction {
        let free = deletion == nil && fileDeletion == nil
        return selectionHasApps
            ? ScreenAction(title: "Удалить приложения…", isEnabled: free && canDeleteApps, run: requestAppDeletion)
            : ScreenAction(title: selection.isEmpty ? "Удалить…" : "Удалить файлы…", isEnabled: free && canDeleteFiles, run: requestFileDeletion)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem {
            Button(action: requestAppDeletion) {
                Label("Удалить…", systemImage: "trash")
            }
            .disabled(!canDeleteApps)
            .help(model.appOperationsUnavailableReason ?? "Удалить выбранные приложения с iPhone")
        }
        ToolbarItem {
            Button {
                if let files = chosenFiles { model.exportAppFiles(bundleID: files.bundleID, nodes: files.nodes) }
            } label: {
                Label("Скачать файлы", systemImage: "square.and.arrow.down")
            }
            .disabled(chosenFiles == nil || busy || model.exportDisabledReason != nil)
            .help(model.exportDisabledReason ?? "Скопировать выбранные файлы на диск со сверкой")
        }
        ToolbarItem {
            Button(action: requestFileDeletion) {
                Label("Удалить файлы…", systemImage: "trash.slash")
            }
            .disabled(!canDeleteFiles)
            .help(model.appOperationsUnavailableReason ?? "Удалить выбранные файлы с iPhone")
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let op = model.appOperation {
                ProgressView().controlSize(.small)
                Text("\(op)…")
                Button("Отменить") { model.cancelAppOperation() }
            } else if model.appsLoading {
                ProgressView().controlSize(.small)
                Text("Обновляю список…")
            }
            Spacer()
            if let reason = model.appOperationsUnavailableReason {
                Text(reason).foregroundStyle(.orange)
            }
            let picked = chosen
            if !picked.isEmpty {
                Text("Выбрано: \(picked.count), " + RussianCopy.bytes(picked.reduce(0) { $0 + $1.totalBytes }))
                    .fontWeight(.medium)
            }
            Text("\(model.apps.count) \(RussianCopy.plural(model.apps.count, "приложение", "приложения", "приложений")), "
                + RussianCopy.bytes(model.apps.reduce(0) { $0 + $1.totalBytes }))
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

private struct LabelBadge: View {
    let label: AppLabel

    private var text: String {
        switch label {
        case .heavy: "тяжёлое"
        case .bloated: "разрослось"
        case .hasFiles: "есть файлы"
        }
    }

    private var color: Color {
        switch label {
        case .heavy: .orange
        case .bloated: .red
        case .hasFiles: .blue
        }
    }

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

/// Иконка 24×24; до загрузки или при сбое — системная заглушка.
private struct AppIconView: View {
    let model: AppModel
    let bundleID: String

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "app.dashed").foregroundStyle(.secondary)
            }
        }
        .frame(width: 24, height: 24)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .task(id: bundleID) {
            image = model.appIcons.cached(bundleID)
            guard image == nil, let udid = model.deviceInfo?.udid else { return }
            image = await model.appIcons.load(bundleID, udid: udid)
        }
    }
}
