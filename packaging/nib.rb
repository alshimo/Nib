cask "nib" do
  version "__VERSION__"
  sha256 "__SHA256__"

  url "https://github.com/alshimo/Nib/releases/download/v#{version}/Nib.zip"
  name "Nib"
  desc "Rewrite, translate and dictate text in any app with AI"
  homepage "https://github.com/alshimo/Nib"

  auto_updates true
  depends_on macos: ">= :sonoma"

  app "Nib.app"

  # Nib isn't notarized; it's ad hoc signed. Clearing the download quarantine
  # lets it open without Gatekeeper's "can't be opened" dialog.
  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/Nib.app"]
  end

  uninstall quit: "com.alshimo.nib"

  zap trash: "~/Library/Preferences/com.alshimo.nib.plist"

  caveats <<~EOS
    Open Nib from Applications, then allow Accessibility (and Microphone for
    voice commands) when asked, and add an OpenAI or OpenRouter key in Settings.
  EOS
end
