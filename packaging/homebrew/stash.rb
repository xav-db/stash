# Homebrew cask for Stash. Lives in the xav-db/homebrew-tap repository as Casks/stash.rb;
# update `version` and `sha256` (printed by scripts/release.sh) for each release.
cask "stash" do
  version "1.0.0"
  sha256 "REPLACE_WITH_DMG_SHA256"

  url "https://github.com/xav-db/stash/releases/download/v#{version}/Stash-#{version}.dmg"
  name "Stash"
  desc "Keyboard-driven clipboard manager with pins and 1Password integration"
  homepage "https://github.com/xav-db/stash"

  depends_on macos: ">= :tahoe"

  app "Stash.app"

  uninstall quit: "app.stash.Stash"

  zap trash: [
    "~/Library/Application Support/Stash",
    "~/Library/Preferences/app.stash.Stash.plist",
  ]
end
