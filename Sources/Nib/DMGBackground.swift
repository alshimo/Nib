import SwiftUI

/// Artwork behind the disk image window. Finder draws Nib.app at (180, 205) and the
/// Applications link at (480, 205); scripts/package.sh uses the same positions.
struct DMGBackground: View {
    static let size = CGSize(width: 660, height: 400)

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.98, green: 0.98, blue: 1.0),
                                    Color(red: 0.93, green: 0.92, blue: 1.0)],
                           startPoint: .top, endPoint: .bottom)
            // Soft brand glow behind the icons.
            RadialGradient(colors: [Brand.violet.opacity(0.14), Brand.violet.opacity(0)],
                           center: .center, startRadius: 0, endRadius: 300)
                .scaleEffect(x: 1.25, y: 0.75)

            VStack(spacing: 4) {
                Text("Install Nib")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.deepInk)
                Text("Drag Nib into your Applications folder")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Brand.deepInk.opacity(0.6))
            }
            .position(x: 330, y: 58)

            ZStack {
                Arrow(part: .shaft)
                    .stroke(Brand.gradient, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [0.1, 13]))
                Arrow(part: .head)
                    .stroke(Brand.violet, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 150, height: 40)
            .position(x: 330, y: 190)

            VStack(spacing: 3) {
                Text("Then open Nib from Applications. It lives in your menu bar.")
                Text("If macOS says it can’t be opened: System Settings → Privacy & Security → Open Anyway.")
                    .foregroundStyle(Brand.deepInk.opacity(0.45))
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Brand.deepInk.opacity(0.65))
            .multilineTextAlignment(.center)
            .position(x: 330, y: 352)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// A gentle arc with an arrowhead, pointing right.
private struct Arrow: Shape {
    enum Part { case shaft, head }
    let part: Part

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let end = CGPoint(x: rect.maxX, y: rect.midY + 6)
        switch part {
        case .shaft:
            path.move(to: CGPoint(x: rect.minX, y: rect.midY + 6))
            path.addQuadCurve(to: CGPoint(x: end.x - 4, y: end.y - 2),
                              control: CGPoint(x: rect.midX, y: rect.minY - 14))
        case .head:
            path.move(to: CGPoint(x: end.x - 15, y: end.y - 12))
            path.addLine(to: end)
            path.addLine(to: CGPoint(x: end.x - 18, y: end.y + 5))
        }
        return path
    }
}
