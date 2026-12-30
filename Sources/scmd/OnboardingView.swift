import SwiftUI

struct OnboardingView: View {
    @Bindable var model: Onboarding

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                switch model.page {
                case .start: start
                case .permissions: permissions
                case .ready: ready
                }
            }
            .frame(width: 560, height: 420)

            HStack(spacing: 4) {
                ForEach(Onboarding.Page.allCases, id: \.rawValue) { step in
                    Rectangle()
                        .fill(step.rawValue <= model.page.rawValue ? Ink.red : Ink.edge)
                        .frame(width: 14, height: 4)
                }
            }
            .padding(20)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(model.page.rawValue + 1) of \(Onboarding.Page.allCases.count)")
        }
        .font(.system(size: 14, design: .monospaced))
        .foregroundStyle(Ink.paper)
        .background(Ink.night)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private var start: some View {
        VStack(spacing: 0) {
            AgentMark(pixel: 2)
                .padding(.bottom, 18)
            Wordmark()
                .accessibilityAddTraits(.isHeader)
            Text("Supercharge your AI agent's computer use")
                .font(.system(size: 17, weight: .medium, design: .monospaced))
                .padding(.top, 24)
            advance("Get started")
                .padding(.top, 32)
            HStack(spacing: 0) {
                Text("by ")
                SwiftUI.Link(destination: URL(string: "https://supercmd.sh")!) {
                    Text("SuperCmd").underline().foregroundStyle(Ink.paper)
                }
                .pointerStyle(.link)
            }
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(Ink.muted)
            .padding(.top, 20)
        }
        .padding(.top, 20)
    }

    private var sparks: some View {
        let star = Sprite(["...#...", "...#...", "..###..", "#######", "..###..", "...#...", "...#..."], pixel: 2)
        return ZStack {
            star.offset(x: -74, y: -12)
            star.foregroundStyle(Ink.red).offset(x: 72, y: 12)
            star.foregroundStyle(Ink.bright).offset(x: 92, y: -22)
            Ink.bright.frame(width: 4, height: 4).offset(x: -96, y: 10)
            Ink.red.frame(width: 6, height: 6).offset(x: -56, y: 24)
            Ink.paper.frame(width: 4, height: 4).offset(x: 54, y: -26)
        }
        .accessibilityHidden(true)
    }

    private var permissions: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                AgentMark(pixel: 1)
                Lettering("PERMISSIONS").accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding(.bottom, 14)

            ForEach(Onboarding.Permission.allCases) { permission in
                Ink.rule.frame(height: 1)
                permissionRow(permission)
            }
            Ink.rule.frame(height: 1)
            HStack {
                Button("Back", action: model.back)
                    .buttonStyle(ConsoleButton(.quiet))
                    .keyboardShortcut(.cancelAction)
                Spacer()
                advance(model.isReady ? "Next" : "Skip for now", quiet: !model.isReady)
            }
            .padding(.top, 24)
        }
        .padding(.horizontal, 40)
        .padding(.top, 24)
        .disabled(model.asking != nil)
    }

    private func permissionRow(_ permission: Onboarding.Permission) -> some View {
        let status = model.status(permission)
        return HStack(spacing: 12) {
            Sprite(permission.icon, pixel: 2)
                .foregroundStyle(permission.isOptional ? Ink.muted : Ink.bright)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(permission.title)
                    .fontWeight(permission.isOptional ? .medium : .bold)
                    .foregroundStyle(permission.isOptional ? Ink.muted : Ink.paper)
                Text(permission.detail)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Ink.muted)
            }
            Spacer(minLength: 0)
            if status == .allowed {
                Sprite(Sprite.check, pixel: 3)
                    .foregroundStyle(Ink.bright)
                    .padding(.trailing, 12)
                    .accessibilityLabel("Allowed")
            } else {
                let title = status == .denied ? "Open Settings" : "Allow"
                Button(title) { model.request(permission) }
                    .buttonStyle(ConsoleButton(permission.isOptional ? .quiet : .secondary))
                    .accessibilityLabel("\(title) for \(permission.title)")
            }
        }
        .frame(height: 74)
        .accessibilityElement(children: .contain)
    }

    private func advance(_ title: String, quiet: Bool = false) -> some View {
        Button(action: model.next) {
            HStack(spacing: 14) {
                Text(title)
                Sprite(Sprite.enter, pixel: 2).accessibilityHidden(true)
            }
        }
        .buttonStyle(ConsoleButton(quiet ? .quiet : .primary))
        .keyboardShortcut(.defaultAction)
    }

    private var ready: some View {
        VStack(spacing: 0) {
            AgentMark(pixel: 2)
                .background { if model.hasShortcut { sparks } }
                .padding(.bottom, 14)
            Lettering(model.hasShortcut ? "READY!" : "SHORTCUT BUSY")
                .accessibilityAddTraits(.isHeader)
            if !model.hasShortcut {
                Text("Something else is using Control+Shift+Space, such as\nscmd bar in a terminal. Quit it and reopen scmd.")
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Ink.bright)
                    .padding(.top, 14)
            }
            Text("Paste the prompt into your agent’s custom instructions.")
                .padding(.top, model.hasShortcut ? 30 : 16)
            HStack(spacing: 12) {
                Button(action: model.copyPrompt) {
                    HStack(spacing: 12) {
                        Sprite(model.copied ? Sprite.check : Sprite.copy, pixel: 2)
                            .accessibilityHidden(true)
                        Text(model.copied ? "Copied!" : "Copy prompt")
                    }
                    .frame(width: 126)
                }
                .buttonStyle(ConsoleButton(.primary))
                .keyboardShortcut(.defaultAction)
                Button("Done", action: model.close)
                    .buttonStyle(ConsoleButton(.quiet))
            }
            .padding(.top, 18)
            SwiftUI.Link(destination: URL(string: "https://supercmd.sh/scmd-harness")!) {
                Text("Get the latest prompt").underline().foregroundStyle(Ink.muted)
            }
            .pointerStyle(.link)
            .font(.system(size: 12, design: .monospaced))
            .padding(.top, 16)
        }
        .multilineTextAlignment(.center)
        .padding(.bottom, 22)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            Text("scmd stays in your menu bar. Quit it from there.")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Ink.muted)
                .padding(.bottom, 20)
        }
    }
}

