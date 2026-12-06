import AVFoundation
import Observation
import WebKit

@MainActor
@Observable
final class PreviewPlayback {
    private(set) var duration = 10.0
    private(set) var position = 0.0
    private(set) var isReady = false
    private(set) var isPlaying = false
    private(set) var error: String?
    private(set) var isSoundPlaying = false
    private(set) var soundError: String?

    @ObservationIgnored private weak var view: WKWebView?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var soundtrack: AVAudioPlayer?
    private var seeking: Task<Void, Never>?
    @ObservationIgnored private var desiredPosition: Double?
    private var isToggling = false

    var canToggle: Bool { isReady && !isToggling && seeking == nil }

    func attach(_ view: WKWebView, duration: Double) {
        self.view = view
        self.duration = duration
        position = 0
        isReady = true
        error = nil
    }

    func detach(_ view: WKWebView) {
        guard self.view === view else { return }
        useSoundtrack(nil)
        poll?.cancel()
        seeking?.cancel()
        poll = nil
        seeking = nil
        desiredPosition = nil
        view.evaluateJavaScript("window.preview?.pause()")
        self.view = nil
        isReady = false
        isPlaying = false
        isToggling = false
    }

    func useSoundtrack(_ file: URL?) {
        pauseSoundtrack()
        soundtrack = nil
        soundError = nil
        guard let file else { return }
        do {
            soundtrack = try AVAudioPlayer(contentsOf: file)
            if isPlaying { startSoundtrack(at: position) }
        } catch {
            soundError = "The generated audio could not be opened."
        }
    }

    func toggle() {
        guard canToggle, let view else { return }
        isToggling = true
        let shouldPlay = !isPlaying
        if !shouldPlay { pauseSoundtrack() }
        poll?.cancel()
        Task {
            defer { if self.view === view { isToggling = false } }
            do {
                let body = shouldPlay ? "window.preview.play();" : "window.preview.pause();"
                let result = try await view.callAsyncJavaScript(body + " return window.preview.currentTime();", contentWorld: .page)
                guard self.view === view, let seconds = result as? Double else { return }
                position = seconds
                isPlaying = shouldPlay
                if shouldPlay {
                    startSoundtrack(at: seconds)
                    followClock(in: view)
                }
            } catch {
                if self.view === view { fail() }
            }
        }
    }

    func seek(to seconds: Double) {
        guard isReady, !isToggling, let view else { return }
        pauseSoundtrack()
        position = seconds
        desiredPosition = seconds
        poll?.cancel()
        isPlaying = false
        guard seeking == nil else { return }
        seeking = Task {
            defer { if self.view === view { seeking = nil } }
            while let target = desiredPosition, !Task.isCancelled, self.view === view {
                desiredPosition = nil
                do {
                    _ = try await view.callAsyncJavaScript("return window.preview.seek(seconds);",
                        arguments: ["seconds": target], contentWorld: .page)
                } catch {
                    if self.view === view { fail() }
                    return
                }
            }
        }
    }

    private func followClock(in view: WKWebView) {
        poll = Task {
            while !Task.isCancelled && self.view === view {
                do {
                    try await Task.sleep(for: .milliseconds(100))
                    let result = try await view.callAsyncJavaScript("return window.preview.currentTime();", contentWorld: .page)
                    guard !Task.isCancelled, self.view === view, let seconds = result as? Double else { return }
                    position = seconds
                    if seconds >= duration {
                        pauseSoundtrack()
                        isPlaying = false
                        return
                    }
                    if let soundtrack, soundtrack.isPlaying {
                        if abs(soundtrack.currentTime - seconds) > 0.12 { soundtrack.currentTime = seconds }
                    } else {
                        isSoundPlaying = false
                    }
                } catch is CancellationError {
                    return
                } catch {
                    if self.view === view { fail() }
                    return
                }
            }
        }
    }

    private func startSoundtrack(at seconds: Double) {
        guard let soundtrack, seconds < soundtrack.duration else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: .mixWithOthers)
            try session.setActive(true)
            soundtrack.currentTime = seconds
            isSoundPlaying = soundtrack.play()
            soundError = isSoundPlaying ? nil : "The generated audio could not play."
        } catch {
            soundError = "The generated audio could not play."
        }
    }

    private func pauseSoundtrack() {
        soundtrack?.pause()
        isSoundPlaying = false
    }

    private func fail() {
        pauseSoundtrack()
        isReady = false
        isPlaying = false
        desiredPosition = nil
        error = "The animation controls stopped responding. Reload the preview to continue."
    }
}
