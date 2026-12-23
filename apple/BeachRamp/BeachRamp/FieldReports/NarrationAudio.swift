import AVFoundation
import Speech

/// Extract the first audio track (standard AAC on the Duo, alongside spatial audio).
/// Keep silence and pauses. The speech recognizer needs the whole observation.
nonisolated enum NarrationAudio {
    enum Failure: Error { case missingAudio, decode }

    static func extract(_ movie: URL, to url: URL) async throws {
        let asset = AVURLAsset(url: movie)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure.missingAudio }
        let reader = try AVAssetReader(asset: asset)
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: format.settings)
        guard reader.canAdd(output) else { throw Failure.decode }
        reader.add(output)
        guard reader.startReading() else { throw Failure.decode }
        defer { if reader.status == .reading { reader.cancelReading() } }
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        #endif
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let count = sample.numSamples
            guard count > 0,
                  let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
                throw Failure.decode
            }
            pcm.frameLength = AVAudioFrameCount(count)
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count),
                                                               into: pcm.mutableAudioBufferList) == noErr else {
                throw Failure.decode
            }
            try file.write(from: pcm)
        }
        guard reader.status == .completed, file.length > 0 else { throw Failure.decode }
    }

    static func join(_ segments: [String]) -> String {
        segments.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    @available(iOS 26, macOS 26, *)
    static func recognize(_ url: URL) async throws -> String {
        let english = Locale(identifier: "en_US")
        if SpeechTranscriber.isAvailable, await SpeechTranscriber.installedLocales.contains(english) {
            let module = SpeechTranscriber(locale: english, preset: .transcription)
            if let words = try? await analyze(url, module: module, text: { $0.text }), !words.isEmpty {
                return words
            }
        }
        try Task.checkCancellation()
        guard await DictationTranscriber.installedLocales.contains(english) else { return "" }
        let dictation = DictationTranscriber(locale: english, preset: .longDictation)
        return try await analyze(url, module: dictation, text: { $0.text })
    }

    @available(iOS 26, macOS 26, *)
    private static func analyze<M: SpeechModule>(_ url: URL, module: M,
                                                 text: (M.Result) -> AttributedString) async throws -> String {
        let analyzer = SpeechAnalyzer(modules: [module])
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await analyzer.start(inputAudioFile: AVAudioFile(forReading: url), finishAfterFile: true)
            var segments: [String] = []
            for try await result in module.results where result.isFinal {
                try Task.checkCancellation()
                segments.append(String(text(result).characters))
            }
            return join(segments)
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}
