import SwiftUI
import AVFoundation
import Speech
import UniformTypeIdentifiers

/// SwiftUI bridge to the system movie recorder. The system owns camera
/// orientation, retakes, audio capture and the 30-second recording limit.
struct FieldMovie: UIViewControllerRepresentable {
    let finish: (URL?, Date?) -> Void

    static func available() async -> Bool {
        guard UIImagePickerController.isSourceTypeAvailable(.camera),
              await AVCaptureDevice.requestAccess(for: .video),
              await AVCaptureDevice.requestAccess(for: .audio) else { return false }
        return true
    }

    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.movie.identifier]
        picker.cameraCaptureMode = .video
        picker.videoMaximumDuration = 30
        picker.videoQuality = .typeIFrame1280x720
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (URL?, Date?) -> Void
        let opened = Date()
        init(_ finish: @escaping (URL?, Date?) -> Void) { self.finish = finish }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil, nil) }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let source = info[.mediaURL] as? URL else { finish(nil, opened); return }
            let clip = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            do {
                let date = try? source.resourceValues(forKeys: [.creationDateKey]).creationDate
                try FileManager.default.copyItem(at: source, to: clip)
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete],
                                                      ofItemAtPath: clip.path)
                finish(clip, date ?? opened)
            } catch {
                try? FileManager.default.removeItem(at: clip)
                finish(nil, opened)
            }
        }
    }
}

/// Never send recordings to a remote recognizer. The video remains usable
/// when on-device speech recognition is unavailable, denied or interrupted.
@MainActor @Observable
final class MovieNarration {
    var running = false
    var unavailable = false
    private var task: SFSpeechRecognitionTask?
    private var generation = UUID()

    func start(_ url: URL, deliver: @escaping (String) -> Void) async {
        stop()
        let identity = generation
        running = true
        unavailable = false
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard generation == identity else { return }
        guard status == .authorized, let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en_US")),
              recognizer.supportsOnDeviceRecognition else {
            running = false
            unavailable = true
            return
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.isFinal == true ? result?.bestTranscription.formattedString : nil
            guard text != nil || error != nil else { return }
            Task { @MainActor in
                guard let self, self.generation == identity else { return }
                self.stop()
                if let text, !text.isEmpty { deliver(text) }
                else { self.unavailable = true }
            }
        }
    }

    func stop() {
        generation = UUID()
        running = false
        task?.cancel()
        task = nil
    }
}
