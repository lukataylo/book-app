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
    }

    /// Ground / ink / figure. Every pair of ground and ink is high contrast.
    static let schemes: [Scheme] = [
        .init(ground: Color(hex: "FFC527"), ink: Color(hex: "111111"), figure: Color(hex: "111111")),
        .init(ground: Color(hex: "2236FF"), ink: Color(hex: "FFFFFF"), figure: Color(hex: "FF5226")),
        .init(ground: Color(hex: "EFE9DD"), ink: Color(hex: "111111"), figure: Color(hex: "FF5226")),
        .init(ground: Color(hex: "FF9EC4"), ink: Color(hex: "111111"), figure: Color(hex: "2236FF")),
        .init(ground: Color(hex: "FF5226"), ink: Color(hex: "170803"), figure: Color(hex: "FFFFFF")),
        .init(ground: Color(hex: "0D3B2D"), ink: Color(hex: "D9CEFF"), figure: Color(hex: "8AF5CB")),
        .init(ground: Color(hex: "8FD0FF"), ink: Color(hex: "111111"), figure: Color(hex: "2236FF")),
        .init(ground: Color(hex: "1E0F3C"), ink: Color(hex: "FFFFFF"), figure: Color(hex: "FF5226")),
        .init(ground: Color(hex: "0C0C0D"), ink: Color(hex: "E6FF3D"), figure: Color(hex: "E6FF3D")),
        .init(ground: Color(hex: "D9CEFF"), ink: Color(hex: "1C0F48"), figure: Color(hex: "FF5226")),
        .init(ground: Color(hex: "12B76A"), ink: Color(hex: "0B1F14"), figure: Color(hex: "FFFFFF")),
        .init(ground: Color(hex: "F4F1EA"), ink: Color(hex: "2236FF"), figure: Color(hex: "2236FF"))
    ]

    static let figureCount = 8

    private var seed: UInt64 { CoverArt.seed(title) }
    private var scheme: Scheme { Self.schemes[Int(seed % UInt64(Self.schemes.count))] }
    private var figure: Int { Int((seed / 13) % UInt64(Self.figureCount)) }
    private var number: Int { Int((seed / 101) % 99) + 1 }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let m = w * 0.08
            ZStack(alignment: .topLeading) {
                scheme.ground

                PosterFigure(kind: figure, seed: seed)
                    .fill(scheme.figure)
                    .frame(width: w, height: h * 0.46)
                    .offset(y: h * 0.54)

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Big Ideas")
                        Spacer()
                        Text("Nº \(String(format: "%02d", number))")
                    }
                    .font(.system(size: w * 0.058, weight: .bold))
                    Rectangle().frame(height: max(1, w * 0.012)).padding(.top, w * 0.03)

                    Text(title)
                        .font(.system(size: w * 0.175, weight: .black).width(.condensed))
                        .tracking(-w * 0.004)
                        .lineSpacing(-w * 0.03)
                        .lineLimit(3)
                        .minimumScaleFactor(0.5)
                        .multilineTextAlignment(.leading)
                        .padding(.top, w * 0.07)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(author)
                        .font(.system(size: w * 0.058, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.top, w * 0.035)
                }
                .foregroundStyle(scheme.ink)
                .padding(.horizontal, m)
                .padding(.top, m)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fill)
    }
}

/// The geometric figure in the lower half of a poster cover. Drawn in a
/// unit rect so it scales with the cover.
struct PosterFigure: Shape {
    let kind: Int
    let seed: UInt64

    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height
        func rect(_ x: CGFloat, _ y: CGFloat, _ rw: CGFloat, _ rh: CGFloat) {
            p.addRect(CGRect(x: r.minX + x * w, y: r.minY + y * h, width: rw * w, height: rh * h))
        }
        func circle(_ cx: CGFloat, _ cy: CGFloat, _ radius: CGFloat) {
            let d = radius * 2 * w
            p.addEllipse(in: CGRect(x: r.minX + cx * w - d / 2, y: r.minY + cy * h - d / 2, width: d, height: d))
        }
        switch kind % PosterCoverView.figureCount {
        case 0:     // steps climbing to the right
            for i in 0..<5 {
                let step = CGFloat(i)
                rect(step * 0.2, 1 - (step + 1) * 0.2, 0.2, (step + 1) * 0.2)
            }
        case 1:     // one tall bar
            rect(0.36, 0.0, 0.28, 1.0)
        case 2:     // a low sun
            circle(0.5, 0.52, 0.17)
        case 3:     // a large disc rising from the base
            circle(0.5, 1.0, 0.42)
        case 4:     // rings
            for i in 0..<4 {
                let radius = 0.46 - CGFloat(i) * 0.12
                let band = Path(ellipseIn: CGRect(x: r.midX - radius * w, y: r.maxY - radius * w * 0.2 - radius * w,
                                                  width: radius * 2 * w, height: radius * 2 * w))
                p.addPath(band.strokedPath(StrokeStyle(lineWidth: w * 0.055)))
            }
        case 5:     // a grid of dots
            for row in 0..<3 {
                for col in 0..<4 {
                    circle(0.14 + CGFloat(col) * 0.24, 0.2 + CGFloat(row) * 0.3, 0.07)
                }
            }
        case 6:     // rising bars
            let heights: [CGFloat] = [0.3, 0.5, 0.42, 0.7, 0.95]
            for (i, height) in heights.enumerated() {
                rect(0.08 + CGFloat(i) * 0.18, 1 - height, 0.12, height)
            }
        default:    // two discs overlapping
            circle(0.36, 0.62, 0.26)
            circle(0.68, 0.72, 0.2)
        }
        return p
    }
}
