cask "claippy" do
  version "1.2.0"
  # Replace with: shasum -a 256 clAIppy.dmg
  sha256 "REPLACE_WITH_SHA256_OF_CLAIPPY_DMG"

  url "https://github.com/the-yevil/cl-ai-ppy/releases/download/v#{version}/clAIppy.dmg"
  name "cl(AI)ppy"
  desc "Native Swift 6 macOS menu bar clipboard manager with Secret Shield, Diff, Copy-Queue, and MCP server"
  homepage "https://github.com/the-yevil/cl-ai-ppy"

  depends_on macos: ">= :ventura"

  app "clAIppy.app"

  zap trash: [
    "~/Library/Application Support/clAIppy",
    "~/Library/Preferences/com.yevvinogradov.claippy.plist",
  ]
end
