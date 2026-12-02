# Homebrew cask template for Stash. scripts/release.sh writes build/stash.rb with the real
# version and sha256 for each release; that file goes in xav-db/homebrew-tap as Casks/stash.rb.
cask "stash" do
  version "1.1.0"
  sha256 "REPLACE_WITH_DMG_SHA256"

  url "https://github.com/xav-db/stash/releases/download/v#{version}/Stash-#{version}.dmg"
  name "Stash"
  desc "Keyboard-driven clipboard manager with pins and 1Password integration"
  homepage "https://github.com/xav-db/stash"

  depends_on macos: :tahoe

  app "Stash.app"

  uninstall quit: "app.stash.Stash"

  # Pinned secrets live in the login Keychain under this service.
  zap script: {
        executable: "/bin/sh",
        args:       ["-c", "while /usr/bin/security delete-generic-password -s app.stash.Stash.pins >/dev/null 2>&1; do :; done"],
      },
      trash:  [
    "~/Library/Application Support/Stash",
    "~/Library/Preferences/app.stash.Stash.plist",
  ]
end
