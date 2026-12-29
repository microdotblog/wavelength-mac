# Wavelength for Mac

[Wavelength](https://wavelength.micro.blog/) is a native macOS podcast studio for Micro.blog. Record, edit, and publish microcasts, narrate your posts, and listen to podcasts from Discover.

It shares the Micro.blog API and the `episode.json` and `segment-N.m4a` episode layout with the Expo app in `../wavelength-react`. New Mac segments use 44.1 kHz, 16-bit Apple Lossless. Published narrations use AAC in an M4A file.

**File → Export Audio** defaults to MP3. Choose M4A in the save dialog to copy the merged audio without MP3 encoding. MP3 exports, **Episode → Post**, and **Episode → Upload** all use the 44.1 kHz mono preset selected in **Settings → MP3 encoder**. The default is **LAME (128 kbps)**. For smaller files, choose **FLAME (96 kbps)** or **FLAME (80 kbps)**.

![Early screenshot on Mac.](https://raw.githubusercontent.com/microdotblog/wavelength-mac/refs/heads/main/screenshot.png)

## Requirements

- macOS 15 or later
- Xcode 26 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Getting started

The Xcode project is generated from `project.yml` and isn't checked in. Generate it, then open it:

```bash
xcodegen generate
open Wavelength.xcodeproj
```

Run `xcodegen generate` again after adding or removing files.

The app is signed with the Micro.blog developer team (`3F9MDJ6K4E`), so you need to be a member of that team in Xcode to build it.

## App statistics

While you’re signed in, Wavelength sends an authenticated report to Micro.blog’s `/account/stats` endpoint after sign-in, when restoring a session, or when the app becomes active. It attempts one report per hour at most. The report includes the app name, version and build, platform, macOS version, CPU architecture, installed RAM, and a random installation ID stored in UserDefaults.

## Sparkle updates

Wavelength uses Sparkle for direct downloads. The **Check for Updates…** command is available in builds that include an HTTPS appcast URL and a Sparkle public key. Checks and installs are manual for now.

The appcast URL and public key are configured in `project.yml`. The private signing key lives in Keychain under the Sparkle account `blog.micro.wavelength`.

For update testing, override `WAVELENGTH_UPDATE_FEED_URL` when archiving to point at a separate HTTPS feed. Increase `CURRENT_PROJECT_VERSION` for each update.

```bash
xcodebuild -project Wavelength.xcodeproj -scheme Wavelength \
  -configuration Release -archivePath build/Wavelength.xcarchive \
  -clonedSourcePackagesDirPath build/SourcePackages archive
```

Export the archive using Developer ID, notarize the app, and staple the ticket. Run the release script with the app path, version, and build number. The script looks for Sparkle tools in `build/SourcePackages/artifacts/sparkle/Sparkle/bin`. Set `SPARKLE_BIN` if Xcode resolved the package elsewhere.

```bash
Scripts/release.sh /path/to/Wavelength.app 1.0 1
```

The script writes `Wavelength_1.0.zip` in the current directory and prints the signed enclosure XML. Upload the ZIP, then paste the enclosure into the release item in `wavelength.xml` and publish the appcast. Test updating from a lower build number through installation and relaunch on the test feed before publishing a production update.

## Tests

```bash
xcodebuild -project Wavelength.xcodeproj -scheme Wavelength -destination 'platform=macOS' test
```

## Layout

- `Wavelength/API` holds the Micro.blog clients (IndieAuth, Micropub, Discover).
- `Wavelength/Stores` holds the observable app state, one store per feature.
- `Wavelength/Storage` holds the episode and narration folders and the Keychain.
- `Wavelength/Audio` holds recording, editing, waveform analysis, MP3 encoding, and playback.
- `Wavelength/Views` holds the SwiftUI screens.
- `Packages/LAME` builds all MP3 presets from [FLAME](https://github.com/marcoarment/flame/tree/7f495df1fab3872e51bdd28ddcdc6dec3a5777c1), based on [LAME](https://lame.sourceforge.io/) 4.1 beta 1. The LAME preset disables FLAME's podcast tuning. See the [library license](Packages/LAME/COPYING).
