import AVFoundation
import AppKit

/// Records the microphone to a private temporary .m4a and reports live levels.
@MainActor
final class VoiceRecorder: NSObject, AVAudioRecorderDelegate {
    static let maxDuration: TimeInterval = 300

    /// 0…1, roughly 20 times a second.
    var onLevel: ((CGFloat) -> Void)?
    /// Called when the recording stops by itself (time limit or device failure).
    var onAutoStop: ((_ failed: Bool) -> Void)?

    private(set) var fileURL: URL?
    private(set) var heardSpeech = false
    private var recorder: AVAudioRecorder?
    private var meterTimer: Timer?
    private var stoppingManually = false

    enum Permission { case granted, denied }

    static func requestPermission() async -> Permission {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio) ? .granted : .denied
        default: return .denied
        }
    }

    static var permissionStatus: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    func start() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Nib", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent("\(UUID().uuidString).m4a")
        let recorder = try AVAudioRecorder(url: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 24_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ])
        recorder.delegate = self
        recorder.isMeteringEnabled = true
        guard recorder.record(forDuration: Self.maxDuration) else {
            throw AIError("Couldn’t start recording. Check that a microphone is connected.")
        }
        self.recorder = recorder
        fileURL = url
        heardSpeech = false
        stoppingManually = false

        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.sampleLevel() }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func sampleLevel() {
        guard let recorder, recorder.isRecording else { return }
        recorder.updateMeters()
        let power = recorder.averagePower(forChannel: 0) // dBFS, -160…0
        if power > -45 { heardSpeech = true }
        onLevel?(CGFloat(max(0, min(1, (power + 55) / 45))))
    }

    /// Stops and returns the file. The caller deletes it.
    @discardableResult
    func stop() -> URL? {
        stoppingManually = true
        meterTimer?.invalidate()
        meterTimer = nil
        recorder?.stop()
        recorder = nil
        return fileURL
    }

    /// Stops and deletes the recording.
    func discard() {
        stop()
        deleteFile()
    }

    func deleteFile() {
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        fileURL = nil
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        MainActor.assumeIsolated {
            guard !stoppingManually else { return }
            meterTimer?.invalidate()
            meterTimer = nil
            onAutoStop?(!flag)
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        MainActor.assumeIsolated {
            guard !stoppingManually else { return }
            onAutoStop?(true)
        }
    }
}
