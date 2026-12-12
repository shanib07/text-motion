import AVFoundation
import Observation
import WebKit

@MainActor
@Observable
final class HyperMotionAudio {
    struct Context {
        let provider: SceneProvider
        let workspace: String
        let brief: String
        let exactCopy: String?
    }

    struct Cue: Codable {
        let time: Double
        let label: String
    }

    struct TimedCopy: Codable {
        let text: String
        let start: Double
        let end: Double?
    }

    struct Timeline: Decodable {
        let width: Int
        let height: Int
        let duration: Double
        let cues: [Cue]
        let onScreenCopy: [String]?
        let timedCopy: [TimedCopy]?
    }

    struct Sound: Identifiable {
        let id: String
        let file: String
        let name: String
        let duration: Double
        let description: String

        init(id: String, entry: Entry) {
            self.id = id
            file = entry.file
            name = entry.name
            duration = entry.duration
            description = entry.description
        }

        struct Entry: Decodable {
            let file: String
            let name: String
            let duration: Double
            let description: String
        }

        var url: URL? {
            Bundle.main.url(forResource: file, withExtension: nil, subdirectory: "RenseiSFX")
        }
    }

    struct Effect: Codable, Identifiable {
        var id = UUID()
        var sound: String
        var label: String
        var start: Double
        var sourceStart = 0.0
        var duration: Double? = nil
        var volume = 0.35
    }

    enum Track: String, Codable, Identifiable {
        case music = "Music"
        case voiceover = "Voiceover"

        var id: Self { self }
        var defaultVolume: Double { self == .music ? 0.22 : 0.85 }
    }

    struct Recording: Codable {
        var url: URL
        let name: String
        let duration: Double
        var start = 0.0
        var volume: Double
    }

    struct VoiceTake: Codable {
        struct Asset: Codable {
            var url: URL
            let read: HyperMotionNarration.Read
            let length: Double
            let spoken: ClosedRange<Double>
        }

        struct Clip: Codable {
            let id: UUID
            var asset: Asset
            let start: Double
            let sourceStart: Double
            let duration: Double
            let rate: Double
        }

        let name: String
        var clips: [Clip]
        var volume: Double
    }

    private struct ProposedEffect: Codable {
        var sound: String
        var label: String?
        var start: Double
        var sourceStart: Double?
        var duration: Double?
        var volume: Double
    }

    private struct Design: Codable {
        let effects: [ProposedEffect]
    }

    private struct SavedAudio: Codable {
        let effects: [Effect]
        let recordings: [Track: Recording]
        let duckMusic: Bool
        let effectsEnabled: Bool
        let voiceoverEnabled: Bool
        let narration: HyperMotionNarration?
        let narrationIDs: [UUID]?
        let voiceTake: VoiceTake?
    }

    private static let defaultSound = "rensei-granular-button-25"

    static let sounds: [Sound] = {
        guard let url = Bundle.main.url(forResource: "manifest", withExtension: "json", subdirectory: "RenseiSFX"),
              let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([String: Sound.Entry].self, from: data) else { return [] }
        return entries.map { Sound(id: $0.key, entry: $0.value) }
            .filter { $0.url != nil }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }()

    private(set) var effects: [Effect] = []
    private(set) var recordings: [Track: Recording] = [:]
    private(set) var duckMusic = true
    private(set) var timeline: Timeline?
    private(set) var isReady = false
    private(set) var playbackTime = 0.0
    private(set) var isPlaying = false
    private(set) var effectsEnabled = true
    private(set) var voiceoverEnabled = true
    private(set) var isMixing = false
    private(set) var activity: String?
    private(set) var progress: Double?
    private(set) var movie: URL?
    private var savedMovie: URL?
    private(set) var error: String?
    private(set) var status: String?
    private(set) var voiceoverProvider = VoiceoverProvider.selected
    private(set) var voiceoverConnected = VoiceoverProvider.selected.key != nil
    private(set) var preferredVoice = VoiceoverProvider.selected.preferredVoice
    private(set) var narration: HyperMotionNarration?
    private(set) var voiceTake: VoiceTake?
    private(set) var voiceoverStatus: String?
    private(set) var voiceCatalog: VoiceoverProvider.Catalog?

    @ObservationIgnored private weak var view: WKWebView?
    @ObservationIgnored private var page: HyperMotionPage?
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var mixTask: Task<Void, Never>?
    @ObservationIgnored private var mixID = UUID()
    @ObservationIgnored private var mixFile: URL?
    @ObservationIgnored private var soundtrack: AVAudioPlayer?
    @ObservationIgnored private var audition: AVAudioPlayer?
    @ObservationIgnored private var directory: URL?
    @ObservationIgnored private var narrationEdited = false
    @ObservationIgnored private var measuredNarrationFeedback: String?
    @ObservationIgnored private let projectDirectory: URL?

