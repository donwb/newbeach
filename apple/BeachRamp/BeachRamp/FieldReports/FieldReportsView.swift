import SwiftUI
import BeachStatus

extension View {
    // The closed Duo can hide the entire navigation bar as the form scrolls.
    // Keep Save and Cancel reachable while reviewing a call at the bottom.
    @ViewBuilder
    func fieldReportToolbar() -> some View {
        #if canImport(SwiftUICore, _version: 8.0.85)
        if #available(iOS 27.0, *) {
            self.toolbarMinimizationBehavior(.never, for: .navigationBar)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

struct FieldReportsView: View {
    @Bindable var book: FieldBook
    @Environment(\.dismiss) private var dismiss
    @State private var composing: FieldReport.Source?
    @State private var selection: FieldReport?
    private let sea = Color(red: 0.02, green: 0.23, blue: 0.25)
    private let foam = Color(red: 0.68, green: 0.94, blue: 0.85)

    var body: some View {
        NavigationStack {
            Group {
                if book.enrolled {
                    journal
                } else {
                    FieldSetup(book: book)
                }
            }
            .navigationTitle("Field reports")
            .navigationBarTitleDisplayMode(.inline)
            .fieldReportToolbar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if book.enrolled && !FieldBook.demo {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Settings", systemImage: "gearshape") { book.setup = true }
                    }
                }
            }
            .navigationDestination(isPresented: $book.setup) { FieldSetup(book: book) }
            .sheet(item: $selection) { report in
                FieldEditor(book: book, report: report, editing: true)
            }
            .sheet(isPresented: Binding(get: { composing != nil }, set: { if !$0 { composing = nil } })) {
                if let composing {
                    FieldEditor(book: book, report: FieldReport(text: "", source: composing), editing: false)
                }
            }
        }
        .task { await book.load() }
    }

    private var journal: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Label(FieldBook.demo ? "FLAGLER AVENUE  ·  DEMO" : "FLAGLER AVENUE  ·  PRIVATE",
                          systemImage: "location.fill")
                        .font(.archivo(12, weight: .bold)).tracking(1).foregroundStyle(foam)
                    Text("What’s the ocean doing?")
                        .font(.archivo(32, weight: .extraBold)).tracking(-1.1)
                    Text("Describe what you see. Skip anything you can’t tell.")
                        .font(.body).foregroundStyle(.white.opacity(0.85))
                    HStack(spacing: 10) {
                        Button { composing = .note } label: {
                            Label("Voice note", systemImage: "mic.fill")
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(foam, in: .capsule).foregroundStyle(sea)
                        }
                        .accessibilityIdentifier("field.voice")
                        Button { composing = .video } label: {
                            Label("Video", systemImage: "video.fill")
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .overlay(Capsule().stroke(foam))
                        }
                        .accessibilityIdentifier("field.video")
                    }
                    .font(.headline).buttonStyle(.plain).padding(.top, 8)
                }
                .padding(22).foregroundStyle(.white)
                .background(sea.gradient, in: .rect(cornerRadius: 24))
                Text("Hands full? Say “Siri, log surf with Beach Info.”")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 4)
                HStack {
                    Text("Journal").font(.archivo(24, weight: .extraBold))
                    Spacer()
                    if book.busy { ProgressView() }
                    else if !FieldBook.demo {
                        Button("Sync", systemImage: "arrow.triangle.2.circlepath") { book.syncSoon() }
                    }
                }
                if let issue = book.issue { Text(issue).font(.callout).foregroundStyle(.secondary) }
                if book.deleting > 0 { Text("\(book.deleting) pending deletion").font(.footnote) }
                if book.reports.isEmpty {
                    ContentUnavailableView("No field reports yet", systemImage: "water.waves",
                                           description: Text("Even a flat day is worth logging."))
                }
                ForEach(book.reports) { report in
                    Button { selection = report } label: {
                        FieldRow(report: report, upload: book.upload.reportID == report.id ? book.upload.state : nil)
                    }
                    .buttonStyle(.plain)
                }
            }.padding(18)
        }
        .background(.quaternary.opacity(0.4))
        .refreshable { await book.sync() }
    }
}

private struct FieldRow: View {
    let report: FieldReport
    let upload: FieldUploadState?
    private var status: String {
        if !report.synced { return "Saved here · Pending sync" }
        if report.source != .video { return "Synced" }
        return report.archived ? "Synced · Video archived" : "Synced · Video pending"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label(report.spot.rawValue, systemImage: report.source == .video ? "video.fill" : "waveform")
                    .font(.headline)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            Text(report.observedAt, format: .dateTime.month().day().hour().minute())
                .font(.subheadline).foregroundStyle(.secondary)
            Text(report.note.isEmpty ? "Video observation" : report.note)
                .font(.body).lineLimit(4).multilineTextAlignment(.leading)
            if let line = report.evidence?.line, !line.isEmpty {
                Divider()
                Text("EARLIER REGIONAL CALL").font(.archivo(11, weight: .bold)).tracking(1)
                    .foregroundStyle(.secondary)
                Text(line).font(.callout.weight(.medium)).multilineTextAlignment(.leading)
            }
            if let upload, !report.archived {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(upload.title).fontWeight(.semibold)
                        Spacer()
                        if upload.total > 0 {
                            Text("\(upload.percent)%").monospacedDigit()
                        }
                    }
                    ProgressView(value: Double(upload.percent), total: 100)
                    Text(upload.detail).foregroundStyle(.secondary)
                }
                .font(.footnote)
            } else {
                Label(status, systemImage: report.pending ? "clock" : "checkmark.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 18))
    }
}

private struct FieldSetup: View {
    let book: FieldBook
    @State private var key = ""
    @State private var host = ""
    @State private var media = ""
    @State private var error: String?
    @State private var checking = false

    var body: some View {
        Form {
            Section {
                SecureField(book.enrolled ? "New key (optional)" : "Field report key", text: $key)
            } header: { Text("Private reports") } footer: {
                Text("This phone keeps a journal. Notes and labels sync to the private Beach Info API. Use a dedicated field report key.")
            }
            Section {
                TextField("studio.example.ts.net:8443", text: $host)
                    .disabled(!book.host.isEmpty)
                SecureField(book.host.isEmpty ? "Archive key" : "New archive key (optional)", text: $media)
            } header: { Text("Studio archive · Optional") } footer: {
                Text("Video stays on your phone until it can reach this Studio over Tailscale. Keep the same archive for pending uploads and deletions.")
            }
            if let error { Text(error).foregroundStyle(.red) }
            Button(checking ? "Checking…" : "Save settings") {
                checking = true
                Task {
                    defer { checking = false }
                    do {
                        try await book.enroll(key: key, host: host.lowercased(), mediaKey: media)
                    } catch FieldClient.Failure.invalid {
                        error = "Check the keys and Studio hostname. Each key needs at least 32 characters."
                    } catch {
                        self.error = "Couldn’t verify the report key. Check your connection and try again."
                    }
                }
            }.disabled(checking)
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .onAppear { host = book.host }
    }
}

#Preview { FieldReportsView(book: FieldBook()) }
