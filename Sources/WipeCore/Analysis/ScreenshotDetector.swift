import Foundation

public enum ScreenshotDetector {
    /// Размеры экранов iPhone в портрете [ширина, высота].
    public static let iPhoneScreenPixels: Set<[Int]> = [
        [750, 1334], [828, 1792], [1080, 1920], [1242, 2208], [1125, 2436], [1242, 2688],
        [1080, 2340], [1170, 2532], [1284, 2778], [1179, 2556], [1290, 2796], [1206, 2622], [1320, 2868],
    ]

    /// PNG с размером экрана iPhone (в любой ориентации).
    public static func isScreenshot(_ item: PhotoItem) -> Bool {
        guard item.uti == "public.png" else { return false }
        let w = min(item.pixelWidth, item.pixelHeight), h = max(item.pixelWidth, item.pixelHeight)
        return iPhoneScreenPixels.contains([w, h])
    }
}