    init(projectDirectory: URL? = nil) {
        self.projectDirectory = projectDirectory
    }

    var voiceChoices: [VoiceoverProvider.Voice] {
        (voiceCatalog ?? voiceoverProvider.initialCatalog).available(preferred: preferredVoice)
    }

    var duration: Double { timeline?.duration ?? 1 }
    var canEdit: Bool { isReady && activity == nil }
    var canExport: Bool { canEdit && !isMixing && (!hasEnabledAudio || mixFile != nil) }
    var isExporting: Bool { progress != nil || activity == "Saving to Photos…" }
    var movieSavedToPhotos: Bool { movie != nil && movie == savedMovie }
    var hasVoiceover: Bool { voiceTake != nil || recordings[.voiceover] != nil }
    private var hasEnabledAudio: Bool {
        (effectsEnabled && !effects.isEmpty) || (voiceoverEnabled && hasVoiceover) || recordings[.music] != nil
    }

    func attach(_ view: WKWebView, page: HyperMotionPage, timeline: Timeline) {
        let isNewPage = self.page?.id != page.id
        let isRevision = page.revisionOf != nil && page.revisionOf == self.page?.id
        let durationChanged = self.timeline?.duration != timeline.duration
        if isNewPage {
            if isRevision {
                movie = nil
            } else {
                reset()
            }
            self.page = page
        }
        self.timeline = timeline
        self.view = view
        playbackTime = 0
        isPlaying = false
        isReady = true
        if isNewPage, !isRevision, let projectDirectory {
            restoreAudio(from: projectDirectory)
        } else if isRevision && durationChanged {
            refreshMix()
        }
    }

    func detach(_ view: WKWebView) {
        guard self.view === view else { return }
        operation?.cancel()
        stopAudition()
        soundtrack?.pause()
        self.view = nil
        isReady = false
        isPlaying = false
    }

    func reset() {
        operation?.cancel()
        mixTask?.cancel()
        stopAudition()
        soundtrack?.stop()
        soundtrack = nil
        mixID = UUID()
        mixFile = nil
        page = nil
        view = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
        effects = []
        effectsEnabled = true
        voiceoverEnabled = true
        recordings = [:]
        narration = nil
        narrationEdited = false
        measuredNarrationFeedback = nil
        voiceoverStatus = nil
        voiceTake = nil
        duckMusic = true
        timeline = nil
        isReady = false
        playbackTime = 0
        isPlaying = false
        isMixing = false
        activity = nil
        progress = nil
        movie = nil
        savedMovie = nil
        error = nil
        status = nil
    }

    func cancel() { operation?.cancel() }

    func follow(_ view: WKWebView, time: Double, paused: Bool, rate: Double, volume: Double) {
        guard self.view === view, time.isFinite, rate.isFinite, volume.isFinite else { return }
        playbackTime = time
        isPlaying = !paused
        guard let soundtrack else { return }
        guard !paused, progress == nil, time >= 0, time < soundtrack.duration else {
            soundtrack.pause()
            return
        }
        soundtrack.volume = Float(min(1, max(0, volume)))
        soundtrack.rate = Float(min(2, max(0.5, rate)))
        if !soundtrack.isPlaying || abs(soundtrack.currentTime - time) > 0.1 {
            soundtrack.currentTime = time
        }
        if !soundtrack.isPlaying { soundtrack.play() }
    }

    func pausePreview() {
        soundtrack?.pause()
        view?.evaluateJavaScript("document.querySelector('hyperframes-player').pause()")
    }

    func togglePlayback() {
        guard isReady else { return }
        if isPlaying {
            pausePreview()
        } else {
            view?.evaluateJavaScript("""
                (() => {
                    const player = document.querySelector('hyperframes-player');
                    if (player.currentTime >= player.duration - 0.025) player.seek(0);
                    player.play();
                })();
                """)
        }
    }

    func seekPreview(to time: Double) {
        guard isReady, time.isFinite else { return }
        let position = max(0, min(duration, time))
        playbackTime = position
        view?.callAsyncJavaScript("document.querySelector('hyperframes-player').seek(time);",
                                  arguments: ["time": position], in: nil, in: .page, completionHandler: nil)
    }

    func setEffectsEnabled(_ enabled: Bool) {
        guard canEdit else { return }
        effectsEnabled = enabled
        refreshMix()
    }

    func setVoiceoverEnabled(_ enabled: Bool) {
        guard canEdit else { return }
        voiceoverEnabled = enabled
        refreshMix()
    }

