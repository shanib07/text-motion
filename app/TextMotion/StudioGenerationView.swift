import SwiftUI

struct StudioGenerationView: View {
    let project: StudioProject
    let phase: String
    let progress: Double
    let back: () -> Void
    let cancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var headingSize = 29.0
    @ScaledMetric(relativeTo: .caption) private var labelSize = 8.0
    @State private var markReady = false

    private var percent: String { progress.formatted(.percent.precision(.fractionLength(0))) }

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let fullHeight = geometry.size.height + insets.top + insets.bottom
            let compact = fullHeight <= 650
            ScrollView {
                GenerationLayout(
                    viewportHeight: geometry.size.height,
                    heroCenter: fullHeight * (compact ? 0.43 : 0.44) - insets.top
                ) {
                    header.padding(.top, max(0, 7 - insets.top))
                    hero(compact: compact, height: fullHeight)
                        .padding(.horizontal, 20)
                    footer
                        .padding(.horizontal, 25)
                        .padding(.bottom, max(0, (compact ? 12 : 23) - insets.bottom))
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(generationColor(0xF5F7EF))
        .background { GenerationBackdrop().ignoresSafeArea() }
    }

    private var header: some View {
        Text("Creating motion")
            .font(.subheadline.weight(.semibold))
            .tracking(-0.3)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, minHeight: 58)
            .overlay(alignment: .leading) {
                Button(action: back) {
                    Image(systemName: "arrow.left")
                        .font(.system(size: 22, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(StudioPress())
                .accessibilityLabel("Back")
                .padding(.leading, 14)
            }
    }

    private func hero(compact: Bool, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            ZStack {
                StudioLoader(kind: .generation, onReady: { markReady = $0 })
                    .opacity(markReady ? 1 : 0)
                if !markReady {
                    Image("GenerationMark").resizable().scaledToFit()
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: compact ? min(190, height * 0.31) : 232)
            .accessibilityHidden(true)

            Text("Ideas in motion.")
                .font(.system(size: compact ? headingSize * 25 / 29 : headingSize, weight: .bold))
                .tracking(-1.5)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 10)

            Text("Your animation is taking shape.")
                .font(.footnote)
                .tracking(-0.2)
                .foregroundStyle(generationColor(0xE6EFD1, opacity: 0.72))
                .padding(.top, 9)

            VStack(spacing: 10) {
                progressTrack
                HStack(alignment: .firstTextBaseline) {
                    Text(phase)
                    Spacer(minLength: 8)
                    Text(percent).monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(generationColor(0xE5EDCB, opacity: 0.76))
            }
            .frame(maxWidth: 286)
            .padding(.top, compact ? 18 : 27)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Generation progress")
            .accessibilityValue("\(phase), \(percent)")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var progressTrack: some View {
        GeometryReader { geometry in
            let width = geometry.size.width * progress
            Capsule().fill(generationColor(0xF4FFDD, opacity: 0.13))
                .overlay(alignment: .leading) {
                    LinearGradient(colors: [generationColor(0x8AB83D), generationColor(0xD9FA94)],
                                   startPoint: .leading, endPoint: .trailing)
                        .overlay {
                            if !reduceMotion {
                                TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                                    let time = timeline.date.timeIntervalSinceReferenceDate
                                    let position = time.truncatingRemainder(dividingBy: 2.8) / 2.8
                                    LinearGradient(colors: [.clear, generationColor(0xF0FFCF, opacity: 0.73), .clear],
                                                   startPoint: .leading, endPoint: .trailing)
                                        .offset(x: width * (2.2 * position - 1.1))
                                }
                            }
                        }
                        .frame(width: width)
                        .clipShape(.capsule)
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: progress)
        }
        .frame(height: 5)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text(project.revisionNotes == nil ? "Your prompt" : "Requested change")
                    .font(.system(size: labelSize, weight: .semibold))
                    .tracking(1.4)
                    .textCase(.uppercase)
                    .foregroundStyle(generationColor(0xC4D3AA, opacity: 0.8))
                Text(project.revisionNotes ?? project.brief)
                    .font(.footnote.weight(.medium))
                    .tracking(-0.25)
                    .foregroundStyle(generationColor(0xEEF4E1))
                    .lineLimit(5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
            .padding(.horizontal, 13)
            .background(generationColor(0xE0F4B6, opacity: 0.045), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(generationColor(0xE3F8C2, opacity: 0.085)) }

            Text("\(project.format.duration) seconds · \(project.format.aspectRatio.rawValue)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(generationColor(0xD2DFB3, opacity: 0.70))
                .multilineTextAlignment(.center)
                .padding(.top, 13)
                .padding(.bottom, 14)

            Button(action: cancel) {
                Text("Cancel generation")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(generationColor(0xF0F4E5))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(StudioPress())
        }
        .frame(maxWidth: 280)
    }
}

private struct GenerationLayout: Layout {
    let viewportHeight: CGFloat
    let heroCenter: CGFloat
    private let gap: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let heights = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)).height }
        return CGSize(width: width, height: max(viewportHeight, heights.reduce(2 * gap, +)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widthProposal = ProposedViewSize(width: bounds.width, height: nil)
        let headerHeight = subviews[0].sizeThatFits(widthProposal).height
        let heroHeight = subviews[1].sizeThatFits(widthProposal).height
        let footerTop = bounds.height - subviews[2].sizeThatFits(widthProposal).height
        let heroTop = min(max(heroCenter - heroHeight / 2, headerHeight + gap), footerTop - heroHeight - gap)

        for (subview, top) in zip(subviews, [0, heroTop, footerTop]) {
            subview.place(at: CGPoint(x: bounds.midX, y: bounds.minY + top), anchor: .top, proposal: widthProposal)
        }
    }
}

private struct GenerationBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let time = reduceMotion ? 0 : max(0, timeline.date.timeIntervalSince(start))
            Canvas(opaque: true) { context, size in
                let bounds = Path(CGRect(origin: .zero, size: size))
                context.fill(bounds, with: .color(generationColor(0x10170B)))

                var blurred = context
                blurred.addFilter(.blur(radius: 64))
                blurred.drawLayer { mesh in
                    mesh.translateBy(x: size.width / 2, y: size.height / 2)
                    let drift = cycle(time, period: 12)
                    mesh.rotate(by: .degrees(-12 + 27 * drift))
                    let scale = 1 + 0.12 * drift
                    mesh.scaleBy(x: scale, y: scale)

                    let width = size.width * 1.5
                    let height = size.height * 1.5
                    let ellipse = CGSize(width: width * 0.68, height: height * 0.65)
                    let sweep = cycle(time, period: 8)
                    let returnSweep = cycle(time, period: 10)
                    let lowSweep = cycle(time, period: 11)
                    let highSweep = cycle(time, period: 9)
                    blob(mesh, ellipse, center: CGPoint(x: width * -0.28, y: height * -0.225),
                         x: 0.45 * sweep, y: 0.30 * sweep, scale: 1 + 0.2 * sweep, color: generationColor(0x627E24))
                    blob(mesh, ellipse, center: CGPoint(x: width * 0.24, y: height * 0.235),
                         x: -0.42 * returnSweep, y: -0.35 * returnSweep, scale: 1.1 - 0.2 * returnSweep, color: generationColor(0x405A17))
                    blob(mesh, ellipse, center: CGPoint(x: width * -0.26, y: height * 0.175),
                         x: 0.45 * lowSweep, y: 0.30 * lowSweep, scale: 1 + 0.2 * lowSweep, color: generationColor(0x161E0D))
                    blob(mesh, ellipse, center: CGPoint(x: width * 0.38, y: height * -0.075),
                         x: -0.42 * highSweep, y: -0.35 * highSweep, scale: 1.1 - 0.2 * highSweep,
                         color: generationColor(0x829E38, opacity: 0.65))
                }

                let shade = Gradient(stops: [
                    .init(color: generationColor(0x080D07, opacity: 0.60), location: 0),
                    .init(color: generationColor(0x0C1409, opacity: 0.10), location: 0.43),
                    .init(color: generationColor(0x10170C, opacity: 0.27), location: 0.66),
                    .init(color: generationColor(0x080D07, opacity: 0.87), location: 1),
                ])
                context.fill(bounds, with: .linearGradient(shade, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            }
        }
        .accessibilityHidden(true)
    }

    private func cycle(_ time: Double, period: Double) -> Double {
        (1 - cos(2 * .pi * time / period)) / 2
    }

    private func blob(_ context: GraphicsContext, _ size: CGSize, center: CGPoint,
                      x: Double, y: Double, scale: Double, color: Color) {
        let width = size.width * scale
        let height = size.height * scale
        let rect = CGRect(x: center.x + x * size.width - width / 2,
                          y: center.y + y * size.height - height / 2,
                          width: width, height: height)
        context.fill(Path(ellipseIn: rect), with: .color(color))
    }
}

private func generationColor(_ hex: UInt32, opacity: Double = 1) -> Color {
    Color(red: Double((hex >> 16) & 0xFF) / 255,
          green: Double((hex >> 8) & 0xFF) / 255,
          blue: Double(hex & 0xFF) / 255,
          opacity: opacity)
}
