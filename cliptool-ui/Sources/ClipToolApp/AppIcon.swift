import AppKit

enum AppIcon {
    static func install() {
        guard
            let url = Bundle.module.url(forResource: "AppIcon", withExtension: "png"),
            let image = NSImage(contentsOf: url)
        else { return }
        image.size = NSSize(width: 256, height: 256)
        NSApplication.shared.applicationIconImage = image
    }
}