    func listen(to id: String) {
        guard let url = Self.sounds.first(where: { $0.id == id })?.url else { return }
        do {
            pausePreview()
            stopAudition()
            try activateAudio()
            audition = try AVAudioPlayer(contentsOf: url)
            audition?.volume = 0.65
            audition?.play()
        } catch {
            self.error = "This sound could not be played."
        }
    }

    func stopAudition() {
        audition?.stop()
        audition = nil
    }

    func generate(notes: String = "") {
        guard canEdit, let page, let timeline else { return }
        let previous = effects
        let isRevision = !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        pausePreview()
        begin(isRevision ? "Revising effects…" : "Choosing effects…", pageID: page.id) {
            guard !Self.sounds.isEmpty else {
                throw HyperMotionPage.Failure(message: "The bundled sound effects are missing.")
            }
            do {
                self.effects = try await Self.design(page.audioContext, timeline: timeline,
                                                     previous: previous, notes: notes)
                self.status = self.effects.isEmpty ? "No effects placed" : "Effects ready"
            } catch {
                try Task.checkCancellation()
                guard !isRevision, previous.isEmpty else { throw error }
                self.effects = Self.localEffects(for: timeline)
                self.status = "Used offline effects because AI selection was unavailable."
            }
            self.effectsEnabled = true
            self.refreshMix()
        }
    }

    func selectVoiceoverProvider(_ provider: VoiceoverProvider) {
        guard provider != voiceoverProvider else { return }
        provider.select()
        voiceoverProvider = provider
        voiceoverConnected = provider.key != nil
        preferredVoice = provider.preferredVoice
        voiceCatalog = nil
        measuredNarrationFeedback = nil
        if narration != nil { narration?.voiceID = preferredVoice ?? "" }
        voiceoverStatus = voiceTake == nil ? nil : "Generate Voiceover to use \(provider.rawValue)."
    }

    func setPreferredVoice(_ value: String) {
        let id = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.isEmpty || voiceoverProvider.validVoiceID(id) else { return }
        preferredVoice = id.isEmpty ? nil : id
        voiceoverProvider.savePreferredVoice(preferredVoice)
        if let preferredVoice {
            editNarration { $0.voiceID = preferredVoice }
        }
    }

    func connectVoiceover(key: String) async throws {
        let next = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.isEmpty, next.utf8.allSatisfy({ (33...126).contains($0) }) else { throw SceneError.invalidKey }
        let provider = voiceoverProvider
        let available = try await provider.catalog(key: next)
        try Task.checkCancellation()
        guard provider == voiceoverProvider else { return }
        try provider.saveKey(next)
        voiceCatalog = available
        voiceoverConnected = true
    }

    func reloadVoiceCatalog() async throws {
        let provider = voiceoverProvider
        guard let key = provider.key else { throw HyperMotionPage.Failure(message: "Connect \(provider.rawValue) in Voiceover Settings.") }
        let language = narration.flatMap { VoiceoverProvider.languageCode($0.language) }
        let available = try await provider.catalog(key: key, language: language)
        try Task.checkCancellation()
        guard provider == voiceoverProvider else { return }
        voiceCatalog = available
    }

    func disconnectVoiceover() throws {
        try voiceoverProvider.removeKey()
        voiceoverConnected = false
        voiceCatalog = nil
        voiceoverStatus = nil
    }

    func editNarration(_ update: (inout HyperMotionNarration) -> Void) {
        guard canEdit, var draft = narration else { return }
        update(&draft)
        narration = draft
        narrationEdited = true
        measuredNarrationFeedback = nil
        voiceoverStatus = voiceTake == nil ? nil : "Generate Voiceover to apply edits."
        saveAudio()
    }

    func editNarrationLine(_ id: UUID, change: (inout HyperMotionNarration.Line) -> Void) {
        editNarration { draft in
            guard let index = draft.lines.firstIndex(where: { $0.id == id }) else { return }
            change(&draft.lines[index])
        }
    }

    func addNarrationLine() {
        guard canEdit else { return }
        var draft = narration ?? .init(language: "en", voiceID: preferredVoice ?? voiceChoices.first?.id ?? "", lines: [])
        guard draft.lines.count < HyperMotionNarration.maxLines else { return }
        let gap = HyperMotionNarration.minimumGap
        let occupied = draft.lines.sorted { $0.start < $1.start }
        var from = 0.0
        var to = duration
        for line in occupied {
            if line.start - gap - from >= 0.25 {
                to = line.start - gap
                break
            }
            from = max(from, line.end + gap)
        }
        guard to - from >= 0.25 else {
            error = "Make space between the existing lines before adding another."
            return
        }
        draft.lines.append(.init(text: "", start: from, end: min(to, from + 2.5), delivery: .natural, verbatim: true))
        narration = draft
        narrationEdited = true
        error = nil
        voiceoverStatus = voiceTake == nil ? nil : "Generate Voiceover to apply edits."
        saveAudio()
    }

