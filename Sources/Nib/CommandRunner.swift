import AppKit
import SwiftUI

/// Runs commands end to end.
///  Text:  capture selection → indicator → AI → paste
///  Voice: (capture selection) → record → transcribe → AI → paste or copy
@MainActor
final class CommandRunner {
    private struct Recording {
        let command: NibCommand
        let context: TargetContext
        let selectedText: String?
        let recorder: VoiceRecorder
    }

    private enum State {
        case idle
        case busy
        case recording(Recording)
    }

    private let settings: SettingsStore
    private let indicator = Indicator.shared
    private var state = State.idle
    private var job: Task<Void, Never>?
    private var escapeHotKey: UInt32?
    /// Where "Replace" on a shown result pastes.
    private var pasteTarget: TargetContext?

    var isBusy: Bool { if case .idle = state { return false } else { return true } }
    var isRecording: Bool { if case .recording = state { return true } else { return false } }

    init(settings: SettingsStore) {
        self.settings = settings
        indicator.onCancel = { [weak self] in self?.cancel() }
        indicator.onFinishRecording = { [weak self] in self?.finishRecording() }
        indicator.onPaste = { [weak self] text in self?.pasteShownResult(text) }
    }

    func run(_ command: NibCommand) {
        switch state {
        case .recording:
            // Pressing a voice shortcut again finishes the recording.
            if command.isVoice { finishRecording() } else { NSSound.beep() }
        case .busy:
            NSSound.beep()
        case .idle:
            if command.isVoice { startVoice(command) } else { startText(command) }
        }
    }

    func cancel() {
        if case .recording(let recording) = state { recording.recorder.discard() }
        job?.cancel()
        job = nil
        state = .idle
        endEscapeCapture()
        indicator.hide()
    }

    // MARK: Shared checks

    private func preflight(needsOpenAI: Bool) -> (AIRequestSettings, TargetContext)? {
        guard TextBridge.isTrusted else {
            TextBridge.requestTrust()
            indicator.show(.failed("Nib needs Accessibility access. Allow it in System Settings, then try again."))
            return nil
        }
        let requestSettings = settings.requestSettings()
        if needsOpenAI, requestSettings.usesService, !requestSettings.service.config.transcription.enabled {
            indicator.show(.failed(AIClient.serviceVoiceProblem(config: requestSettings.service.config, seconds: 0) ?? ""))
            return nil
        }
        if needsOpenAI && !requestSettings.usesService && requestSettings.openAIKey.isEmpty {
            indicator.show(.failed("Voice needs an OpenAI API key (OpenRouter can’t transcribe audio). Add one in Nib Settings."))
            return nil
        }
        guard requestSettings.canRun else {
            indicator.show(.failed("Add an OpenAI or OpenRouter API key in Nib Settings, or switch to Nib’s free service."))
            return nil
        }
        guard let context = TextBridge.inspectFrontmost() else {
            indicator.show(.failed("Click into the app with your text first."))
            return nil
        }
        return (requestSettings, context)
    }

    private func style(_ command: NibCommand) -> (String, Color) {
        (CommandStyle.symbol(for: command.id), CommandStyle.tint(for: command.group))
    }

    // MARK: Text commands

    private func startText(_ command: NibCommand) {
        guard let (requestSettings, context) = preflight(needsOpenAI: false) else { return }
        state = .busy
        let (symbol, tint) = style(command)
        indicator.show(.working(command.processingMessage), anchor: context.anchor, symbol: symbol, tint: tint)
        beginEscapeCapture()

        job = Task { [weak self] in
            guard let self else { return }
            guard let source = await TextBridge.resolveSource(
                context, preferCopyForMixedScript: command.translationInput) else {
                self.finish(.failed("No text selected, and the clipboard is empty."))
                return
            }
            if source.fromClipboard {
                self.indicator.show(.working("\(command.processingMessage) (from clipboard)"))
            }
            await self.complete(command, context: context, original: source.text) {
                try await AIClient.run(command: command, text: source.text, settings: requestSettings)
            }
        }
    }

    // MARK: Voice commands

