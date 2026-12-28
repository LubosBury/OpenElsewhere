cask "openelsewhere" do
  version "1.1.6"
  sha256 "56c47a599ea4f2621c5fbf66e59b743eb3f858524d49da0bb3c3f4a3cc4c68a0"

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