    func removeNarrationLine(_ id: UUID) {
        editNarration { $0.lines.removeAll { $0.id == id } }
        guard canEdit, let take = voiceTake, let removed = take.clips.first(where: { $0.id == id }) else { return }
        voiceTake?.clips.removeAll { $0.id == id }
        if voiceTake?.clips.isEmpty == true { voiceTake = nil }
        refreshMix()
        removeTemporaryRecording(removed.asset.url)
    }

    func generateVoiceover() {
        let provider = voiceoverProvider
        guard canEdit, let page, let timeline, let key = provider.key else { return }
        pausePreview()
        begin("Planning voiceover…", pageID: page.id) {
            if self.voiceCatalog == nil { try await self.reloadVoiceCatalog() }
            guard let defaultVoice = self.voiceChoices.first else {
                throw HyperMotionPage.Failure(message: "Choose a voice in Voiceover Settings before recording.")
            }
            let current = self.narration
            var feedback: [String] = []
            if let current, self.voiceTake == nil, !self.narrationEdited {
                feedback = current.pacingFeedback(duration: timeline.duration)
                if let measured = self.measuredNarrationFeedback { feedback.append(measured) }
            }
            var draft: HyperMotionNarration
            if let current, current.lines.contains(where: \.hasText), feedback.isEmpty {
                draft = current
                if draft.voiceID.isEmpty { draft.voiceID = self.preferredVoice ?? defaultVoice.id }
            } else {
                let existingVoice = self.voiceChoices.first(where: { $0.id == current?.voiceID })?.id
                draft = try await HyperMotionNarration.plan(page.audioContext, timeline: timeline,
                    voices: self.voiceChoices, preferred: self.preferredVoice ?? existingVoice, feedback: feedback)
                self.narrationEdited = false
            }
            self.narration = draft
            self.measuredNarrationFeedback = nil
            do {
                try await self.renderVoiceover(draft, provider: provider, key: key, context: page.audioContext)
            } catch let fit as ReadTooLong {
                if !self.narrationEdited, draft.lines.allSatisfy({ !$0.verbatim }) {
                    let actual = fit.actual.formatted(.number.precision(.fractionLength(1)))
                    let available = fit.available.formatted(.number.precision(.fractionLength(1)))
                    self.measuredNarrationFeedback = "The recording for line \(fit.line) needed \(actual)s and had \(available)s available. Replan with shorter phrases."
                }
                throw fit
            }
        }
    }

    nonisolated private static let maximumVoiceRate = 1.25
    private static let maximumVoiceExtension = 0.35

    private struct ReadTooLong: LocalizedError {
        let line: Int
        let actual: Double
        let available: Double
        var errorDescription: String? {
            let seconds = (actual / HyperMotionAudio.maximumVoiceRate - available) * 10
            let extra = (max(1, seconds.rounded(.up)) / 10).formatted(.number.precision(.fractionLength(1)))
            return "Voiceover line \(line) needs \(extra)s more. Shorten it or widen its time window."
        }
    }