// MARK: - Controls

private enum Ink {
    static let night = Color(white: 0.055)
    static let surface = Color(white: 0.165)
    static let edge = Color(white: 0.31)
    static let rule = Color(white: 0.185)
    static let muted = Color(white: 0.71)
    static let paper = Color(red: 1, green: 0.97, blue: 0.93)
    static let bright = Color(red: 1, green: 0.42, blue: 0.46)
    static let red = Color(red: 0.91, green: 0.12, blue: 0.2)
    static let crimson = Color(red: 0.74, green: 0.045, blue: 0.13)
    static let wine = Color(red: 0.46, green: 0.025, blue: 0.07)
}

private struct KeyFace: View {
    let color: Color
    let base: Color
    var pressed = false

    var body: some View {
        ZStack {
            bevel(base).offset(y: 4)
            bevel(color).offset(y: pressed ? 3 : 0)
        }
    }

    private func bevel(_ tint: Color) -> some View {
        ZStack {
            tint.padding(.vertical, 2)
            tint.padding(.horizontal, 2)
        }
    }
}

private struct ConsoleButton: ButtonStyle {
    enum Kind { case primary, secondary, quiet }
    let kind: Kind
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled

    init(_ kind: Kind) { self.kind = kind }

    func makeBody(configuration: Configuration) -> some View {
        let primary = kind == .primary
        configuration.label
            .font(.system(size: 14, weight: .semibold, design: .monospaced))
            .foregroundStyle(kind == .quiet ? Ink.muted : Ink.paper)
            .padding(.horizontal, primary ? 22 : 14)
            .frame(minWidth: 80, minHeight: kind == .secondary ? 30 : 38)
            .offset(y: configuration.isPressed ? 3 : 0)
            .contentShape(Rectangle())
            .background {
                if kind != .quiet {
                    KeyFace(
                        color: primary ? Ink.crimson : Ink.surface,
                        base: primary ? Ink.wine : Ink.edge,
                        pressed: configuration.isPressed
                    )
                }
            }
            .padding(.bottom, 4)
            .overlay {
                if focused { Rectangle().stroke(Ink.paper, lineWidth: 2).padding(-4) }
            }
            .opacity(enabled ? 1 : 0.9)
    }
}

// MARK: - Pixel art

/// The bar's only visible window.
struct ErrorNotice: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            AgentMark(pixel: 1)
            VStack(alignment: .leading, spacing: 5) {
                Text("scmd error").bold().foregroundStyle(Ink.bright)
                Text(message)
                    .foregroundStyle(Ink.paper)
                    .lineLimit(8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13, design: .monospaced))
        .padding(16)
        .frame(width: 400)
        .background(Ink.night)
    }
}

