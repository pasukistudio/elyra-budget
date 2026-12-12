import SwiftUI

/// White symbol on a coloured tile. Grows with the text size, up to a point.
struct IconTile: View {
    var symbol: String
    var color: Color
    var size: CGFloat = 36
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    var body: some View {
        let side = size * min(scale, 1.6)
        Image(systemName: symbol)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .padding(side * 0.24)
            .frame(width: side, height: side)
            .foregroundStyle(.white)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: side * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Progress ring with free content in the middle. The caller sets the frame
/// and the accessibility label.
struct ProgressRing<Content: View>: View {
    var progress: Double
    var color: Color
    var lineWidth: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .opacity(progress > 0 ? 1 : 0)
                .animation(.smooth, value: progress)
            content.padding(lineWidth + 4)
        }
        .padding(lineWidth / 2)
    }
}

/// Flat progress bar. Decorative: the numbers next to it carry the meaning.
struct ProgressBar: View {
    var progress: Double
    var color: Color
    @ScaledMetric(relativeTo: .caption) private var scaledHeight = 8.0

    var body: some View {
        let height = min(scaledHeight, 14)
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.18))
                Capsule()
                    .fill(color.gradient)
                    .frame(width: max(height, geometry.size.width * min(max(progress, 0), 1)))
                    .opacity(progress > 0 ? 1 : 0)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