    private func renderVoiceover(_ draft: HyperMotionNarration, provider: VoiceoverProvider, key: String,
                                 context: Context) async throws {
        var fitted = draft
        fitted.lines = try draft.validatedLines(duration: duration)
        let previous = voiceTake
        let cached = Dictionary(uniqueKeysWithValues: (previous?.clips ?? []).map { ($0.id, $0.asset) })
        var rendered: [VoiceTake.Clip] = []
        var spokenLines: [HyperMotionNarration.Line] = []
        var firstOverflow: ReadTooLong?
        var created = Set<URL>()
        defer {
            let keep = Set((voiceTake?.clips ?? []).map { $0.asset.url })
            for file in created.subtracting(keep) { try? FileManager.default.removeItem(at: file) }
        }
        voiceoverStatus = nil

        for index in fitted.lines.indices {
            try Task.checkCancellation()
            var line = fitted.lines[index]
            activity = "Recording line \(index + 1) of \(fitted.lines.count)…"
            let before = index > 0 ? fitted.lines[index - 1].spokenText : nil
            let after = index + 1 < fitted.lines.count ? fitted.lines[index + 1].spokenText : nil
            let nextStart = index + 1 < fitted.lines.count ? fitted.lines[index + 1].start : nil
            let latestEnd = line.timingLocked ? line.end : max(line.end, min(
                line.end + Self.maximumVoiceExtension,
                nextStart.map { $0 - HyperMotionNarration.minimumGap } ?? duration
            ))
            func prepare(_ line: HyperMotionNarration.Line) async throws -> (VoiceTake.Clip, Double) {
                let read = fitted.read(line, provider: provider)
                let asset: VoiceTake.Asset
                if let old = cached[line.id], old.read == read {
                    asset = old
                } else {
                    let recorded = try await recordSpeech(read, key: key, previous: before, next: after)
                    created.insert(recorded.url)
                    asset = recorded
                }
                return try placeSpeech(asset, in: line, latestEnd: latestEnd, number: index + 1)
            }

            let placed: (clip: VoiceTake.Clip, end: Double)
            do {
                placed = try await prepare(line)
            } catch let fit as ReadTooLong where !line.verbatim {
                let original = line
                var measured = fit
                if let compact = line.compactText, compact != line.spokenText, !compact.isEmpty {
                    var alternate = line
                    alternate.text = compact
                    alternate.compactText = nil
                    activity = "Recording concise line \(index + 1)…"
                    do {
                        let take = try await prepare(alternate)
                        alternate.end = take.1
                        spokenLines.append(alternate)
                        rendered.append(take.0)
                        continue
                    } catch let overflow as ReadTooLong {
                        line = alternate
                        measured = overflow
                    }
                }
                activity = "Shortening line \(index + 1)…"
                guard let shorter = try await fitted.shorten(line, context: context, readingLength: measured.actual,
                                                             available: measured.available) else {
                    if firstOverflow == nil { firstOverflow = measured }
                    continue
                }
                line = shorter
                if line.spokenText == original.spokenText {
                    if firstOverflow == nil { firstOverflow = measured }
                    continue
                }
                activity = "Recording shorter line \(index + 1)…"
                do {
                    placed = try await prepare(line)
                } catch let overflow as ReadTooLong {
                    if firstOverflow == nil { firstOverflow = overflow }
                    continue
                }
            }
            line.end = placed.end
            fitted.lines[index] = line
            spokenLines.append(line)
            rendered.append(placed.clip)
        }

        try Task.checkCancellation()
        if rendered.isEmpty, let firstOverflow { throw firstOverflow }
        let omitted = fitted.lines.count - spokenLines.count
        fitted.lines = spokenLines
        let imported = recordings.removeValue(forKey: .voiceover)
        let name = voiceChoices.first(where: { $0.id == draft.voiceID })?.name ?? "Voiceover"
        voiceTake = VoiceTake(name: "\(provider.rawValue) · \(name)", clips: rendered,
                              volume: previous?.volume ?? imported?.volume ?? Track.voiceover.defaultVolume)
        narration = fitted
        voiceoverEnabled = true
        refreshMix()
        voiceoverStatus = omitted == 0 ? "Voiceover ready" :
            "Voiceover ready. \(omitted) \(omitted == 1 ? "line needed" : "lines needed") more time."

        let retained = Set(rendered.map { $0.asset.url })
        for old in previous?.clips ?? [] where !retained.contains(old.asset.url) {
            removeTemporaryRecording(old.asset.url)
        }
        if let imported { removeTemporaryRecording(imported.url) }
    }

