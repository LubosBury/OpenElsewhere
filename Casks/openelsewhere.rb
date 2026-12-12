cask "openelsewhere" do
  version "1.1.5"
  sha256 "7779f85761619d8da8b4dbb5abda16c801f8a71758df9efa3b4a8ea6222511c7"

  url "https://github.com/LubosBury/OpenElsewhere/releases/download/v#{version}/OpenElsewhere-#{version}.dmg"
  name "OpenElsewhere"
  desc "Route links from specific macOS apps to the browser you actually want"
  homepage "https://github.com/LubosBury/OpenElsewhere"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :tahoe"

  auto_updates true

  app "OpenElsewhere.app"

  zap trash: [
    "~/Library/Preferences/com.openelsewhere.app.plist",
    "~/Library/Saved Application State/com.openelsewhere.app.savedState",
  ]

  caveats <<~EOS
    On first use of a rule that targets Arc, Dia, or a Safari profile, macOS
    will ask permission to control that browser via Apple Events. Routing to
    Safari profiles also requires Accessibility permission in System Settings.
  EOS
end
