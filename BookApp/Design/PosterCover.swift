import SwiftUI

/// Poster-style cover for the summary catalog: a flat, saturated ground,
/// a heavy condensed title, and one bold geometric figure. Everything is
/// derived from the title, so a book always gets the same cover, and all
/// metrics scale with the cover's width like type on a printed jacket.
struct PosterCoverView: View {
    let title: String
    let author: String

    init(book: Book) {
        self.title = BookDetailView.shortTitle(book)
        self.author = book.author
    }

    init(title: String, author: String) {
        self.title = title
        self.author = author
    }

    struct Scheme {
        let ground: Color
        let ink: Color
        let figure: Color
        /// Second figure colour, for the one element that breaks the pattern.
        let accent: Color

        init(ground: Color, ink: Color, figure: Color, accent: Color? = nil) {
            self.ground = ground
            self.ink = ink
            self.figure = figure
            self.accent = accent ?? figure
        }
    }

    /// Ground / ink / figure / accent. Every pair of ground and ink is high contrast.
    static let schemes: [Scheme] = [
        .init(ground: Color(hex: "FFC527"), ink: Color(hex: "111111"), figure: Color(hex: "111111"), accent: Color(hex: "FF5226")),
        .init(ground: Color(hex: "2236FF"), ink: Color(hex: "FFFFFF"), figure: Color(hex: "FF5226"), accent: Color(hex: "FFC527")),
        .init(ground: Color(hex: "EFE9DD"), ink: Color(hex: "111111"), figure: Color(hex: "FF5226"), accent: Color(hex: "2236FF")),
        .init(ground: Color(hex: "FF9EC4"), ink: Color(hex: "111111"), figure: Color(hex: "2236FF"), accent: Color(hex: "FFFFFF")),
        .init(ground: Color(hex: "FF5226"), ink: Color(hex: "170803"), figure: Color(hex: "FFFFFF"), accent: Color(hex: "170803")),
        .init(ground: Color(hex: "0D3B2D"), ink: Color(hex: "D9CEFF"), figure: Color(hex: "8AF5CB"), accent: Color(hex: "D9CEFF")),
        .init(ground: Color(hex: "8FD0FF"), ink: Color(hex: "111111"), figure: Color(hex: "2236FF"), accent: Color(hex: "FFFFFF")),
        .init(ground: Color(hex: "1E0F3C"), ink: Color(hex: "FFFFFF"), figure: Color(hex: "FF5226"), accent: Color(hex: "D9CEFF")),
        .init(ground: Color(hex: "0C0C0D"), ink: Color(hex: "E6FF3D"), figure: Color(hex: "E6FF3D"), accent: Color(hex: "FFFFFF")),
        .init(ground: Color(hex: "D9CEFF"), ink: Color(hex: "1C0F48"), figure: Color(hex: "FF5226"), accent: Color(hex: "1C0F48")),
        .init(ground: Color(hex: "12B76A"), ink: Color(hex: "0B1F14"), figure: Color(hex: "FFFFFF"), accent: Color(hex: "0B1F14")),
        .init(ground: Color(hex: "F4F1EA"), ink: Color(hex: "2236FF"), figure: Color(hex: "2236FF"), accent: Color(hex: "FF5226")),
        .init(ground: Color(hex: "6B3FC9"), ink: Color(hex: "FFFFFF"), figure: Color(hex: "FFC527"), accent: Color(hex: "FF9EC4")),
        .init(ground: Color(hex: "F2D9B8"), ink: Color(hex: "111111"), figure: Color(hex: "0D3B2D"), accent: Color(hex: "FF5226")),
        .init(ground: Color(hex: "0E7C96"), ink: Color(hex: "FFFFFF"), figure: Color(hex: "FFC527"), accent: Color(hex: "08303B")),
        .init(ground: Color(hex: "E6FF3D"), ink: Color(hex: "111111"), figure: Color(hex: "111111"), accent: Color(hex: "2236FF"))
    ]

    static let figureCount = PosterFigure.count

    /// The covers shown in the approved designs keep their exact look.
    private static let pinned: [String: (scheme: Int, figure: Int)] = [
        "Atomic Habits": (0, 0),
        "Deep Work": (1, 1),
        "Essentialism": (2, 2),
        "Thinking, Fast and Slow": (4, 3),
        "Influence": (5, 4),
        "Flow": (6, 3)
    ]

    /// Title as set on the jacket: the subtitle after a colon is dropped.
    static func jacketTitle(_ title: String) -> String {
        guard let colon = title.firstIndex(of: ":") else { return title }
        let head = title[..<colon].trimmingCharacters(in: .whitespaces)
        return head.isEmpty ? title : head
    }

