import AppKit
import WipeCore

/// Ячейка сетки фото: превью, вид (видео, Live Photo), размер, отметка «уже на диске» и кружок выбора.
final class PhotoGridCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("PhotoGridCell")
    static let captionHeight: CGFloat = 20

    private var loading: Task<Void, Never>?
    private var cell: PhotoCellView { view as! PhotoCellView }

    override func loadView() { view = PhotoCellView() }

    override var isSelected: Bool { didSet { cell.isSelected = isSelected } }
    override var highlightState: NSCollectionViewItem.HighlightState {
        didSet { cell.isSelected = highlightState == .forSelection || (isSelected && highlightState != .forDeselection) }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loading?.cancel()
        loading = nil
        cell.image = nil
    }

    func show(_ unit: PhotoUnit, status: ExportStatus?, pixels: Int, loader: ThumbnailLoader, source: (any PhotoSource)?) {
        cell.show(unit, status: status)
        loadImage(unit.lead, pixels: pixels, loader: loader, source: source)
    }

    func updateStatus(_ unit: PhotoUnit, _ status: ExportStatus?) { cell.show(unit, status: status) }

    func loadImage(_ item: PhotoItem, pixels: Int, loader: ThumbnailLoader, source: (any PhotoSource)?) {
        loading?.cancel()
        if let hit = loader.cached(item, maxPixel: pixels) {
            cell.image = hit
            return
        }
        // Пока грузится крупное, видно мелкое.
        cell.image = loader.cached(item)
        guard let source else { return }
        loading = Task { [weak self] in
            let image = await loader.load(item, from: source, maxPixel: pixels)
            guard !Task.isCancelled, let image else { return }
            self?.cell.image = image
        }
    }

    /// Попал ли клик (в координатах ячейки) в кружок выбора.
    func isSelectionMark(at point: NSPoint) -> Bool { cell.markFrame.insetBy(dx: -4, dy: -4).contains(point) }
}

private final class PhotoCellView: NSView {
    private let picture = CALayer()
    private let placeholder = NSImageView()
    private let kindLabel = NSTextField(labelWithString: "")
    private let statusIcon = NSImageView()
    private let mark = NSImageView()
    private let caption = NSTextField(labelWithString: "")
    private var hovered = false { didSet { refresh() } }
    private var dimmed = false

