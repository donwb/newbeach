import SwiftUI
import AVKit
import BeachStatus

struct FieldEditor: View {
    let book: FieldBook
    let editing: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var draft: FieldReport
    @State private var clip: URL?
    @State private var player: AVPlayer?
    @State private var showingCamera = false
    @State private var speech = SpeechRecognizer(initialSilence: 8)
    @State private var narration = MovieNarration()
    @State private var error: String?
    @State private var confirmDeletion = false
    @State private var saving = false
    @State private var capturedWords: String?
    @State private var recovered: String?

    init(book: FieldBook, report: FieldReport, editing: Bool) {
        self.book = book
        self.editing = editing
        _draft = State(initialValue: report)
    }

    private var isVideo: Bool { draft.source == .video }
    private var listening: Bool { speech.isListening }
    private func appending(_ words: String) -> String {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return [draft.note, text].filter { !$0.isEmpty }.joined(separator: " ")
    }
    private var visibleNote: String { listening ? appending(speech.transcript) : draft.note }
    private var valid: Bool {
        let text = visibleNote
        return !saving && !narration.running && recovered == nil && text.utf8.count <= 8192 &&
            (isVideo ? (editing || clip != nil) : !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Beach", selection: $draft.spot) {
                        ForEach(FieldReport.Spot.allCases, id: \.self) { spot in
                            Text(spot.rawValue).tag(spot)
                        }
                    }
                    LabeledContent("Observed") {
                        Text(draft.observedAt, format: .dateTime.month().day().hour().minute())
                    }
                }
                if isVideo { movieSection }
                Section("What you saw") {
                    if !editing && !isVideo {
                        Button { toggleDictation() } label: {
                            Label(listening ? "Finish speaking" : "Dictate observation",
                                  systemImage: listening ? "stop.circle.fill" : "mic.fill")
                        }.accessibilityIdentifier("field.dictate")
                        if speech.state == .denied || speech.state == .unavailable {
                            Text("Can’t use the microphone right now. Type your report below.")
                                .font(.footnote)
                        }
                    }
                    if listening {
                        Text(valid ? "Listening… Save stops dictation." : "Listening…")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    TextField("Describe the waves…", text: listening ? .constant(visibleNote) : $draft.note, axis: .vertical)
                        .lineLimit(3...9).accessibilityIdentifier("field.note")
                        .disabled(listening || narration.running)
                        .onChange(of: draft.note) { _, text in
                            if !draft.confirmed { draft.labels = FieldLabels(suggesting: text) }
                        }
                    if visibleNote.utf8.count > 8192 { Text("Shorten this note to save it.").foregroundStyle(.red) }
                    if editing && draft.original != draft.note && !draft.original.isEmpty {
                        DisclosureGroup("Original description") { Text(draft.original) }
                    }
                }
                Section {
                    choice("Typical size", FieldLabels.sizes, $draft.labels.size)
                    choice("Surface", FieldLabels.surfaces, $draft.labels.surface)
                    choice("Shape", FieldLabels.patterns, $draft.labels.organization)
                    choice("Rides", FieldLabels.riding, $draft.labels.rides)
                    Toggle("I’ve checked these labels", isOn: $draft.confirmed)
                } header: { Text("Observation labels") } footer: {
                    Text("Suggestions come from your words. Leave anything uncertain as Unknown. Check the labels to keep your edits.")
                }
                if editing {
                    evidence
                    Button("Delete report", role: .destructive) { confirmDeletion = true }
                        .accessibilityIdentifier("field.delete")
                }
            }
            .navigationTitle(editing ? "Field report" : (isVideo ? "Video report" : "Voice note"))
            .navigationBarTitleDisplayMode(.inline)
            .fieldReportToolbar()
            .interactiveDismissDisabled(saving || !editing && (!visibleNote.isEmpty || clip != nil))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!valid).accessibilityIdentifier("field.save")
                }
            }
            .confirmationDialog("Delete this report and video from this phone, server and Studio?",
                                isPresented: $confirmDeletion, titleVisibility: .visible) {
                Button("Delete everywhere", role: .destructive) {
                    Task {
                        do { try await book.remove(draft); dismiss() }
                        catch { self.error = "Couldn’t finish deletion. Check your storage and retry." }
                    }
                }
            }
            .alert("Field reports", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
            .fullScreenCover(isPresented: $showingCamera) { FieldMovie(finish: recorded).ignoresSafeArea() }
            .onAppear {
                speech.onFinal = { text in
                    draft.note = appending(text)
                    capturedWords = draft.note
                    // Save may be the action that ends dictation, before onChange runs.
                    if !draft.confirmed { draft.labels = FieldLabels(suggesting: draft.note) }
                }
                if editing && isVideo { player = AVPlayer(url: book.journal.movie(draft.id)) }
            }
            .onDisappear {
                speech.stop(deliver: false)
                speech.onFinal = nil
                narration.stop()
                player?.pause()
                if !showingCamera, let clip { try? FileManager.default.removeItem(at: clip) }
            }
        }
    }

    private var movieSection: some View {
        Section {
            if let player {
                VideoPlayer(player: player).frame(height: 200)
            }
            if !editing {
                Button(clip == nil ? "Record up to 30 seconds" : "Retake video", systemImage: "video.fill") {
                    Task {
                        player?.pause()
                        if await FieldMovie.available() { showingCamera = true }
                        else { error = "Camera and microphone access are needed for video. Voice notes work without a camera." }
                    }
                }.disabled(narration.running || recovered != nil || saving)
            }
            if narration.running {
                HStack {
                    ProgressView()
                    Text("Transcribing…")
                    Spacer()
                    Button("Skip") { narration.stop() }
                }
            } else if let recovered {
                Text(recovered).font(.callout)
                Button("Use transcript as note") {
                    draft.note = recovered
                    if !editing { capturedWords = recovered }
                    self.recovered = nil
                }
                Button("Keep current note") { self.recovered = nil }
            } else if let video = editing ? book.journal.movie(draft.id) : clip {
                if narration.unavailable {
                    Text("No transcript available. You can type a note or save the video alone.").font(.footnote)
                } else if draft.note.split(whereSeparator: { $0.isWhitespace }).count <= 1 {
                    Text("Very little speech detected. Check the note before saving.").font(.footnote)
                }
                Button("Transcribe again", systemImage: "waveform") {
                    player?.pause()
                    narration.start(video) { recovered = $0 }
                }.disabled(saving)
            }
        } footer: { Text("Keep the horizon level and narrate what you see. Video stays private on your phone and configured Studio.") }
    }

    private func recorded(_ url: URL?, _ time: Date?) {
        showingCamera = false
        guard let time else { return }
        guard let url else { error = "Couldn’t save the recording. Check phone storage."; return }
        if let clip { try? FileManager.default.removeItem(at: clip) }
        clip = url
        player = AVPlayer(url: url)
        draft = FieldReport(observedAt: time, text: "", source: .video, spot: draft.spot)
        capturedWords = nil
        recovered = nil
        narration.start(url) {
            capturedWords = $0
            draft.note = $0
        }
    }

    private func choice(_ name: String, _ options: [String], _ value: Binding<String?>) -> some View {
        Picker(name, selection: value) {
            Text("Unknown").tag(String?.none)
            ForEach(options, id: \.self) { Text($0).tag(Optional($0)) }
        }
    }

    private var evidence: some View {
        Section("Earlier regional call") {
            if let line = draft.evidence?.line, !line.isEmpty {
                Text(line).font(.headline)
                if let at = draft.evidence?.issuedAt { LabeledContent("Issued", value: clock(at)) }
            } else {
                Text(draft.synced ? "No matching earlier call." : "Waiting for sync.").foregroundStyle(.secondary)
            }
            if let e = draft.evidence {
                if let height = e.waveFt {
                    LabeledContent("Buoy " + (e.station ?? ""), value: String(format: "%.1f ft", height))
                }
                if let period = e.periodS { LabeledContent("Period", value: String(format: "%.0f s", period)) }
                if let at = e.snapshotAt { LabeledContent("Conditions recorded", value: clock(at)) }
                if let speed = e.windMph {
                    LabeledContent("Wind", value: (e.windDir ?? "") + String(format: " %.0f mph", speed))
                }
                if let tide = e.tideFt { LabeledContent("Predicted tide", value: String(format: "%.1f ft", tide)) }
            }
        }
    }

    private func clock(_ text: String) -> String {
        let date = (try? Date(text, strategy: .iso8601)) ??
            (try? Date(text, strategy: .iso8601.time(includingFractionalSeconds: true)))
        return date?.formatted(date: .omitted, time: .shortened) ?? text
    }

    private func toggleDictation() {
        #if DEBUG
        if FieldBook.demo, !listening, let words = ProcessInfo.processInfo.environment["FIELD_DEMO_DICTATION"] {
            speech.simulateDictation(words)
            return
        }
        #endif
        speech.toggle()
    }

    private func save() {
        guard valid else { return }
        saving = true
        // Flush the displayed partial transcript once, and cancel pending permission callbacks.
        speech.stop(deliver: true)
        player?.pause()
        Task {
            do {
                var report = draft
                if !editing {
                    report = FieldReport(id: draft.id, observedAt: draft.observedAt,
                                         text: capturedWords ?? draft.note, source: draft.source, spot: draft.spot)
                    report.note = draft.note
                    report.labels = draft.labels
                    report.confirmed = draft.confirmed
                }
                try await book.save(report, clip: clip, editing: editing)
                dismiss()
            } catch {
                saving = false
                self.error = "Couldn’t save. Check free space and the 256 MB clip limit, then try again."
            }
        }
    }
}
