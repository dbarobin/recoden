<div align="center">

<img src="assets/logo/recoden.svg" width="112" alt="">

# Recoden

**Any format in. The one you need out.**

[Install](#install) · [Sponsor](https://github.com/sponsors/dbarobin) · [Donate](https://ko-fi.com/robinwen) · [简体中文](README.zh-CN.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/main-en-dark.png">
  <img src="assets/screenshots/main-en-light.png" width="760" alt="The Recoden window with six files being converted">
</picture>

</div>

Recoden converts video, audio, images and PDFs on your Mac. Drop files in, pick a preset, press Start. It is free, open source and native, with no account and no tracking.

## Features

| | |
|---|---|
| **Video** | H.264, HEVC, AV1, ProRes, WebM, GIF and DVD files, with Apple's hardware encoders, and HDR to SDR |
| **Audio** | AAC, MP3, FLAC, Apple Lossless, Opus, WAV and iPhone ringtones |
| **Images** | HEIF, WebP, JPEG, PNG and AVIF |
| **Subtitles** | Finds `.srt`, `.ass`, `.ssa` and `.vtt` files next to a video, recognizes their encoding, and embeds them or burns them in |
| **Presets** | 23 built in, all editable, with import and export. Groups turn one file into several formats at once |
| **Queue** | Pause and resume, progress on the Dock icon, history with one-click repeat, and actions for when everything is done |

### Workshop

Nine tools for everything that is not a plain conversion:

**PDF filter** · **Audio to video** · **Color replacement** · **File cutter** (chapters, `.cue`, `.edl`, JSON) · **HLS generator** · **IP camera H.264 fix-up** · **MP4 web optimization** · **Metadata editor** · **Multi-preset**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/workshop-en-dark.png">
  <img src="assets/screenshots/workshop-en-light.png" width="760" alt="The list view with the Workshop open">
</picture>

## Install

Requires macOS 14 or later, on Apple silicon or Intel. Homebrew also installs FFmpeg, which Recoden needs for video and audio:

```sh
brew tap dbarobin/recoden https://github.com/dbarobin/recoden
brew install --cask dbarobin/recoden/recoden
```

Or download `Recoden-x.y.z.dmg` from the [latest release](https://github.com/dbarobin/recoden/releases/latest). Recoden then offers to install FFmpeg when you first open it.

**First launch.** Recoden is not signed with a paid developer certificate, so macOS may block it once. Open **System Settings → Privacy & Security** and click **Open Anyway**.

## FFmpeg

Recoden does not contain FFmpeg. It uses the one you choose, one it downloads, or Homebrew's.

| Source | Good to know |
|---|---|
| `brew install ffmpeg` | Recommended. Cannot burn in subtitles |
| `brew install ffmpeg-full` | Can also burn in subtitles |
| Download in Recoden | A build by the third-party project [ffmpeg-static](https://github.com/eugeneware/ffmpeg-static), checked with SHA-256. Older than Homebrew's |

WebP also needs `brew install webp` if your FFmpeg was built without it. Recoden tells you when something is missing. Images other than WebP and PDFs work without FFmpeg.

## From other apps

```sh
recoden film.mkv --preset hevc
open "recoden://add?path=/Users/me/film.mkv&preset=hevc"
```

Homebrew links the `recoden` command. In Finder, right-click files and choose **Services → Convert with Recoden**.

A `recoden://` link can only name files on this Mac and one of your presets. It cannot set FFmpeg options or a folder. You can stop such files from starting on their own in **Settings → Advanced**.

## Privacy

Every conversion runs on your Mac. Recoden has no statistics, no account and no server. It goes online only to ask GitHub for updates, which is off until you turn it on, and to install FFmpeg when you ask for it.

| Permission | When |
|---|---|
| Notifications | The first time a conversion finishes in the background |
| Automation (Music, TV) | If you add converted files to Apple's apps |

## Good to know

- Originals are never changed unless you ask for it, and existing files are never replaced. New files get a number.
- Unfinished files are removed when you cancel, quit, or reopen Recoden after a crash.
- The DVD preset makes an `.mpg` file for a DVD authoring program. It does not burn discs.
- Files protected by **DRM** cannot be converted.
- Tested on macOS 27.3 with Apple silicon. [Reports](https://github.com/dbarobin/recoden/issues) from older systems and Intel Macs are welcome.

## Contributing

Found a problem? [Open an issue](https://github.com/dbarobin/recoden/issues). To build from source, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Support

If Recoden helps you, you can [sponsor me on GitHub](https://github.com/sponsors/dbarobin) or [buy me a coffee on Ko-fi](https://ko-fi.com/robinwen).

## License

[MIT](LICENSE). FFmpeg is a separate program under its own [license](https://ffmpeg.org/legal.html).
