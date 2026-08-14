import SwiftUI

/// Vector fork logo — a redraw of `docs/design-system/icon/fork-glyph-accent.svg`,
/// so the drawn mark and the rendered app icon are the same shape. Use as a
/// branded header element.
///
/// Geometry is the glyph's own: a 512 grid, 38 stroke, round caps and joins,
/// one source node at the bottom and two branches out of it. The routed branch
/// and its node carry full accent; the branch not taken and the source node sit
/// at 42%, which is the contrast the mark is built on.
///
/// The group transform the SVG wraps all of this in is applied to the context
/// rather than folded into the coordinates, so the stroke scales along with the
/// geometry exactly as it does in the vector.
struct ForkLogo: View {
    var size: CGFloat = 48
    var tint: Color = Color(oeHex: 0x73AEFF)

    /// Side of the grid the coordinates below are written on.
    private static let grid: CGFloat = 512
    /// Opacity of the branch not taken, and of the source node.
    private static let dimmed: Double = 0.42

    private static let source = CGPoint(x: 256, y: 452)
    private static let fork = CGPoint(x: 256, y: 336)
    private static let unusedTip = CGPoint(x: 168, y: 248)
    private static let routedTip = CGPoint(x: 344, y: 248)
    /// Nodes sit slightly past the branch tips, so each one reads as a target
    /// the branch arrives at rather than as a thickened end of the line.
    private static let unusedNode = CGPoint(x: 152, y: 232)
    private static let routedNode = CGPoint(x: 360, y: 232)

    var body: some View {
        Canvas { context, canvas in
            let fit = min(canvas.width, canvas.height) / Self.grid
            context.scaleBy(x: fit, y: fit)
            // The SVG's `translate(256,256) scale(1.5) translate(-256,-338)`,
            // which is what centres the glyph and sizes it to the tile.
            context.translateBy(x: 256, y: 256)
            context.scaleBy(x: 1.5, y: 1.5)
            context.translateBy(x: -256, y: -338)

            let branch = StrokeStyle(lineWidth: 38, lineCap: .round, lineJoin: .round)
            let dim = tint.opacity(Self.dimmed)

            context.stroke(Self.line(Self.source, Self.fork), with: .color(tint), style: branch)
            context.stroke(Self.line(Self.fork, Self.unusedTip), with: .color(dim), style: branch)
            context.stroke(Self.line(Self.fork, Self.routedTip), with: .color(tint), style: branch)

            context.fill(Self.node(at: Self.source, radius: 23.56), with: .color(dim))
            context.fill(Self.node(at: Self.unusedNode, radius: 34.96), with: .color(dim))
            context.fill(Self.node(at: Self.routedNode, radius: 34.96), with: .color(tint))
        }
        .frame(width: size, height: size)
    }

    private static func line(_ from: CGPoint, _ to: CGPoint) -> Path {
        Path { p in
            p.move(to: from)
            p.addLine(to: to)
        }
    }

    private static func node(at centre: CGPoint, radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                               width: radius * 2, height: radius * 2))
    }
}

#Preview {
    HStack(spacing: 24) {
        ForkLogo(size: 32)
        ForkLogo(size: 64, tint: .cyan)
        ForkLogo(size: 96, tint: .indigo)
    }
    .padding()
    .background(.black)
}
