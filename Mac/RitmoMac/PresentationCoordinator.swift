import Foundation
import QuotaCore

struct PresentationCoordinator {
    enum Surface { case popover, window }
    struct Request: Equatable {
        let surface: Surface
        let row: QuotaRow.ID?
        var provider: Provider?
        var fromWidget = false
    }

    var snapshot: QuotaSnapshot
    private var ready = false
    private var pendingURL: URL?
    private var fromWidget = false

    mutating func open(_ url: URL, hasAnchor: Bool) -> Request? {
        guard url.scheme == QuotaSnapshot.summaryURL.scheme else { return nil }
        pendingURL = url
        fromWidget = true
        return resolve(hasAnchor: hasAnchor)
    }

    mutating func reopen(hasAnchor: Bool) -> Request? {
        if pendingURL == nil { pendingURL = QuotaSnapshot.summaryURL }
        return resolve(hasAnchor: hasAnchor)
    }

    mutating func statusItemReady(hasAnchor: Bool) -> Request? {
        ready = true
        return resolve(hasAnchor: hasAnchor)
    }

    private mutating func resolve(hasAnchor: Bool) -> Request? {
        guard ready, let url = pendingURL else { return nil }
        pendingURL = nil
        defer { fromWidget = false }
        return Request(surface: hasAnchor ? .popover : .window, row: snapshot.rowID(for: url),
                       provider: snapshot.provider(for: url), fromWidget: fromWidget)
    }
}

func visibleAnchor(_ frame: CGRect, screen: CGRect, left: CGRect?, right: CGRect?) -> Bool {
    guard !frame.isEmpty, screen.intersects(frame) else { return false }
    // Each auxiliary area touches its outer screen edge and the top edge.
    // Normalize using those edges, including when both coordinate spaces overlap.
    func normalize(_ area: CGRect?, leftEdge: Bool) -> CGRect? {
        guard let area, !area.isEmpty else { return nil }
        let translated = area.offsetBy(dx: screen.minX, dy: screen.minY)
        func distance(_ rect: CGRect) -> CGFloat {
            abs(rect.maxY - screen.maxY) +
                abs(leftEdge ? rect.minX - screen.minX : rect.maxX - screen.maxX)
        }
        return distance(translated) < distance(area) ? translated : area
    }
    let areas = [normalize(left, leftEdge: true), normalize(right, leftEdge: false)].compactMap { $0 }
    guard let bottom = areas.map(\.minY).min(), frame.maxY > bottom else { return true }
    let strip = CGRect(x: screen.minX, y: bottom, width: screen.width, height: screen.maxY - bottom)
    let top = frame.intersection(strip)
    return areas.contains { $0.contains(top) }
}