    private func recordSpeech(_ read: HyperMotionNarration.Read, key: String,
                              previous: String?, next: String?) async throws -> VoiceTake.Asset {
        let speech = try await read.provider.speak(read, key: key, previous: previous, next: next)
        try Task.checkCancellation()
        let target = try recordingDirectory().appending(path: "\(UUID().uuidString).wav")
        do {
            let wave = speech.audio.withUnsafeBytes { PCM16Wave.wrap($0, sampleRate: VoiceoverProvider.sampleRate, channels: 1) }
            try wave.write(to: target, options: .atomic)
            let length = try await HyperMotionMedia.audioDuration(target)
            try Task.checkCancellation()
            let spoken = speech.spokenRange.flatMap { range in
                range.lowerBound < length ? range.lowerBound...min(range.upperBound, length) : nil
            } ?? 0...length
            return VoiceTake.Asset(url: target, read: read, length: length, spoken: spoken)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    private func placeSpeech(_ asset: VoiceTake.Asset, in line: HyperMotionNarration.Line, latestEnd: Double,
                             number: Int) throws -> (VoiceTake.Clip, Double) {
        let speechLength = asset.spoken.upperBound - asset.spoken.lowerBound
        let naturalEnd = ((line.start + speechLength) * 100).rounded(.up) / 100
        let end = min(latestEnd, max(line.end, naturalEnd))
        let available = end - line.start
        guard speechLength <= available * Self.maximumVoiceRate + 0.0001 else {
            throw ReadTooLong(line: number, actual: speechLength, available: available)
        }
        let rate = speechLength > available ? min(Self.maximumVoiceRate, (speechLength + 0.025) / available) : 1
        let preroll = min(0.015, line.start, asset.spoken.lowerBound / rate)
        let sourceStart = asset.spoken.lowerBound - preroll * rate
        let start = line.start - preroll
        let length = min((asset.length - sourceStart) / rate, end - start, speechLength / rate + preroll + 0.045)
        return (VoiceTake.Clip(id: line.id, asset: asset, start: start, sourceStart: sourceStart,
                               duration: length, rate: rate), end)
    }

    func addEffect() {
        guard canEdit, effects.count < 48,
              let sound = Self.sounds.first(where: { $0.id == Self.defaultSound }) else { return }
        effects.append(Effect(sound: sound.id, label: "Sound effect", start: 0))
        effectsEnabled = true
        refreshMix()
    }

    func edit(_ id: Effect.ID, change: (inout Effect) -> Void) {
        guard canEdit, let index = effects.firstIndex(where: { $0.id == id }) else { return }
        change(&effects[index])
        refreshMix()
    }

    func remove(_ id: Effect.ID) {
        guard canEdit else { return }
        effects.removeAll { $0.id == id }
        refreshMix()
    }

    func importAudio(_ source: URL, as track: Track) {
        guard canEdit, let page else { return }
        begin("Importing audio…", pageID: page.id) {
            let accessed = source.startAccessingSecurityScopedResource()
            defer { if accessed { source.stopAccessingSecurityScopedResource() } }
            let name = source.lastPathComponent
            let ext = source.pathExtension
            var target = try self.recordingDirectory().appending(path: UUID().uuidString)
            if !ext.isEmpty { target.appendPathExtension(ext) }
            try FileManager.default.copyItem(at: source, to: target)
            do {
                let length = try await HyperMotionMedia.audioDuration(target)
                try Task.checkCancellation()
                if let previous = self.recordings[track] { self.removeTemporaryRecording(previous.url) }
                self.recordings[track] = Recording(url: target, name: name, duration: length, volume: track.defaultVolume)
                if track == .voiceover {
                    self.clearVoiceTake()
                    self.voiceoverEnabled = true
                }
                self.refreshMix()
            } catch {
                try? FileManager.default.removeItem(at: target)
                throw error
            }
        }
    }

    func editRecording(_ track: Track, change: (inout Recording) -> Void) {
        guard canEdit, var recording = recordings[track] else { return }
        change(&recording)
        recordings[track] = recording
        refreshMix()
    }

    func removeRecording(_ track: Track) {
        guard canEdit, let previous = recordings.removeValue(forKey: track) else { return }
        refreshMix()
        removeTemporaryRecording(previous.url)
    }

    func setVoiceTakeVolume(_ volume: Double) {
        guard canEdit, voiceTake != nil else { return }
        voiceTake?.volume = volume
        refreshMix()
    }

    func removeVoiceTake() {
        guard canEdit, voiceTake != nil else { return }
        clearVoiceTake()
        refreshMix()
    }

    private func clearVoiceTake() {
        let clips = voiceTake?.clips ?? []
        voiceTake = nil
        voiceoverStatus = nil
        for clip in clips { removeTemporaryRecording(clip.asset.url) }
    }

    func setDuckMusic(_ enabled: Bool) {
        guard canEdit else { return }
        duckMusic = enabled
        refreshMix()
    }

    func reportImportError(_ error: any Error) { self.error = error.localizedDescription }

    @discardableResult
    func export(quality: HyperMotionMedia.ExportQuality) -> Bool {
        guard canExport, let page, let window = view?.window, let timeline else { return false }
        stopAudition()
        pausePreview()
        progress = 0
        let audio = mixFile
        begin("Exporting \(quality.rawValue) MP4…", pageID: page.id) {
            defer { if self.page?.id == page.id { self.progress = nil } }
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let output = folder.appending(path: "Flow Motion.mp4")
            do {
                let canvas = CGSize(width: timeline.width, height: timeline.height)
                try await HyperMotionWebView.capture(page, canvas: canvas, in: window) { captureView in
                    try await HyperMotionMedia.writeMovie(from: captureView, timeline: timeline,
                        aspectRatio: page.requestedFormat.aspectRatio, quality: quality, audio: audio, to: output) {
                        self.progress = $0
                    }
                }
                try Task.checkCancellation()
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
            self.movie = output
            self.progress = nil
            self.activity = "Saving to Photos…"
            try await HyperMotionMedia.saveToPhotos(output)
            if self.movie == output { self.savedMovie = output }
        }
        return true
    }

    private func begin(_ label: String, pageID: UUID, work: @escaping @MainActor () async throws -> Void) {
        activity = label
        error = nil
        operation = Task {
            do {
                try await work()
            } catch {
                if !Task.isCancelled, page?.id == pageID { self.error = error.localizedDescription }
            }
            if page?.id == pageID {
                activity = nil
                operation = nil
            }
        }
    }

    private func workingDirectory() throws -> URL {
        if let directory { return directory }
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directory = url
        return url
    }

    private func recordingDirectory() throws -> URL {
        guard let projectDirectory else { return try workingDirectory() }
        try FileManager.default.createDirectory(at: projectDirectory, withIntermediateDirectories: true)
        return projectDirectory
    }

    private func removeTemporaryRecording(_ url: URL) {
        if projectDirectory == nil { try? FileManager.default.removeItem(at: url) }
    }

    private func restoreAudio(from directory: URL) {
        let url = directory.appending(path: "mix.plist")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let saved = try PropertyListDecoder().decode(SavedAudio.self, from: Data(contentsOf: url))
            effects = saved.effects
            duckMusic = saved.duckMusic
            effectsEnabled = saved.effectsEnabled
            voiceoverEnabled = saved.voiceoverEnabled
            narration = saved.narration
            if let ids = saved.narrationIDs, let count = narration?.lines.count, ids.count == count {
                for index in ids.indices { narration?.lines[index].id = ids[index] }
            }
            recordings = saved.recordings.mapValues { recording in
                var recording = recording
                recording.url = directory.appending(path: recording.url.lastPathComponent)
                return recording
            }
            voiceTake = saved.voiceTake
            for index in voiceTake?.clips.indices ?? 0..<0 {
                guard let name = voiceTake?.clips[index].asset.url.lastPathComponent else { continue }
                voiceTake?.clips[index].asset.url = directory.appending(path: name)
            }
            refreshMix(save: false)
        } catch {
            self.error = "The saved audio mix could not be opened."
        }
    }

    private func saveAudio() {
        guard projectDirectory != nil else { return }
        do {
            let directory = try recordingDirectory()
            let saved = SavedAudio(effects: effects, recordings: recordings, duckMusic: duckMusic,
                                   effectsEnabled: effectsEnabled, voiceoverEnabled: voiceoverEnabled,
                                   narration: narration, narrationIDs: narration?.lines.map(\.id), voiceTake: voiceTake)
            try PropertyListEncoder().encode(saved).write(to: directory.appending(path: "mix.plist"), options: .atomic)
            let retained = Set(recordings.values.map { $0.url.lastPathComponent }
                               + (voiceTake?.clips ?? []).map { $0.asset.url.lastPathComponent })
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for file in files where UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil
                && !retained.contains(file.lastPathComponent) {
                try? FileManager.default.removeItem(at: file)
            }
        } catch {
            self.error = "The audio changes could not be saved."
        }
    }

    private func refreshMix(save: Bool = true) {
        movie = nil
        error = nil
        if save { saveAudio() }
        mixTask?.cancel()
        let id = UUID()
        mixID = id
        soundtrack?.stop()
        soundtrack = nil
        if let mixFile { try? FileManager.default.removeItem(at: mixFile) }
        mixFile = nil
        isMixing = hasEnabledAudio
        guard hasEnabledAudio else { return }

        let length = duration
        let tracks = tracksForMix()
        let shouldDuck = duckMusic
        mixTask = Task {
            defer {
                if mixID == id {
                    isMixing = false
                    mixTask = nil
                }
            }
            do {
                try await Task.sleep(for: .milliseconds(180))
                let path = try workingDirectory().appending(path: "\(id.uuidString).wav")
                do {
                    try await HyperMotionMedia.mix(tracks, duration: length, duckMusic: shouldDuck, to: path)
                    try Task.checkCancellation()
                    let player = try AVAudioPlayer(contentsOf: path)
                    try activateAudio()
                    player.enableRate = true
                    player.prepareToPlay()
                    soundtrack = player
                    mixFile = path
                } catch {
                    try? FileManager.default.removeItem(at: path)
                    throw error
                }
            } catch {
                if !Task.isCancelled, mixID == id { self.error = error.localizedDescription }
            }
        }
    }

    private func activateAudio() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, options: .mixWithOthers)
        try session.setActive(true)
    }

