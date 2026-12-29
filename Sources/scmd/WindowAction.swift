import CoreGraphics

/// Ported from SuperCmd's `WindowAction` / `WindowManager.targetFrame`.
/// Switching desktops without a window is `scmd desktop`.
enum WindowAction: String, CaseIterable {
    case leftHalf = "left-half", rightHalf = "right-half", centerHalf = "center-half"
    case topHalf = "top-half", bottomHalf = "bottom-half"
    case topLeft = "top-left", topRight = "top-right"
    case bottomLeft = "bottom-left", bottomRight = "bottom-right"
    case firstThird = "first-third", centerThird = "center-third", lastThird = "last-third"
    case firstTwoThirds = "first-two-thirds", centerTwoThirds = "center-two-thirds"
    case lastTwoThirds = "last-two-thirds"
    case fill, zoom, maximize, minimize, fullscreen
    case almostMaximize = "almost-maximize", maximizeHeight = "maximize-height"
    case center, restore, smaller, larger
    case moveLeft = "move-left", moveRight = "move-right", moveUp = "move-up", moveDown = "move-down"
    case nextDisplay = "next-display", previousDisplay = "previous-display"
    case nextDesktop = "next-desktop", previousDesktop = "previous-desktop"
    /// Brings a window to the front without moving it.
    case focus

    private static let shortNames: [String: WindowAction] = [
        "left": .leftHalf, "right": .rightHalf, "top": .topHalf, "bottom": .bottomHalf,
        "max": .maximize, "makesmaller": .smaller, "makelarger": .larger,
        "togglefullscreen": .fullscreen, "prevdisplay": .previousDisplay,
        "movetonextdisplay": .nextDisplay, "movetopreviousdisplay": .previousDisplay,
        "nextspace": .nextDesktop, "movetonextspace": .nextDesktop,
        "previousspace": .previousDesktop, "movetopreviousspace": .previousDesktop,
    ]

    init?(name: String) {
        let key = normalized(name)
        guard let action = Self.shortNames[key]
            ?? Self.allCases.first(where: { normalized($0.rawValue) == key }) else { return nil }
        self = action
    }

    /// The frame this action gives a window, or nil for actions that aren't
    /// a frame on the current screen. Cocoa coordinates: y grows up.
    func frame(current: CGRect, visible: CGRect, fillMargin: CGFloat = 0) -> CGRect? {
        /// `row` 0 is the top row.
        func tile(columns: Int = 1, column: Int = 0, span: Int = 1, rows: Int = 1, row: Int = 0) -> CGRect {
            let width = visible.width / CGFloat(columns), height = visible.height / CGFloat(rows)
            return CGRect(
                x: visible.minX + CGFloat(column) * width,
                y: visible.maxY - CGFloat(row + 1) * height,
                width: CGFloat(span) * width, height: height
            )
        }
        func centered(_ size: CGSize) -> CGRect {
            CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                   width: size.width, height: size.height)
        }
        let step: CGFloat = 30

        switch self {
        case .leftHalf: return tile(columns: 2)
        case .rightHalf: return tile(columns: 2, column: 1)
        case .centerHalf: return centered(tile(columns: 2).size)
        case .topHalf: return tile(rows: 2)
        case .bottomHalf: return tile(rows: 2, row: 1)
        case .topLeft: return tile(columns: 2, rows: 2)
        case .topRight: return tile(columns: 2, column: 1, rows: 2)
        case .bottomLeft: return tile(columns: 2, rows: 2, row: 1)
        case .bottomRight: return tile(columns: 2, column: 1, rows: 2, row: 1)
        case .firstThird: return tile(columns: 3)
        case .centerThird: return tile(columns: 3, column: 1)
        case .lastThird: return tile(columns: 3, column: 2)
        case .firstTwoThirds: return tile(columns: 3, span: 2)
        case .centerTwoThirds: return centered(tile(columns: 3, span: 2).size)
        case .lastTwoThirds: return tile(columns: 3, column: 1, span: 2)
        case .maximize: return visible
        case .fill: return visible.insetBy(dx: fillMargin, dy: fillMargin)
        case .almostMaximize: return visible.insetBy(dx: visible.width * 0.05, dy: visible.height * 0.05)
        case .maximizeHeight:
            return CGRect(x: current.minX, y: visible.minY, width: current.width, height: visible.height)
        case .center: return centered(current.size)
        case .smaller:
            let width = max(current.width - step, 200), height = max(current.height - step, 200)
            return CGRect(x: current.midX - width / 2, y: current.midY - height / 2, width: width, height: height)
        case .larger:
            let width = min(current.width + step, visible.width)
            let height = min(current.height + step, visible.height)
            return CGRect(x: max(visible.minX, current.midX - width / 2),
                          y: max(visible.minY, current.midY - height / 2), width: width, height: height)
        case .moveLeft: return current.offsetBy(dx: -step, dy: 0)
        case .moveRight: return current.offsetBy(dx: step, dy: 0)
        case .moveUp: return current.offsetBy(dx: 0, dy: step)
        case .moveDown: return current.offsetBy(dx: 0, dy: -step)
        case .zoom, .minimize, .fullscreen, .restore, .nextDisplay, .previousDisplay,
             .nextDesktop, .previousDesktop, .focus: return nil
        }
    }

    /// Scales a frame from one display's visible area to another's, keeping
    /// it fully inside the target.
    static func displayMoveFrame(current: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
        guard source.width > 0, source.height > 0 else { return target }
        let scaleX = target.width / source.width, scaleY = target.height / source.height
        let width = min(current.width * scaleX, target.width)
        let height = min(current.height * scaleY, target.height)
        let x = target.minX + (current.minX - source.minX) * scaleX
        let y = target.minY + (current.minY - source.minY) * scaleY
        return CGRect(x: min(max(x, target.minX), target.maxX - width),
                      y: min(max(y, target.minY), target.maxY - height), width: width, height: height)
    }
}
