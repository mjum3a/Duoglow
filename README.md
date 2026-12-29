# DuoGlow v2.1 — original personal iOS keyboard

Version 2.1: offline Unicode 17 emoji catalog with standard groups, Arabic/English search, recent items and long-press skin tone choices. Includes original AI-generated Kaneki artwork and optional custom background copied from Photos with adjustable image/key opacity. Adds Arabic marks, punctuation, Western/Eastern digits and Gulf Arabic prefix completions. Independent left and right thumb banks, separate spacebars and independent width controls under the Split tab. Both banks remain anchored to the outside edges.

Version 2: builds with iOS 27.3 SDK for native Duo resizing. Adds live proportional previews in keyboard settings, full-width default, optional split, 10 themes, clipboard panel (manual access only), word suggestions using system spell-check dictionaries, emoji picker and spacebar cursor drag. Physical-device behavior remains to be verified.

## What it includes
- English QWERTY and Arabic letter layouts; tap EN/عربي to switch.
- Separate size profiles for narrow and wide input windows. Automatically splits the main letter rows on wide windows; select Full or Split manually. The 640-point threshold is a heuristic, not a hard-coded iPhone model and needs physical-device testing.
- Height, outer margin, key spacing, font size, spacebar width and adjustable individual letter widths (relative to other keys in each row).
- RGB: off, static outlined rainbow, or animated outlines. Animation uses a 10 Hz timer, stops when the keyboard disappears, and does not run in Low Power Mode or Reduce Motion.
- Optional haptics, light/dark/system theme, numbers, symbols, shift, caps lock and repeat delete.
- Offline; no network, ads, permissions for Full Access, certificate collection or App Groups. Settings are stored in the extension itself, not shared with the small companion setup app.
- No automatic correction, gesture swipe typing or dictation in this version. The globe key switches to other enabled keyboards as needed.

## Build from Windows (no Mac needed)

GitHub Actions compiles the source on a hosted macOS runner with Xcode 27.3. This project has **not yet been compiled or installed on a physical iPhone**. A successful workflow run is required before you have a usable IPA.

1. Extract this ZIP fully, including hidden .github and .gitignore files.
2. Sign in to a GitHub account. Install Git and the GitHub CLI on Windows from https://git-scm.com/download/win and https://cli.github.com if not installed.
3. In File Explorer open the extracted project, type powershell in the address bar and press Enter.
4. Run the following command:

       powershell -NoProfile -ExecutionPolicy Bypass -File .\BUILD-WINDOWS.ps1

   This one-process execution setting doesn't modify your system's global PowerShell policy. Read the script if you want to verify what runs.
5. Approve GitHub CLI login through your browser and confirm the creation of a private repository when prompted. The script uploads the source, follows the build, and downloads the unsigned IPA to the IPA folder. GitHub-hosted macOS minutes are subject to your account's plan/remaining allowance. It may take several minutes. Do not enable paid overage unless you want it.

### Manual alternative
Create an empty private GitHub repository, commit and push every project file (including .github/workflows/build.yml), then open Actions → Build unsigned IPA. The push to main triggers the build, or you can click Run workflow. Once successful, download the artifact, unzip it, and find DuoGlow-unsigned.ipa. If build fails, use the actual red build-step log to diagnose it rather than trying to sign a failed artifact.

### Install
Transfer the IPA to your iPhone. In Feather select the IPA, sign with your existing certificate and provisioning profile, and install. The keyboard is an embedded app extension: your signer and provisioning setup must retain and sign the PlugIns/DuoGlowKeyboard.appex bundle with a matching, unique child bundle identifier. If Feather strips the extension or the profile cannot provision it, iOS may install only the companion or reject the package. No certificate or password is needed for GitHub Actions.

Open DuoGlow once, go to Settings > General > Keyboard > Keyboards > Add New Keyboard > DuoGlow. Only enable Full Access if you want clipboard reading. Hold the system globe key and select DuoGlow. Tap the gear inside the keyboard, configure the screen you're currently using, scroll for individual key options and tap Done. Switch language using EN/عربي. Use the static rainbow instead of animated if heat or battery consumption is noticeable.

## Developer notes
XcodeGen generates the app + keyboard-extension targets from project.yml. The workflow builds for iphoneos (arm64), not a simulator, embeds the extension, checks its extension identifier and both Mach-O architectures, then creates a ZIP-format IPA with the standard Payload folder. The output is intentionally unsigned. Signing and actual fold/unfold behavior need testing on the user's device.


Emoji data sources: Unicode Emoji 17.0 (https://www.unicode.org/Public/17.0.0/emoji/emoji-test.txt) and CLDR annotations (https://github.com/unicode-org/cldr), supplied under the Unicode License. The build transforms the data into the bundled EmojiCatalog.json. Apple emoji glyphs are rendered by iOS; no Apple emoji image files are copied, and Apple-exclusive Memoji and stickers are not included. Kaneki.jpg is original generated fan art, not a screenshot.


## Open-source status

DuoGlow is released under the MIT License. Contributions, bug reports, and testing feedback are welcome—especially from iPhone Duo users. Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening an issue or pull request.

## Project status

This is an independent, community-oriented project under active development. The keyboard is designed for iPhone Duo and focuses on bilingual English/Arabic typing, fold-aware layouts, adjustable key sizing, emoji access, and offline operation. Physical-device testing and reports from different Duo screen states are particularly valuable.

## Contributing

Useful contributions include reproducible bug reports, device testing, accessibility feedback, documentation improvements, and focused code changes. Please do not include certificates, provisioning profiles, personal data, or generated IPA files in pull requests.