    /// Author line as set on the jacket: long bylines collapse to the
    /// first name "et al." so the line never shrinks into noise.
    static func jacketAuthor(_ author: String) -> String {
        let names = author
            .replacingOccurrences(of: " and ", with: ",")
            .replacingOccurrences(of: " & ", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        switch names.count {
        case 0, 1: return author
        case 2:    return "\(names[0]) & \(names[1])"
        default:   return "\(names[0]) et al."
        }
    }

    private var shownTitle: String { Self.jacketTitle(title) }
    private var seed: UInt64 { CoverArt.seed(shownTitle) }
    /// The title hash, stirred. The salt was picked so that no two
    /// neighbours on the shipped shelves share a ground or a figure.
    private var mixed: UInt64 { (seed &+ 21149) &* 0x9E37_79B9_7F4A_7C15 }
    private var scheme: Scheme {
        Self.schemes[Self.pinned[shownTitle]?.scheme ?? Int((mixed >> 40) % UInt64(Self.schemes.count))]
    }
    private var figure: Int {
        Self.pinned[shownTitle]?.figure ?? Int((mixed >> 20) % UInt64(Self.figureCount))
    }
    private var number: Int { Int((seed / 101) % 99) + 1 }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let m = w * 0.085
            // Thumbnails (list rows, pickers) carry the title only.
            let compact = w < 72
            let figureTop = h * (compact ? 0.6 : 0.56)
            let scheme = scheme
            ZStack(alignment: .topLeading) {
                scheme.ground

                PosterFigure(kind: figure, seed: seed, figure: scheme.figure, accent: scheme.accent, ground: scheme.ground)
                    .frame(width: w, height: h - figureTop)
                    .offset(y: figureTop)

                VStack(alignment: .leading, spacing: 0) {
                    if !compact {
                        HStack {
                            Text("Big Ideas")
                            Spacer()
                            Text("Nº \(String(format: "%02d", number))")
                        }
                        .font(.system(size: w * 0.056, weight: .bold))
                        .tracking(w * 0.002)
                        .lineLimit(1)
                    }
                    Rectangle()
                        .frame(height: max(1, w * 0.012))
                        .padding(.top, compact ? 0 : w * 0.028)

                    Text(shownTitle)
                        .font(.system(size: w * (compact ? 0.19 : 0.178), weight: .black).width(.condensed))
                        .tracking(-w * 0.003)
                        .lineSpacing(-w * 0.032)
                        .lineLimit(compact ? 4 : 3)
                        .minimumScaleFactor(0.55)
                        .multilineTextAlignment(.leading)
                        .padding(.top, w * (compact ? 0.07 : 0.06))

                    if !compact {
                        Text(Self.jacketAuthor(author))
                            .font(.system(size: w * 0.058, weight: .semibold))
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .multilineTextAlignment(.leading)
                            .padding(.top, w * 0.035)
                            .layoutPriority(1)
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(scheme.ink)
                .padding(.leading, m + w * 0.02)
                .padding(.trailing, m)
                .padding(.top, m)
                .frame(width: w, height: figureTop - w * 0.03, alignment: .topLeading)

                // The hinge of the jacket: a faint crease down the spine edge.
                HStack(spacing: 0) {
                    Color.black.opacity(0.10).frame(width: max(1, w * 0.028))
                    Color.white.opacity(0.18).frame(width: max(0.5, w * 0.006))
                }
                .frame(height: h)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fill)
    }
}

/// The geometric figure in the lower part of a poster cover — flat shapes
/// in the scheme's figure colour, with at most one element in the accent.
/// Drawn in one canvas pass, proportional to the cover's width.
struct PosterFigure: View {
    let kind: Int
    let seed: UInt64
    let figure: Color
    let accent: Color
    let ground: Color

    static let count = 24

    var body: some View {
        Canvas { ctx, size in
            Self.draw(kind: kind, seed: seed, in: &ctx, size: size,
                      figure: figure, accent: accent, ground: ground)
        }
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    static func draw(kind: Int, seed: UInt64, in ctx: inout GraphicsContext, size: CGSize,
                     figure: Color, accent: Color, ground: Color) {
        let w = size.width, h = size.height
        let fig = GraphicsContext.Shading.color(figure)
        let acc = GraphicsContext.Shading.color(accent)
        let gnd = GraphicsContext.Shading.color(ground)

        func rect(_ x: CGFloat, _ y: CGFloat, _ rw: CGFloat, _ rh: CGFloat, _ s: GraphicsContext.Shading) {
            ctx.fill(Path(CGRect(x: x, y: y, width: rw, height: rh)), with: s)
        }
        func disc(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ s: GraphicsContext.Shading) {
            ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)), with: s)
        }
        func ring(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ line: CGFloat, _ s: GraphicsContext.Shading) {
            ctx.stroke(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                       with: s, lineWidth: line)
        }
        func poly(_ points: [(CGFloat, CGFloat)], _ s: GraphicsContext.Shading) {
            var p = Path()
            p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
            p.closeSubpath()
            ctx.fill(p, with: s)
        }
        /// Pie slice; angles in degrees, clockwise from 3 o'clock (y down).
        func wedge(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ from: Double, _ to: Double, _ s: GraphicsContext.Shading) {
            var p = Path()
            p.move(to: CGPoint(x: cx, y: cy))
            p.addArc(center: CGPoint(x: cx, y: cy), radius: r,
                     startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
            p.closeSubpath()
            ctx.fill(p, with: s)
        }

        switch kind % count {
        case 0:     // steps climbing to the right
            for i in 0..<5 {
                let step = CGFloat(i)
                rect(step * 0.2 * w, h - (step + 1) * h / 5, 0.2 * w + 0.5, (step + 1) * h / 5, fig)
            }
        case 1:     // one tall bar
            rect(0.36 * w, 0, 0.28 * w, h, fig)
        case 2:     // a low sun
            disc(0.5 * w, 0.48 * h, 0.19 * w, fig)
        case 3:     // a large disc rising from the base, a small one above it
            disc(0.58 * w, h + 0.04 * w, 0.46 * w, fig)
            disc(0.2 * w, 0.2 * h, 0.085 * w, acc)
        case 4:     // a target rising from the base
            for i in 0..<4 {
                ring(0.5 * w, h + 0.03 * w, (0.47 - CGFloat(i) * 0.125) * w, 0.06 * w, fig)
            }
        case 5:     // a grid of dots, one out of line
            let odd = Int((seed / 7) % 12)
            for row in 0..<3 {
                for col in 0..<4 {
                    disc((0.155 + CGFloat(col) * 0.23) * w, h - (0.14 + CGFloat(2 - row) * 0.23) * w, 0.075 * w,
                         row * 4 + col == odd ? acc : fig)
                }
            }
        case 6:     // rising bars
            let heights: [CGFloat] = [0.3, 0.5, 0.42, 0.7, 0.96]
            for (i, height) in heights.enumerated() {
                rect((0.09 + CGFloat(i) * 0.17) * w, h * (1 - height), 0.12 * w, h * height, i == 4 ? acc : fig)
            }
        case 7:     // two discs overlapping
            disc(0.37 * w, h - 0.3 * w, 0.26 * w, fig)
            disc(0.69 * w, h - 0.2 * w, 0.19 * w, acc)
        case 8:     // quarter-circle tiles
            let cell = w / 3
            let top = h - cell * 2
            for row in 0..<2 {
                for col in 0..<3 {
                    let index = row * 3 + col
                    let turn = Int((seed >> UInt64(index * 2 + 3)) & 3)
                    let x = CGFloat(col) * cell, y = top + CGFloat(row) * cell
                    let cx = turn == 0 || turn == 3 ? x : x + cell
                    let cy = turn < 2 ? y : y + cell
                    let start = [0.0, 90.0, 180.0, 270.0][turn]
                    wedge(cx, cy, cell, start, start + 90, index == Int(seed % 6) ? acc : fig)
                }
            }
        case 9:     // diagonal bands
            let band = 0.13 * w
            for i in 0..<6 {
                let x = -h + CGFloat(i) * band * 2
                poly([(x, h), (x + band, h), (x + band + h, 0), (x + h, 0)], i == 3 ? acc : fig)
            }
        case 10:    // two peaks
            poly([(-0.06 * w, h), (0.36 * w, 0.06 * h), (0.8 * w, h)], fig)
            poly([(0.42 * w, h), (0.73 * w, 0.4 * h), (1.06 * w, h)], acc)
        case 11:    // an arch with a sun in the doorway
            let r = 0.31 * w
            disc(0.5 * w, r + 0.02 * h, r, fig)
            rect(0.5 * w - r, r + 0.02 * h, r * 2, h, fig)
            let inner = 0.16 * w
            disc(0.5 * w, r + 0.02 * h + 0.04 * w, inner, gnd)
            rect(0.5 * w - inner, r + 0.02 * h + 0.04 * w, inner * 2, h, gnd)
            disc(0.5 * w, h - 0.13 * w, 0.075 * w, acc)
        case 12:    // rows of half discs
            let r = 0.15 * w
            for row in 0..<2 {
                for col in 0..<3 {
                    let cx = (0.18 + CGFloat(col) * 0.32) * w
                    let base = h - CGFloat(1 - row) * (r + 0.07 * w)
                    wedge(cx, base, r, 180, 360, (row + col) % 2 == 0 ? fig : acc)
                }
            }
        case 13:    // checkerboard
            let cell = w / 5
            for row in 0..<3 {
                for col in 0..<5 where (row + col) % 2 == 0 {
                    rect(CGFloat(col) * cell, h - CGFloat(row + 1) * cell, cell + 0.5, cell + 0.5,
                         row == 2 && col == 2 ? acc : fig)
                }
            }
        case 14:    // sunburst
            for i in 0..<7 {
                let mid = 180 + 180 / 7.0 * (Double(i) + 0.5)
                wedge(0.5 * w, h, w, mid - 6.5, mid + 6.5, fig)
            }
            disc(0.5 * w, h, 0.2 * w, gnd)
            disc(0.5 * w, h, 0.13 * w, acc)
        case 15:    // chevrons
            for i in 0..<3 {
                let y = h - (0.26 + CGFloat(2 - i) * 0.2) * w
                var p = Path()
                p.addLines([CGPoint(x: 0.14 * w, y: y + 0.2 * w), CGPoint(x: 0.5 * w, y: y),
                            CGPoint(x: 0.86 * w, y: y + 0.2 * w)])
                ctx.stroke(p, with: i == 0 ? acc : fig,
                           style: StrokeStyle(lineWidth: 0.085 * w, lineCap: .butt, lineJoin: .miter))
            }
        case 16:    // strata
            let widths: [CGFloat] = [0.46, 0.84, 0.62, 0.74]
            for (i, width) in widths.enumerated() {
                let y = h - 0.1 * w - CGFloat(3 - i) * 0.15 * w - 0.105 * w
                ctx.fill(Path(roundedRect: CGRect(x: 0.1 * w, y: y, width: width * w * 0.95, height: 0.105 * w),
                              cornerRadius: 0.0525 * w), with: i == 0 ? acc : fig)
            }
        case 17:    // a cross
            rect(0.39 * w, 0.04 * h, 0.22 * w, 0.92 * h, fig)
            rect(0.17 * w, 0.5 * h - 0.11 * w, 0.66 * w, 0.22 * w, fig)
        case 18:    // a diamond and a moon
            poly([(0.5 * w, 0.06 * h), (0.8 * w, 0.52 * h), (0.5 * w, 0.98 * h), (0.2 * w, 0.52 * h)], fig)
            disc(0.84 * w, 0.14 * h, 0.07 * w, acc)
        case 19:    // a wave
            var p = Path()
            p.move(to: CGPoint(x: 0, y: h))
            for i in 0...40 {
                let t = Double(i) / 40
                p.addLine(to: CGPoint(x: t * w, y: (0.42 + 0.2 * sin(t * 3 * .pi)) * h))
            }
            p.addLine(to: CGPoint(x: w, y: h))
            p.closeSubpath()
            ctx.fill(p, with: fig)
            disc(0.5 * w, 0.2 * h, 0.075 * w, acc)
        case 20:    // an hourglass
            poly([(0.16 * w, 0.02 * h), (0.84 * w, 0.02 * h), (0.5 * w, 0.5 * h)], fig)
            poly([(0.5 * w, 0.5 * h), (0.84 * w, 0.98 * h), (0.16 * w, 0.98 * h)], acc)
        case 21:    // an orbit
            let cx = 0.5 * w, cy = 0.52 * h, r = 0.27 * w
            ring(cx, cy, r, 0.03 * w, fig)
            disc(cx, cy, 0.115 * w, fig)
            let angle = Double(seed % 360) * .pi / 180
            disc(cx + r * cos(angle), cy + r * sin(angle), 0.06 * w, acc)
        case 22:    // a split disc
            let r = 0.29 * w
            wedge(0.5 * w, 0.44 * h, r, 90, 270, fig)
            wedge(0.5 * w, 0.44 * h + 0.09 * w, r, 270, 450, acc)
        default:    // a quarter disc in the corner
            wedge(w, h, 0.64 * w, 180, 270, fig)
            disc(0.2 * w, h - 0.2 * w, 0.085 * w, acc)
        }
    }
}