    private func tracksForMix() -> [HyperMotionMedia.Clip] {
        let effects = (effectsEnabled ? effects : []).compactMap { effect -> HyperMotionMedia.Clip? in
            guard let sound = Self.sounds.first(where: { $0.id == effect.sound }), let url = sound.url else { return nil }
            let length = min(effect.duration ?? sound.duration, sound.duration - effect.sourceStart)
            return .init(url: url, start: effect.start, sourceStart: effect.sourceStart,
                         duration: length, volume: effect.volume, track: nil)
        }
        let imported = recordings.filter { $0.key != .voiceover || voiceoverEnabled }.map { track, file in
            HyperMotionMedia.Clip(url: file.url, start: file.start, sourceStart: 0,
                                  duration: file.duration, volume: file.volume, track: track)
        }
        let speech = (voiceoverEnabled ? voiceTake : nil).map { take in
            take.clips.map {
                HyperMotionMedia.Clip(url: $0.asset.url, start: $0.start, sourceStart: $0.sourceStart,
                                      duration: $0.duration, volume: take.volume, track: .voiceover, rate: $0.rate)
            }
        } ?? []
        return effects + imported + speech
    }

    private static func localEffects(for timeline: Timeline) -> [Effect] {
        timeline.cues.prefix(16).enumerated().map { index, cue in
            let name = cue.label.lowercased()
            let sound: String
            if name.contains("reveal") || name.contains("logo") || name.contains("end card") {
                sound = "rensei-impact-wobbler-sub-drop"
            } else if ["fan", "sweep", "spin", "transition", "opening"].contains(where: name.contains) {
                sound = "rensei-granular-splash-9"
            } else {
                sound = index.isMultiple(of: 2) ? defaultSound : "rensei-beatbox-click"
            }
            return Effect(sound: sound, label: cue.label, start: cue.time, volume: 0.28)
        }
    }

