# Nib

A native macOS menu-bar app for rewriting text in place. Select text anywhere, press a shortcut, and Nib replaces the selection with the result. While it works, a small glass indicator floats next to the selection and your app keeps focus.

Includes voice (speak and get it typed as a translation into any of your languages, a polished message, a reply, or an edit), rewrite (natural, workplace, corporate, friendly, shorter, funnier), translate and show-a-translation commands for every language in your list (English, Spanish and Persian by default; add or remove any in Settings → Languages, plus casual English and formal Spanish variants), positive or negative replies, and transforms (summarize, bullets, key points, questions, improvements, expand, title).

## Install

Requires macOS 14 (Sonoma) or later, on Apple Silicon or Intel.

Download from the [latest release](https://github.com/alshimo/Nib/releases/latest):

- **Nib.dmg**: open it and drag Nib onto the Applications shortcut.
- **Nib.pkg**: a standard installer that puts Nib in Applications and opens it.

Nib is free and isn't notarized by Apple, so the first time macOS says it can't verify it. Click **Done**, open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the Nib message. You only do this once.

Or install from Terminal, which skips that step:

```sh
brew install --cask alshimo/tap/nib
```

```sh
curl -fsSL https://raw.githubusercontent.com/alshimo/Nib/main/install.sh | bash
```

Nib updates itself: it checks once a day and shows what's new, with **Install Update**, **Remind Me Later** and **Skip This Version**. You can also choose **Check for Updates…** from the menu-bar icon, or turn automatic checks off in Settings → General. (Versions before 0.2.0 can't update themselves; install 0.2.0 or later once.)

## Build from source

Requires Xcode (or the Command Line Tools).

```sh
scripts/build.sh --install   # build, copy to ~/Applications/Nib.app, launch
scripts/build.sh --test      # build and run offline checks
```

## Releasing

```sh
scripts/release.sh 0.2.0
```

This bumps the version, builds for Apple Silicon and Intel, packages `Nib.dmg`, `Nib.pkg` and `Nib.zip` (`scripts/package.sh`), publishes them on GitHub Releases with the commit subjects since the last release as release notes, updates the Homebrew cask in [alshimo/homebrew-tap](https://github.com/alshimo/homebrew-tap), and finally pushes a new `appcast.xml`, the feed installed copies check for updates.

## Privacy

Nib has no server. Your text and voice go straight from your Mac to the provider you chose (OpenAI or OpenRouter) with your own API key; there is no account, analytics, crash reporting or intermediary, so nothing you select, say or type is visible to anyone but that provider. Keys live in the macOS Keychain, usage counts (Settings → AI Models → Usage) stay on the Mac, and voice recordings are deleted right after transcription. The only other connection is to GitHub for update checks. OpenRouter reports the exact cost of each request; for direct OpenAI requests the cost shown is an estimate from the `pricing` table in `Resources/prompts.json` (USD per 1M tokens) and `transcriptionPricingPerMinute`, which are list prices and need updating when OpenAI changes them.

Updates use [Sparkle](https://sparkle-project.org). Every update and the feed itself are signed with an EdDSA key stored in your login Keychain (account `nib`); Nib refuses anything not signed with it. **Back the key up**: if it's lost, installed copies can't receive updates any more.

```sh
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account nib -x nib-sparkle-key.txt   # export; keep it somewhere safe, never commit it
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account nib -f nib-sparkle-key.txt   # import on another Mac
```

`scripts/test-update.sh` checks the whole update path locally: it runs the current build from a temporary folder against a signed local feed and waits for it to update itself to a fake 99.0.0.

## First run

1. Allow **Nib** in System Settings → Privacy & Security → Accessibility.
2. Open Nib Settings (menu-bar nib icon → Settings…). Under **AI Models**, add an OpenAI and/or OpenRouter key. Keys are stored in the Keychain.
3. Under **Commands**, click a shortcut field and press keys. Esc cancels; ⌫ clears. If a row says the shortcut is taken, another app already owns it.
4. Optional: under **Context**, describe yourself, your team and your terminology. This is sent with every request.

## Voice

Press a voice shortcut, speak (any language, mixing Persian and English is fine), then press the same shortcut again or click **Done**. Esc cancels. A red pill with live levels shows while recording; recordings stop after 5 minutes and are deleted right after transcription.

| Command | Before you start | Result |
| --- | --- | --- |
| Voice → English, Spanish, … (one per language) | Put the cursor where the text should go | Translation pasted at the cursor |
| Voice → Polished Message | Put the cursor where the text should go | A clean written version of what you said, pasted |
| Voice Reply | Select the message you're replying to | Your spoken reply (or instructions for it) as a polished reply, copied to the clipboard |
| Voice Edit | Select the text to change | The selection, rewritten as you asked |

Voice needs an OpenAI key (OpenRouter can't transcribe) and microphone access. Settings → **Voice** sets the spoken-language hint, the transcription model and a vocabulary of names to spell correctly. If you speak whole English messages, set the language to **Detect automatically**: a Persian hint transcribes English speech into Persian.

## Show commands

**Show in <language>** (one per language in Settings → Languages, plus Casual English) translates the selection and shows it in a card next to it, leaving your text untouched. Useful for reading a message in another language. The card has **Copy** (Return), **Replace** (pastes it over the selection) and **Original** (copies the source text). Persian results read right to left.

## How a command runs

1. Reads the selection through Accessibility. If that's empty (Slack and other Electron apps) or it's mixed Persian/English for a translation command, it sends a real ⌘C instead, then restores your clipboard.
2. Shows the indicator below the selection, or next to the pointer if the selection's position isn't available. Esc cancels.
3. Calls the model. GPT models use your OpenAI key when it's set; everything else goes through OpenRouter.
4. If the same app and window still have focus, pastes with ⌘V and restores your previous clipboard. Otherwise it shows the result with a Copy button.

## Prompts

`Resources/prompts.json` is the single source for commands and prompts. Edit it, then rebuild (`scripts/build.sh --install`).

- `templates`: one entry per action, each with a `system` prompt and a `user` prompt. `{text}` in the user prompt is replaced with the selected text; if it's missing, the text is appended inside `<source_text>` tags.
- `commands`: what appears in the menu and Settings. `action` picks a template, `group` places it in a section, `preferenceName` is the key for per-command model overrides, and `translationInput: true` makes mixed Persian/English selections use ⌘C for correct text order. `output` is `paste` (the default), `copy` (to the clipboard) or `show` (a result card).
- `languageCommands`: command templates instantiated for each language the user lists in Settings → Languages (`{code}`, `{Code}` and `{language}` are filled in). A fixed command with a `language` code only appears while that language is listed. `translationNotes` adds per-language instructions to the `translateTo` template.
- `outputStyleRule`: appended to every system prompt.
- `models` / `defaultModel`: the model choices shown in Settings.

`scripts/build.sh --test` checks that every command points at an existing template.

## Debugging

```sh
# Run a command from the terminal
echo "some text" | OPENAI_API_KEY=… build/Nib.app/Contents/MacOS/Nib --complete workplace [--model gpt-5.6-luna]

# Transcribe a recording and run a voice command with the key and settings saved in Nib
build/Nib.app/Contents/MacOS/Nib --voice-check recording.m4a [voice-message]

# Render Settings pages and indicator states to PNGs for design review
build/Nib.app/Contents/MacOS/Nib --snapshot /tmp/nib-snapshots
```
