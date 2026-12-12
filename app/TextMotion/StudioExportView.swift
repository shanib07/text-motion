import SwiftUI

struct StudioExportView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    struct Request {
        let quality: HyperMotionMedia.ExportQuality
        let previousMovie: URL?
    }

    let request: Request?
    let audio: HyperMotionAudio
    let close: () -> Void
    let retry: (HyperMotionMedia.ExportQuality) -> Void

    @State private var animationReady: Bool?

    private var movie: URL? { audio.movie == request?.previousMovie ? nil : audio.movie }
    private var rendering: Bool { request != nil && audio.activity != nil }
    private var visible: Bool { request != nil && (animationReady != nil || !rendering) }

    var body: some View {
        ZStack(alignment: .bottom) {
            StudioTheme.lime.ignoresSafeArea()
            StudioLoader(kind: .exporting, exportProgress: rendering ? renderingProgress : nil) {
                animationReady = $0
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)

            if rendering {
                renderingControls
                    .transition(.opacity)
            } else if let request {
                outcomePage(movie: movie, quality: request.quality)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(StudioTheme.ink)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .accessibilityAddTraits(.isModal)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: visible)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: rendering)
    }

    private var renderingProgress: StudioLoader.ExportProgress {
        let progress = audio.progress ?? 0
        let phase: String
        if movie != nil {
            phase = "Saving to Photos"
        } else if progress >= 1 {
            phase = "Finishing video"
        } else if progress > 0 {
            phase = "Rendering frames"
        } else {
            phase = "Preparing video"
        }
        return .init(percent: movie != nil ? 100 : Int((progress * 100).rounded(.down)), phase: phase)
    }

    private var renderingControls: some View {
        let progress = renderingProgress
        return ZStack(alignment: .bottom) {
            ZStack {
                if animationReady == false {
                    progressContent(progress)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .accessibilityRepresentation { progressContent(progress) }

            if movie == nil {
                Button("Cancel export") {
                    audio.cancel()
                    close()
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .foregroundStyle(StudioTheme.ink)
                .background(.white.opacity(0.42), in: .capsule)
                .buttonStyle(StudioPress())
                .padding(.bottom, 16)
            }
        }
    }

    private func progressContent(_ progress: StudioLoader.ExportProgress) -> some View {
        VStack(spacing: 12) {
            Text("Exporting")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Preparing your final video").font(.subheadline)
            ProgressView("\(progress.phase) · \(progress.percent)%", value: Double(progress.percent), total: 100)
                .frame(maxWidth: 260)
                .tint(StudioTheme.ink)
                .accessibilityLabel(progress.phase)
                .accessibilityValue("\(progress.percent)%")
            Text("Please keep the app open").font(.footnote)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func outcomePage(movie: URL?, quality: HyperMotionMedia.ExportQuality) -> some View {
        let exported = movie != nil
        let title = exported ? "Video ready" : "Export failed"
        return VStack(spacing: 0) {
            StudioHeader(title: "Export video", back: close) { EmptyView() }
            ScrollView {
                VStack(spacing: 15) {
                    Image(systemName: exported ? "checkmark" : "arrow.clockwise")
                        .font(.system(size: 32, weight: .semibold))
                        .frame(width: 88, height: 88)
                        .background(StudioTheme.lime, in: .circle)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.largeTitle.bold())
                        .tracking(-1.2)
                        .accessibilityAddTraits(.isHeader)

                    if audio.movieSavedToPhotos && exported {
                        Text("Saved to Photos").font(.subheadline).foregroundStyle(StudioTheme.muted)
                    } else if let error = audio.error {
                        Text(error)
                            .font(.subheadline)
                            .foregroundStyle(StudioTheme.muted)
                            .multilineTextAlignment(.center)
                    }

                    if let movie {
                        ShareLink(item: movie) {
                            StudioPrimaryLabel(title: "Share video", icon: "square.and.arrow.up")
                        }
                        .buttonStyle(StudioPress())
                    } else {
                        Button { retry(quality) } label: {
                            StudioPrimaryLabel(title: "Retry export", icon: "arrow.clockwise")
                        }
                        .buttonStyle(StudioPress())
                        .disabled(!audio.canExport)
                    }
                    Button(exported ? "Done" : "Back to motion", action: close)
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .buttonStyle(StudioPress())
                }
                .padding(.top, 76)
                .padding(.bottom, 24)
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 23)
        .background(StudioTheme.paper.ignoresSafeArea())
    }
}