struct AppIconView: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 184, style: .continuous)
            .fill(Ink.night)
            .overlay {
                RoundedRectangle(cornerRadius: 184, style: .continuous)
                    .strokeBorder(Ink.surface, lineWidth: 12)
            }
            .frame(width: 824, height: 824)
            .shadow(color: .black.opacity(0.26), radius: 18, y: 16)
            .overlay { AgentMark(pixel: 14) }
            .frame(width: 1024, height: 1024)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("scmd")
    }
}

// Intersect each scanline with the polygon edges, then snap each span to whole pixels.
// Paired crossings also cut out the hollow centers of the chevron and the d.
private func pixels(_ contours: [[(x: Int, y: Int)]]) -> Path {
    var path = Path()
    let bottom = contours.joined().map(\.y).max() ?? 0
    for row in 0..<bottom {
        var crossings: [Int] = []
        for points in contours {
            for i in points.indices {
                let a = points[i], b = points[(i + 1) % points.count]
                guard (a.y <= row) != (b.y <= row) else { continue }
                let t = (Double(row - a.y) + 0.5) / Double(b.y - a.y)
                crossings.append(Int((Double(a.x) + t * Double(b.x - a.x)).rounded()))
            }
        }
        crossings.sort()
        for i in stride(from: 0, to: crossings.count, by: 2) {
            let width = crossings[i + 1] - crossings[i]
            path.addRect(CGRect(x: crossings[i], y: row, width: width, height: 1))
        }
    }
    return path
}

struct AgentMark: View {
    let pixel: CGFloat

    private static let chevron = [
        [(0,2),(2,0),(10,0),(12,1),(38,19),(39,21),(39,22),(38,24),
         (12,42),(10,43),(2,43),(0,41),(0,37),(17,22),(17,21),(0,6)],
        [(5,4),(10,4),(34,21),(34,22),(10,39),(5,39),(23,23),(23,20)]
    ].map { $0.map { (x: $0.0, y: $0.1) } }
    private static let cursor = [[(29,26),(45,36),(38,36),(42,42),(38,44),(34,37),(29,42)]].map { $0.map { (x: $0.0, y: $0.1) } }

    /// One color, so macOS can tint it. Smooth, because the pixels would be
    /// too small to see.
    static func menuBarImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            func outline(_ contours: [[(x: Int, y: Int)]]) -> CGPath {
                let path = CGMutablePath()
                for points in contours {
                    path.addLines(between: points.map { CGPoint(x: $0.x, y: $0.y) })
                    path.closeSubpath()
                }
                return path
            }
            context.translateBy(x: 1, y: 1)
            context.scaleBy(x: (bounds.width - 2) / 45, y: (bounds.height - 2) / 45)
            context.addPath(outline(chevron))
            context.fillPath(using: .evenOdd)
            context.setBlendMode(.clear)
            context.addPath(outline(cursor))
            context.setLineWidth(8)
            context.strokePath()
            context.setBlendMode(.normal)
            context.addPath(outline(cursor))
            context.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "scmd"
        return image
    }

    var body: some View {
        Canvas { context, _ in
            context.scaleBy(x: pixel, y: pixel)
            let crisp = FillStyle(antialiased: false)
            let chevron = pixels(Self.chevron)
            context.fill(chevron.offsetBy(dx: 0, dy: 1), with: .color(Ink.wine), style: crisp)
            context.fill(chevron, with: .color(Ink.bright), style: crisp)
            context.drawLayer { layer in
                layer.clip(to: chevron, style: crisp)
                layer.fill(chevron.offsetBy(dx: 0, dy: 1), with: .color(Ink.crimson), style: crisp)
                layer.fill(pixels([[(10,0),(32,0),(36,15),(16,21)]]), with: .color(Ink.red), style: crisp)
                layer.fill(pixels([[(7,32),(24,24),(16,39),(4,40)]]), with: .color(Ink.red), style: crisp)
            }

            let cursor = pixels(Self.cursor)
            context.fill(cursor.strokedPath(.init(lineWidth: 4)), with: .color(Ink.night), style: crisp)
            context.fill(cursor, with: .color(Ink.paper), style: crisp)
            let glint = pixels([[(35,1),(37,5),(41,7),(37,9),(35,13),(33,9),(29,7),(33,5)]])
            context.fill(glint, with: .color(Ink.paper), style: crisp)
        }
        .frame(width: 44 * pixel, height: 44 * pixel)
        .accessibilityHidden(true)
    }
}

