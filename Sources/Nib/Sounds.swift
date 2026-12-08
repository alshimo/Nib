import AppKit

/// Quiet feedback when a command ends: a short pop on success, a soft thud on failure.
/// Played at a fraction of the system alert volume so it never gets in the way; off in Settings → General.
enum Sounds {
    enum Kind { case success, failure }

    static let volume: Float = 0.18

    /// System sounds, by kind. "Pop" is short and light; "Basso" is low and brief.
    static func name(for kind: Kind) -> String {
        switch kind {
        case .success: return "Pop"
        case .failure: return "Basso"
        }
    }

    private static var cache: [String: NSSound] = [:]

    static func sound(for kind: Kind) -> NSSound? {
        let name = name(for: kind)
        if let cached = cache[name] { return cached }
        guard let sound = NSSound(named: NSSound.Name(name)) else { return nil }
        sound.volume = volume
        cache[name] = sound
        return sound
    }

    @MainActor
    static func play(_ kind: Kind) {
        guard SettingsStore.shared.soundEffects, !CommandLine.arguments.contains("--snapshot") else { return }
        guard let sound = sound(for: kind) else { return }
        if sound.isPlaying { sound.stop() }
        sound.play()
    }
}
