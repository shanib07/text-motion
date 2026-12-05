import AVKit
import SwiftUI

struct PreviewExportView: View {
    let project: ProjectModel
    @State private var playback = PreviewPlayback()
    @State private var showingVideo = false
    @State private var webFailure = false
    @State private var attempt = 0

    var body: some View {
        if project.isDirectVideo {
            directVideo
        } else {
            storyboardPreview
        }
    }

    private var directVideo: some View {
        VStack(spacing: 16) {
            if let video = project.video {
                GeneratedVideoPlayer(url: video)
                    .id(video)
                    .clipShape(.rect(cornerRadius: 14))
                share(video)
            } else if !project.isBusy {
                Button("Export MP4", action: project.export)
                    .buttonStyle(MotionButtonStyle())
            }
            ProjectStatus(project: project)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MotionTheme.background.ignoresSafeArea())
        .navigationTitle("Video")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New Video", action: project.showCreate).disabled(project.isBusy)
            }
        }
    }

    private var storyboardPreview: some View {
        VStack(spacing: 10) {
            HStack {
                Text("1080 × 1920  ·  \(project.motionDirection?.fps ?? 30) fps")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                if project.isSample { SampleLabel() }
                else if project.usesLocalMotion {
                    Text("Storyboard motion")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)

            ZStack {
                if let artifact = project.animation {
                    ArtifactWebView(artifact: artifact, playback: playback) { state in
                        webFailure = state == .failed
                    }
                    .id("\(artifact.id)/\(attempt)")
                }
                if !playback.isReady && !webFailure && playback.error == nil {
                    ProgressView("Loading preview…")
                }
            }
            .frame(maxHeight: .infinity)
            .clipShape(.rect(cornerRadius: 14))
            .padding(.horizontal, 20)
            .layoutPriority(1)

            VStack(spacing: 10) {
                controls
                if webFailure || playback.error != nil {
                    Text(playback.error ?? "The animation preview could not load.").font(.subheadline)
                    Button("Reload Preview") {
                        webFailure = false
                        attempt += 1
                    }
                }
                if let review = project.motionReview {
                    if review.status == "revision_suggested" {
                        Text(review.notes ?? "Frame review suggests revising this storyboard.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Review Storyboard", action: project.showStoryboard).disabled(project.isBusy)
                    } else {
                        Text(review.status == "reviewed" ? "Rendered frames reviewed" : "Technical checks only")
                            .font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier("Frame review status")
                    }
                }
                ProjectStatus(project: project)
                exportControls
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
        }
        .padding(.top, 6)
        .background(MotionTheme.background.ignoresSafeArea())
        .navigationTitle("Preview / Export")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Storyboard", action: project.showStoryboard).disabled(project.isBusy)
            }
        }
        .sheet(isPresented: $showingVideo) {
            if let file = project.video { ExportedVideoView(url: file) }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button(action: playback.toggle) {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(MotionTheme.panel, in: .rect(cornerRadius: 11))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playback.isPlaying ? "Pause Preview" : "Play Preview")
            .accessibilityIdentifier("Preview playback")
            .disabled(!playback.canToggle)

            Slider(value: Binding(get: { playback.position }, set: playback.seek), in: 0...playback.duration) {
                Text("Preview position")
            }
            .accessibilityIdentifier("Preview position")
            .disabled(!playback.isReady)

            Text(String(format: "%.1f / %.1f s", playback.position, playback.duration))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("Preview time")
        }
    }

    @ViewBuilder
    private var exportControls: some View {
        if let video = project.video {
            HStack(spacing: 10) {
                Button("Play MP4") { showingVideo = true }
                    .buttonStyle(MotionButtonStyle(primary: false))

                share(video)
            }
        } else {
            Button("Export MP4", action: project.export)
                .buttonStyle(MotionButtonStyle())
                .disabled(project.isBusy)
        }
    }

    private func share(_ video: URL) -> some View {
        ShareLink(item: video) { Label("Share MP4", systemImage: "square.and.arrow.up") }
            .buttonStyle(MotionButtonStyle())
            .accessibilityIdentifier("Share MP4")
    }
}

private struct GeneratedVideoPlayer: View {
    @State private var player: AVPlayer

    init(url: URL) {
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        VideoPlayer(player: player)
            .onDisappear { player.pause() }
    }
}

private struct ExportedVideoView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer
    @State private var seconds = 0.0
    @State private var failure: String?

    init(url: URL) {
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                VideoPlayer(player: player)
                if let failure {
                    Text(failure).font(.subheadline)
                } else {
                    Text(String(format: "%.1f s", seconds))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("MP4 playback time")
                        .accessibilityValue(String(format: "%.1f", seconds))
                        .accessibilityIdentifier("MP4 playback time")
                }
            }
            .padding(16)
            .background(MotionTheme.background.ignoresSafeArea())
            .navigationTitle("Exported MP4")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: dismiss.callAsFunction) }
            }
            .task {
                player.play()
                defer { player.pause() }
                while !Task.isCancelled {
                    if player.currentItem?.status == .failed {
                        failure = "The downloaded MP4 could not be played."
                        return
                    }
                    seconds = max(0, player.currentTime().seconds)
                    do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                }
            }
        }
    }
}