    var isSelected = false { didSet { if isSelected != oldValue { refresh() } } }
    var image: CGImage? {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.contents = image
            CATransaction.commit()
            placeholder.isHidden = image != nil
        }
    }

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        picture.contentsGravity = .resizeAspectFill
        picture.masksToBounds = true
        picture.cornerRadius = 6
        layer?.addSublayer(picture)
        placeholder.contentTintColor = .tertiaryLabelColor
        placeholder.symbolConfiguration = .init(pointSize: 26, weight: .regular)
        for label in [kindLabel, caption] { label.lineBreakMode = .byTruncatingTail }
        kindLabel.font = .systemFont(ofSize: 10, weight: .bold)
        kindLabel.textColor = .white
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 2
        shadow.shadowColor = .black.withAlphaComponent(0.7)
        kindLabel.shadow = shadow
        caption.font = .systemFont(ofSize: 11)
        caption.textColor = .secondaryLabelColor
        caption.alignment = .center
        for v in [placeholder, kindLabel, statusIcon, mark, caption] as [NSView] {
            v.wantsLayer = true
            addSubview(v)
        }
        mark.shadow = shadow
        statusIcon.shadow = shadow
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ unit: PhotoUnit, status: ExportStatus?) {
        let item = unit.lead
        let size = RussianCopy.bytes(unit.bytes)
        caption.stringValue = size
        placeholder.image = NSImage(systemSymbolName: item.kind == .video ? "video" : "photo", accessibilityDescription: nil)
        kindLabel.attributedStringValue = Self.kind(item)
        let word: String
        switch status {
        case .onDisk(let url)?:
            word = ", уже есть на диске"
            toolTip = "\(item.key.name)\nУже есть: \(url.path)"
            statusIcon.image = Self.symbol("internaldrive.fill", .white, .systemGreen)
        case .looksLike(let url)?:
            word = ", похожее есть на диске"
            toolTip = "\(item.key.name)\nПохоже на: \(url.path)"
            statusIcon.image = Self.symbol("equal.circle.fill", .white, .systemOrange)
        case .new?, nil:
            word = ""
            toolTip = item.key.name
            statusIcon.image = nil
        }
        if case .onDisk? = status { dimmed = true } else { dimmed = false }
        setAccessibilityLabel("\(item.key.name), \(size)\(word)")
        refresh()
    }

    private static func symbol(_ name: String, _ colors: NSColor...) -> NSImage? {
        let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        return base?.withSymbolConfiguration(
            .init(pointSize: 15, weight: .semibold).applying(.init(paletteColors: name.hasSuffix("circle.fill") ? colors : [colors.last!])))
    }

    private static func kind(_ item: PhotoItem) -> NSAttributedString {
        let symbol: String, text: String
        switch item.kind {
        case .photo: return NSAttributedString()
        case .livePhoto: (symbol, text) = ("livephoto", "")
        case .video:
            symbol = "video.fill"
            text = item.durationSeconds.map { " " + String(format: "%d:%02d", Int($0.rounded()) / 60, Int($0.rounded()) % 60) } ?? ""
        }
        let attachment = NSTextAttachment()
        attachment.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .bold).applying(.init(paletteColors: [.white])))
        let result = NSMutableAttributedString(attachment: attachment)
        result.append(NSAttributedString(string: text))
        result.addAttributes(
            [.font: NSFont.systemFont(ofSize: 10, weight: .bold), .foregroundColor: NSColor.white],
            range: NSRange(location: 0, length: result.length))
        return result
    }

    private var pictureFrame: NSRect {
        NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - PhotoGridCell.captionHeight))
    }
    var markFrame: NSRect { NSRect(x: bounds.width - 28, y: 6, width: 22, height: 22) }

    override func layout() {
        super.layout()
        let p = pictureFrame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = p
        CATransaction.commit()
        placeholder.frame = NSRect(x: p.midX - 20, y: p.midY - 20, width: 40, height: 40)
        kindLabel.frame = NSRect(x: 6, y: p.maxY - 20, width: max(0, p.width - 34), height: 15)
        statusIcon.frame = NSRect(x: p.maxX - 26, y: p.maxY - 26, width: 20, height: 20)
        mark.frame = markFrame
        caption.frame = NSRect(x: 0, y: p.maxY + 3, width: bounds.width, height: 15)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private func refresh() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.backgroundColor = NSColor.quaternaryLabelColor.cgColor
            picture.borderColor = NSColor.controlAccentColor.cgColor
            picture.borderWidth = isSelected ? 4 : 0
            picture.opacity = dimmed && !isSelected ? 0.45 : 1
            CATransaction.commit()
        }
        mark.isHidden = !isSelected && !hovered
        mark.image = isSelected
            ? Self.symbol("checkmark.circle.fill", .white, .controlAccentColor)
            : NSImage(systemSymbolName: "circle", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold).applying(.init(paletteColors: [.white])))
        setAccessibilitySelected(isSelected)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
}

/// Заголовок раздела: «Декабрь 2026 · 214 фото · 12,1 ГБ» и «Выделить».
final class PhotoGridHeader: NSVisualEffectView, NSCollectionViewElement {
    static let identifier = NSUserInterfaceItemIdentifier("PhotoGridHeader")
    static let height: CGFloat = 34

    private let title = NSTextField(labelWithString: "")
    private let button = NSButton(title: "Выделить", target: nil, action: nil)
    private var onToggle: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .contentBackground
        blendingMode = .withinWindow
        title.lineBreakMode = .byTruncatingTail
        button.bezelStyle = .accessoryBarAction
        button.target = self
        button.action = #selector(toggle)
        for v in [title, button] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -8),
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ section: PhotoSection, onToggle: @escaping () -> Void) {
        self.onToggle = onToggle
        let text = NSMutableAttributedString(
            string: section.title, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)])
        text.append(NSAttributedString(
            string: "  \(section.units.count) фото · \(RussianCopy.bytes(section.bytes))",
            attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]))
        title.attributedStringValue = text
    }

    func setAllSelected(_ all: Bool) { button.title = all ? "Снять" : "Выделить" }

    @objc private func toggle() { onToggle?() }
}