    private func startVoice(_ command: NibCommand) {
        guard let (_, context) = preflight(needsOpenAI: true) else { return }
        state = .busy
        let (symbol, tint) = style(command)
        beginEscapeCapture()

        job = Task { [weak self] in
            guard let self else { return }
            var selectedText: String?
            if command.needsSelection {
                self.indicator.show(.working("Reading your selection…"), anchor: context.anchor, symbol: symbol, tint: tint)
                guard let source = await TextBridge.resolveSource(
                    context, preferCopyForMixedScript: command.translationInput, allowClipboard: false) else {
                    self.finish(.failed(command.id == "voice-reply"
                        ? "Select the message you’re replying to, then press the shortcut."
                        : "Select the text to edit, then press the shortcut."))
                    return
                }
                selectedText = source.text
            }
            guard !Task.isCancelled else { return }

            guard await VoiceRecorder.requestPermission() == .granted else {
                self.finish(.failed("Nib needs microphone access. Allow it in System Settings → Privacy & Security → Microphone."))
                return
            }
            guard !Task.isCancelled else { return }

            let recorder = VoiceRecorder()
            recorder.onLevel = { [weak self] level in self?.indicator.pushLevel(level) }
            recorder.onAutoStop = { [weak self] failed in
                if failed { self?.cancel(); self?.indicator.show(.failed("Recording stopped unexpectedly. Check your microphone.")) }
                else { self?.finishRecording() }
            }
            do {
                try recorder.start()
            } catch {
                self.finish(.failed(error.localizedDescription))
                return
            }
            self.job = nil
            self.state = .recording(Recording(command: command, context: context,
                                              selectedText: selectedText, recorder: recorder))
            let hint = self.settings.shortcuts[command.id].map { "Listening… \($0.display) to finish" } ?? "Listening…"
            self.indicator.show(.recording(hint), anchor: context.anchor, symbol: symbol, tint: tint)
        }
    }

    func finishRecording() {
        guard case .recording(let recording) = state else { return }
        state = .busy
        let url = recording.recorder.stop()
        guard recording.recorder.heardSpeech, let url else {
            recording.recorder.deleteFile()
            finish(.failed("No speech detected. Try again, a bit closer to the mic."))
            return
        }

        let command = recording.command
        let requestSettings = settings.requestSettings()
        let transcription = settings.transcriptionSettings()
        indicator.show(.working("Transcribing…"))

        job = Task { [weak self] in
            guard let self else { return }
            defer { recording.recorder.deleteFile() }
            await self.complete(command, context: recording.context) {
                let transcript = try await AIClient.transcribe(fileURL: url, settings: transcription)
                try Task.checkCancellation()
                await MainActor.run { self.indicator.show(.working(command.processingMessage)) }
                if command.action == "voiceTranslate" {
                    return try await AIClient.runVoiceTranslation(
                        command: command, transcript: transcript, selectedText: recording.selectedText,
                        vocabulary: transcription.vocabulary,
                        settings: requestSettings)
                }
                return try await AIClient.run(
                    command: command,
                    text: AIClient.voiceInput(transcript: transcript, selectedText: recording.selectedText,
                                              vocabulary: transcription.vocabulary),
                    settings: requestSettings,
                    maxTokens: AIClient.voiceMaxTokens(transcript: transcript, configured: requestSettings.maxTokens),
                    requireComplete: true)
            }
        }
    }

    // MARK: Delivery

    /// Runs `produce`, then pastes or copies the result according to the command.
    private func complete(_ command: NibCommand, context: TargetContext, original: String? = nil,
                          produce: () async throws -> String) async {
        do {
            let output = try await produce()
            try Task.checkCancellation()
            endEscapeCapture()

            if command.showsResult {
                pasteTarget = context
                finish(.result(ResultCard(text: output, title: command.successMessage,
                                          original: original, canPaste: true)))
            } else if command.copiesResult {
                TextBridge.copyToClipboard(output)
                finish(.result(ResultCard(text: output, title: command.successMessage,
                                          reason: "It’s on your clipboard. Paste it where you want to send it.")))
            } else if TextBridge.targetStillFocused(context) {
                await TextBridge.paste(output)
                finish(.done(command.successMessage))
            } else {
                finish(.result(ResultCard(text: output, title: "Result ready",
                                          reason: "You switched away from \(context.appName), so Nib didn’t paste.")))
            }
        } catch is CancellationError {
            // cancel() already reset state and hid the indicator.
        } catch {
            if Task.isCancelled { return }
            finish(.failed(error.localizedDescription))
        }
    }

    /// "Replace" on a shown result: paste it over the selection in the original app.
    private func pasteShownResult(_ text: String) {
        guard case .idle = state, let target = pasteTarget else { return }
        indicator.hide()
        Task { [weak self] in
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != target.pid {
                NSRunningApplication(processIdentifier: target.pid)?.activate()
                for _ in 0..<40 where NSWorkspace.shared.frontmostApplication?.processIdentifier != target.pid {
                    try? await Task.sleep(nanoseconds: 25_000_000)
                }
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else {
                TextBridge.copyToClipboard(text)
                self?.indicator.show(.failed("Couldn’t switch back to \(target.appName). The text is on your clipboard."))
                return
            }
            await TextBridge.paste(text)
            self?.indicator.show(.done("Replaced"))
        }
    }

    private func finish(_ phase: IndicatorPhase) {
        job = nil
        state = .idle
        endEscapeCapture()
        indicator.show(phase)
    }

    /// Esc cancels while a command is running or recording.
    private func beginEscapeCapture() {
        guard escapeHotKey == nil else { return }
        escapeHotKey = HotKeyCenter.shared.register(.escape) { [weak self] in self?.cancel() }
    }

    private func endEscapeCapture() {
        if let id = escapeHotKey { HotKeyCenter.shared.unregister(id) }
        escapeHotKey = nil
    }
}

