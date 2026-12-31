# Developing Recoden

You need Xcode 26 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and FFmpeg (`brew install xcodegen ffmpeg`).

```sh
scripts/test.sh                         # all tests; --unit leaves out FFmpeg
xcodegen && open Recoden.xcodeproj      # the app
scripts/build.sh                        # universal installers in build/out
scripts/click-test.sh                   # uses the built app with a real mouse; run it before every release
```

There are no third-party packages. Run `xcodegen` again after adding or removing files in `App` or `CLI`; the project file is generated and not in Git.

A debug build draws every screen with sample data: `Recoden --snapshots <folder>`. The README pictures come from there.

## Architecture

| Path | Contents |
|---|---|
| `Packages/RecodenKit/Sources/RecodenCore` | Presets, settings, FFmpeg arguments, subtitles, cut lists, history; starts no processes |
| `…/RecodenEngine` | Finds and runs FFmpeg, converts images and PDFs, and `ConversionCenter`, which runs the queue |
| `…/RecodenUI` | Everything you see, and `AppCoordinator` for windows, menu bar and Dock |
| `App` | `main.swift`, strings and icons |
| `CLI` | The `recoden` command, which only opens `recoden://` links |

## Rules

- **Programs are started with argument arrays**, never through a shell.
- **Only options that the installed FFmpeg has.** `EngineCapabilities` reads its lists of encoders and filters; presets that need more say so.
- **Files are written next to their target under a hidden name** and renamed when they are complete. `Journal` lets the next launch clean up after a crash.
- **Nothing is sent anywhere.** The hosts Recoden may contact are listed in a test.
- **No red**, not in icons, errors or buttons. macOS draws Dock badges and destructive buttons in red, so Recoden draws its own. Colors come from `Theme`.
- **Every string is in `App/Resources/Localizable.xcstrings`**, in English and Chinese.

Tests check these rules.

## Releasing

```sh
scripts/version.sh 0.2.0
git commit -S -am "Release 0.2.0" && git tag v0.2.0
git push origin main v0.2.0
```

Write the release notes in `.github/release-notes/v0.2.0.md` before you tag; without that file, GitHub generates them. Pushing a `v*` tag builds the installers, creates a GitHub Release with `SHA256SUMS.txt`, and commits the new version and checksum to `Casks/recoden.rb`. To redo the last step by hand, run `scripts/update-cask.sh 0.2.0`.

Releases are signed ad hoc. To sign with a Developer ID and notarize, add the repository secrets `APPLE_CERTIFICATE` (a base64 `.p12`), `APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY`, `APPLE_ID`, `APPLE_PASSWORD` and `APPLE_TEAM_ID`.

After editing `assets/logo/recoden.svg`, run `swift scripts/make-icons.swift`.
