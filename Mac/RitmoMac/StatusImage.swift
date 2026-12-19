import AppKit
import QuotaCore
import RitmoUI

struct StatusImage {
    let providers: [ProviderSummary]
    let compact: Bool
    var demo = false
    struct Slot: Equatable {
        let symbol: CGRect
        let percentage: CGRect?
        let meter: CGRect
        let alert: CGRect

        init(x: CGFloat, compact: Bool, demo: Bool) {
            if demo {
                symbol = CGRect(x: x, y: 0, width: 10, height: 18)
                percentage = compact ? nil : CGRect(x: symbol.maxX, y: 0, width: 31, height: 18)
                meter = CGRect(x: (percentage?.maxX ?? symbol.maxX) + 1,
                               y: 6, width: compact ? 11 : 15, height: 6)
                alert = CGRect(x: meter.maxX + 1, y: 0, width: 8, height: 18)
                return
            }
            symbol = CGRect(x: x + 1, y: 0, width: 13, height: 18)
            percentage = compact ? nil : CGRect(x: symbol.maxX, y: 0, width: 32, height: 18)
            meter = CGRect(x: (percentage?.maxX ?? symbol.maxX) + (compact ? 1 : 2),
                           y: 6, width: compact ? 16 : 18, height: 6)
            alert = CGRect(x: meter.maxX + 1, y: 0, width: 10, height: 18)
        }
    }

    var badge: CGRect? { demo ? CGRect(x: 1, y: 2, width: 29, height: 14) : nil }
    private var inset: CGFloat { demo ? 33 : 0 }
    var slotWidth: CGFloat { Slot(x: 0, compact: compact, demo: demo).alert.maxX + 1 }
    var width: CGFloat { inset + CGFloat(providers.count) * slotWidth + 6 }

    func slot(at index: Int) -> Slot {
        Slot(x: inset + CGFloat(index) * slotWidth, compact: compact, demo: demo)
    }

    static func tint(_ provider: Provider, dark: Bool, increased: Bool) -> NSColor {
        if dark {
            let color = NSColor(provider.tint)
            return increased ? color.blended(withFraction: 0.4, of: .white) ?? .white : color
        }
        let color: NSColor
        switch provider {
        case .claude: color = NSColor(srgbRed: 0.62, green: 0.23, blue: 0.05, alpha: 1)
        case .codex: color = NSColor(srgbRed: 0.10, green: 0.31, blue: 0.67, alpha: 1)
        case .antigravity: color = NSColor(srgbRed: 0, green: 0.38, blue: 0.29, alpha: 1)
        }
        return increased ? color.blended(withFraction: 0.4, of: .black) ?? .black : color
    }

    func image(selected: Bool, increased: Bool = false) -> NSImage {
        let size = NSSize(width: width - 6, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            // A highlighted status button has a translucent selection over the bar.
            let ink: NSColor = selected || increased ? (dark ? .white : .black) : .labelColor
            if let badge {
                let fill: NSColor = dark ? .white : .black
                fill.setFill()
                NSBezierPath(roundedRect: badge, xRadius: 3, yRadius: 3).fill()
                draw("DEMO", in: badge.insetBy(dx: 1, dy: 0), size: 8.5, color: dark ? .black : .white)
            }
            for (index, provider) in providers.enumerated() {
                let slot = slot(at: index)
                draw(provider.id.weekly.symbol, in: slot.symbol, size: 12, color: ink)
                if let box = slot.percentage {
                    draw(provider.weekly?.percentage ?? "—", in: box, size: 10.5, color: ink, trailing: true)
                }
                let tint = Self.tint(provider.id, dark: dark, increased: increased)
                drawMeter(provider, in: slot.meter, ink: ink, tint: tint)
                if let alert = provider.alert {
                    draw(alert.rawValue, in: slot.alert, size: 11, color: ink)
                }
            }
            return true
        }
        image.cacheMode = .never
        return image
    }

    private func draw(_ string: String, in box: CGRect, size: CGFloat, color: NSColor, trailing: Bool = false) {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold),
            .foregroundColor: color,
        ]
        let width = string.size(withAttributes: attributes).width
        if width > box.width {
            attributes[.font] = NSFont.monospacedDigitSystemFont(ofSize: size * box.width / width, weight: .semibold)
        }
        let bounds = string.size(withAttributes: attributes)
        let x = trailing ? box.maxX - bounds.width : box.midX - bounds.width / 2
        string.draw(at: NSPoint(x: x, y: box.midY - bounds.height / 2), withAttributes: attributes)
    }

    private func drawMeter(_ provider: ProviderSummary, in rect: NSRect, ink: NSColor, tint: NSColor) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
        ink.withAlphaComponent(0.23).setFill()
        path.fill()
        guard let mean = provider.weekly else { return }
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        tint.setFill()
        NSRect(x: rect.minX, y: rect.minY, width: (rect.width * mean.remaining).rounded(),
               height: rect.height).fill()
        NSGraphicsContext.restoreGraphicsState()
        if let ideal = mean.ideal {
            let x = min(rect.maxX - 2, max(rect.minX, (rect.minX + rect.width * ideal - 1).rounded()))
            let mark = NSRect(x: x, y: rect.minY - 1, width: 2, height: rect.height + 2)
            NSColor.black.withAlphaComponent(0.85).setFill()
            mark.insetBy(dx: -1, dy: -1).fill()
            NSColor.white.setFill()
            mark.fill()
        }
    }
}
