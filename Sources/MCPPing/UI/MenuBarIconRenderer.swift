import AppKit

public enum MenuBarIconRenderer {
    /// Creates the macOS menu bar icon.
    /// - When `activeAlertCount == 0`: returns a crisp monochrome template vector icon (`isTemplate = true`)
    ///   depicting stacked cards with a pulse waveform so macOS adapts automatically to light/dark menu bars.
    /// - When `activeAlertCount > 0`: renders the stacked-card glyph with an active glowing cyan/coral indicator dot
    ///   so the user immediately sees in the menu bar that notifications are waiting.
    public static func makeIcon(activeAlertCount: Int) -> NSImage {
        let hasAlerts = activeAlertCount > 0
        let size = NSSize(width: 20, height: 18)

        let image = NSImage(size: size, flipped: false) { rect in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.setShouldAntialias(true)

            let strokeColor: NSColor = hasAlerts ? NSColor.labelColor : NSColor.black

            // Back stacked card edge (peeking top)
            let backRect = NSRect(x: 4.5, y: 12.8, width: 11.0, height: 3.0)
            let backPath = NSBezierPath()
            backPath.move(to: NSPoint(x: backRect.minX, y: 12.4))
            backPath.line(to: NSPoint(x: backRect.minX, y: 14.0))
            backPath.curve(
                to: NSPoint(x: backRect.minX + 1.6, y: 15.5),
                controlPoint1: NSPoint(x: backRect.minX, y: 15.0),
                controlPoint2: NSPoint(x: backRect.minX + 0.7, y: 15.5)
            )
            backPath.line(to: NSPoint(x: backRect.maxX - 1.6, y: 15.5))
            backPath.curve(
                to: NSPoint(x: backRect.maxX, y: 14.0),
                controlPoint1: NSPoint(x: backRect.maxX - 0.7, y: 15.5),
                controlPoint2: NSPoint(x: backRect.maxX, y: 15.0)
            )
            backPath.line(to: NSPoint(x: backRect.maxX, y: 12.4))
            backPath.lineWidth = 1.15
            backPath.lineCapStyle = .round
            strokeColor.withAlphaComponent(hasAlerts ? 0.55 : 0.48).setStroke()
            backPath.stroke()

            // Middle stacked card edge
            let midRect = NSRect(x: 3.2, y: 10.5, width: 13.6, height: 3.0)
            let midPath = NSBezierPath()
            midPath.move(to: NSPoint(x: midRect.minX, y: 10.4))
            midPath.line(to: NSPoint(x: midRect.minX, y: 11.9))
            midPath.curve(
                to: NSPoint(x: midRect.minX + 1.7, y: 13.3),
                controlPoint1: NSPoint(x: midRect.minX, y: 12.8),
                controlPoint2: NSPoint(x: midRect.minX + 0.8, y: 13.3)
            )
            midPath.line(to: NSPoint(x: midRect.maxX - 1.7, y: 13.3))
            midPath.curve(
                to: NSPoint(x: midRect.maxX, y: 11.9),
                controlPoint1: NSPoint(x: midRect.maxX - 0.8, y: 13.3),
                controlPoint2: NSPoint(x: midRect.maxX, y: 12.8)
            )
            midPath.line(to: NSPoint(x: midRect.maxX, y: 10.4))
            midPath.lineWidth = 1.25
            midPath.lineCapStyle = .round
            strokeColor.withAlphaComponent(hasAlerts ? 0.78 : 0.70).setStroke()
            midPath.stroke()

            // Front card body
            let frontRect = NSRect(x: 1.8, y: 2.0, width: 16.4, height: 9.2)
            let frontPath = NSBezierPath(roundedRect: frontRect, xRadius: 2.6, yRadius: 2.6)
            frontPath.lineWidth = 1.45
            if hasAlerts {
                NSColor(calibratedRed: 0.16, green: 0.83, blue: 0.95, alpha: 0.20).setFill()
                frontPath.fill()
            }
            strokeColor.setStroke()
            frontPath.stroke()

            // Center pulse/ping waveform inside front card
            let pulse = NSBezierPath()
            let midY: CGFloat = 6.6
            pulse.move(to: NSPoint(x: 4.6, y: midY))
            pulse.line(to: NSPoint(x: 7.0, y: midY))
            pulse.line(to: NSPoint(x: 8.3, y: midY + 2.4))
            pulse.line(to: NSPoint(x: 10.1, y: midY - 2.6))
            pulse.line(to: NSPoint(x: 11.6, y: midY + 1.5))
            pulse.line(to: NSPoint(x: 12.7, y: midY))
            pulse.line(to: NSPoint(x: 15.2, y: midY))
            pulse.lineWidth = 1.35
            pulse.lineCapStyle = .round
            pulse.lineJoinStyle = .round
            if hasAlerts {
                NSColor(calibratedRed: 0.14, green: 0.82, blue: 0.96, alpha: 1.0).setStroke()
            } else {
                strokeColor.setStroke()
            }
            pulse.stroke()

            // Active notification badge dot at top-right when notifications are present
            if hasAlerts {
                let dotCenter = NSPoint(x: 16.6, y: 13.8)
                let haloRect = NSRect(x: dotCenter.x - 3.6, y: dotCenter.y - 3.6, width: 7.2, height: 7.2)
                let dotRect = NSRect(x: dotCenter.x - 2.5, y: dotCenter.y - 2.5, width: 5.0, height: 5.0)

                // Contrast cutout ring so badge pops cleanly over the card strokes
                NSColor.windowBackgroundColor.withAlphaComponent(0.9).setFill()
                NSBezierPath(ovalIn: haloRect).fill()

                // Vibrant glowing cyan-amber alert indicator dot
                NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.28, alpha: 1.0).setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }

            return true
        }

        image.isTemplate = !hasAlerts
        return image
    }
}
