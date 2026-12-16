import AppKit
import ChirayomiCore
import ScreenCaptureKit

/// One still picture around the pointer. There's no stream: nothing is captured unless the scan key is held.
@MainActor
final class Capture {
    struct Shot {
        var image: CGImage
        /// In global points from the top left of the main display, as the pointer's position is given.
        var rect: CGRect
    }

    static let size = CGSize(width: 1200, height: 260)
    private var content: SCShareableContent?

    func shot(around point: CGPoint) async throws -> Shot {
        var display = CGDirectDisplayID()
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count > 0 else { throw ServiceError("No display at the pointer") }
        let bounds = CGDisplayBounds(display)
        let size = CGSize(width: min(Self.size.width, bounds.width), height: min(Self.size.height, bounds.height))
        let rect = CGRect(x: min(max(point.x - size.width / 2, bounds.minX), bounds.maxX - size.width).rounded(),
                          y: min(max(point.y - size.height / 2, bounds.minY), bounds.maxY - size.height).rounded(),
                          width: size.width, height: size.height)
        let (target, own) = try await source(for: display)
        let scale = CGDisplayCopyDisplayMode(display).map { CGFloat($0.pixelWidth) / CGFloat($0.width) } ?? 2
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        configuration.width = Int(size.width * scale)
        configuration.height = Int(size.height * scale)
        configuration.showsCursor = false
        let filter = SCContentFilter(display: target, excludingApplications: [own], exceptingWindows: [])
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return Shot(image: image, rect: rect)
    }

    /// The display, and this app, whose popup must not be read. The list is slow to get, so it's kept.
    private func source(for display: CGDirectDisplayID) async throws -> (SCDisplay, SCRunningApplication) {
        func find(_ content: SCShareableContent?) -> (SCDisplay, SCRunningApplication)? {
            guard let target = content?.displays.first(where: { $0.displayID == display }),
                  let own = content?.applications.first(where: { $0.processID == getpid() }) else { return nil }
            return (target, own)
        }
        if let found = find(content) { return found }
        content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let found = find(content) else { throw ServiceError("The screen can’t be captured right now") }
        return found
    }
}

/// The window under a point.
struct WindowUnderPointer {
    var app: String
    var title: String
    var bundleID: String?

    init?(at point: CGPoint) {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let window = list.first { window in
            guard window[kCGWindowLayer as String] as? Int == 0, window[kCGWindowOwnerPID as String] as? pid_t != getpid(),
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            return rect.contains(point)
        }
        guard let window, let pid = window[kCGWindowOwnerPID as String] as? pid_t else { return nil }
        app = window[kCGWindowOwnerName as String] as? String ?? ""
        title = window[kCGWindowName as String] as? String ?? ""
        bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    var documentTitle: String { title.isEmpty ? app : title }
}