private struct Wordmark: View {
    var body: some View {
        Canvas { context, _ in
            context.scaleBy(x: 2, y: 2)
            let letters = pixels([
                // s
                [(22,6),(22,10),(7,10),(6,11),(6,12),(7,13),(18,13),(22,16),
                 (22,22),(19,25),(0,25),(0,21),(15,21),(16,20),(16,18),(15,17),
                 (4,17),(0,14),(0,9),(3,6)],
                // c
                [(48,6),(48,10),(34,10),(32,12),(32,19),(34,21),(48,21),
                 (48,25),(31,25),(26,21),(26,10),(31,6)],
                // m
                [(52,6),(64,6),(68,9),(72,6),(80,6),(84,10),(84,25),(78,25),
                 (78,12),(76,10),(73,10),(71,12),(71,25),(65,25),(65,12),
                 (63,10),(58,10),(58,25),(52,25)],
                // d
                [(105,0),(111,0),(111,25),(93,25),(88,21),(88,10),(93,6),(105,6)],
                [(96,10),(105,10),(105,21),(96,21),(94,19),(94,12)]
            ])
            context.fill(letters, with: .color(Ink.paper))
            context.fill(Path(CGRect(x: 115, y: 21, width: 17, height: 4)), with: .color(Ink.red))
        }
        .frame(width: 264, height: 50)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("scmd")
    }
}

private extension Sprite {
    static let check = [".......##", "......###", ".....###.", "##..###..", ".#####...", "..###....", "...#....."]
    static let enter = ["........#", "..#.....#", ".#......#", "#########", ".#.......", "..#......"]
    static let copy = ["######...", "#....#...", "#..######", "#..#....#", "#..#....#", "####....#", "...#....#", "...######"]
}

private extension Onboarding.Permission {
    var icon: [String] {
        switch self {
        case .accessibility:
            ["##########..", "#........#..", "##########..", "#........#..",
             "#...########", "#...#......#", "#...########", "#...#......#",
             "#####......#", "....#......#", "....########"]
        case .automation:
            ["........#...", ".........#..", ".##########.", ".........#..",
             "........#...", "............", "...#........", "..#.........",
             ".##########.", "..#.........", "...#........"]
        case .screenRecording:
            ["....####....", "...#....#...", "###......###", "#....##....#",
             "#...#..#...#", "#..#....#..#", "#...#..#...#", "#....##....#",
             "#..........#", "############"]
        }
    }
}

private struct Sprite: View {
    let rows: [String]
    let pixel: CGFloat

    init(_ rows: [String], pixel: CGFloat) {
        self.rows = rows
        self.pixel = pixel
    }

    var body: some View {
        Canvas { context, _ in
            for (y, row) in rows.enumerated() {
                for (x, mark) in row.enumerated() where mark == "#" {
                    let rect = CGRect(x: CGFloat(x) * pixel, y: CGFloat(y) * pixel, width: pixel, height: pixel)
                    context.fill(Path(rect), with: .foreground, style: FillStyle(antialiased: false))
                }
            }
        }
        .frame(width: CGFloat(rows[0].count) * pixel, height: CGFloat(rows.count) * pixel)
        .accessibilityElement(children: .ignore)
    }
}

private struct Lettering: View {
    let text: String
    let pixel: CGFloat

    init(_ text: String, pixel: CGFloat = 3) {
        self.text = text
        self.pixel = pixel
    }

    // Five bits per row, left to right.
    private static let font: [Character: [Int]] = [
        "A": [14,17,17,31,17,17,17], "B": [30,17,17,30,17,17,30],
        "C": [14,17,16,16,16,17,14], "D": [30,17,17,17,17,17,30],
        "E": [31,16,16,30,16,16,31], "F": [31,16,16,30,16,16,16],
        "H": [17,17,17,31,17,17,17], "I": [14,4,4,4,4,4,14],
        "L": [16,16,16,16,16,16,31], "M": [17,27,21,21,17,17,17],
        "N": [17,25,25,21,19,19,17], "O": [14,17,17,17,17,17,14],
        "P": [30,17,17,30,16,16,16], "R": [30,17,17,30,20,18,17],
        "S": [15,16,16,14,1,1,30],   "T": [31,4,4,4,4,4,4],
        "U": [17,17,17,17,17,17,14], "Y": [17,17,10,4,4,4,4],
        "!": [4,4,4,4,4,0,4],
    ]

    var body: some View {
        let rows = (0..<7).map { y in
            text.map { letter in
                let bits = Self.font[letter]?[y] ?? 0
                return String((0..<5).map { bits & (16 >> $0) == 0 ? "." : "#" })
            }.joined(separator: ".")
        }
        Sprite(rows, pixel: pixel)
            .accessibilityLabel(text)
    }
}
