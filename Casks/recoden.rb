cask "recoden" do
  # Filled in by scripts/update-cask.sh once a release is published.
  version "0.1.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/dbarobin/recoden/releases/download/v#{version}/Recoden-#{version}.dmg"
  name "Recoden"
  desc "Video, audio, image and PDF converter"
  homepage "https://2040.ai/recoden"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on formula: "ffmpeg"
  depends_on macos: :sonoma

  app "Recoden.app"
  binary "#{appdir}/Recoden.app/Contents/Helpers/recoden"

  uninstall quit: "io.github.dbarobin.recoden"

  zap trash: [
    "~/Library/Application Support/Recoden",
    "~/Library/Caches/io.github.dbarobin.recoden",
    "~/Library/HTTPStorages/io.github.dbarobin.recoden",
    "~/Library/Preferences/io.github.dbarobin.recoden.plist",
  ]

  caveats <<~EOS
    Recoden is not notarized by Apple. If macOS blocks the first launch, open
    System Settings > Privacy & Security and choose "Open Anyway".

    To burn in subtitles, install the fuller build of FFmpeg:
      brew install ffmpeg-full
  EOS
end