    private static func design(_ context: Context, timeline: Timeline, previous: [Effect], notes: String) async throws -> [Effect] {
        struct Asset: Encodable {
            let sound: String
            let duration: Double
            let description: String
        }
        struct Input: Encodable {
            let brief: String
            let duration: Double
            let cues: [Cue]
            let sounds: [Asset]
            let currentEffects: [ProposedEffect]
            let notes: String
        }
        let input = Input(brief: context.brief, duration: timeline.duration, cues: timeline.cues,
                          sounds: sounds.map { Asset(sound: $0.id, duration: $0.duration, description: $0.description) },
                          currentEffects: previous.map {
                            ProposedEffect(sound: $0.sound, label: $0.label, start: $0.start, sourceStart: $0.sourceStart,
                                           duration: $0.duration, volume: $0.volume)
                          }, notes: String(notes.prefix(1200)))
        let instructions = """
        Design a sound effects pass for a short motion graphic using the supplied sound catalog.
        Return only a JSON object {"effects":[{"sound":"\(defaultSound)","label":"Phone lands","start":1.2,
        "sourceStart":0,"duration":0.2,"volume":0.35}]}.
        Use only exact sound keys in the catalog. Use seconds. Keep labels short. Set start in the
        composition and sourceStart inside the file. Set duration to the usable portion and volume
        from 0 to 1. Play only inside the composition. Layer up to three sounds for key events.
        Prefer a few distinct accents and leave quiet space. When a sound has a lead-in, use the
        catalog timing hint to place its attack or crest on the cue. Trim longer builds to fit.
        When notes are present, return the complete revised list and preserve any effects the notes
        do not change. Return at most 48 effects.
        """
        let api = SceneAPI()
        let request = try api.makeAudioRequest(JSONEncoder().encode(input), provider: context.provider,
                                               workspace: context.workspace, instructions: instructions)
        let answer = try await api.generate(request, key: request.authorization())
        try Task.checkCancellation()
        guard let first = answer.firstIndex(of: "{"), let last = answer.lastIndex(of: "}"), first <= last else {
            throw HyperMotionPage.Failure(message: "The AI did not return a usable effects list.")
        }
        let design = try JSONDecoder().decode(Design.self, from: Data(answer[first...last].utf8))
        let catalog = Dictionary(uniqueKeysWithValues: sounds.map { ($0.id, $0) })
        let effects = design.effects.prefix(48).compactMap { item -> Effect? in
            guard let sound = catalog[item.sound], (0..<timeline.duration).contains(item.start) else { return nil }
            let offset = min(max(0, item.sourceStart ?? 0), sound.duration - 0.01)
            let available = min(sound.duration - offset, timeline.duration - item.start)
            let length = min(item.duration ?? available, available)
            guard length >= 0.01 else { return nil }
            return Effect(sound: sound.id, label: String((item.label ?? sound.name).prefix(100)), start: item.start,
                          sourceStart: offset, duration: length, volume: min(1, max(0, item.volume)))
        }
        if effects.isEmpty, !design.effects.isEmpty {
            throw HyperMotionPage.Failure(message: "The AI effects did not match this composition or the bundled sounds.")
        }
        return effects.sorted { $0.start < $1.start }
    }
}
