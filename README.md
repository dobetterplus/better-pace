# Better Pace

A Mac teleprompter that follows your voice. It listens while you read and scrolls the script to keep your place, so you can speak at your own speed. The idea was inspired by a video from Rafael Ludwig.

![Better Pace](docs/screenshot.png)

## What it does

- Shows your script in a prompter window and underlines the word you're on.
- Listens through the microphone with Apple's on-device speech recognition. Audio stays on your Mac.
- Handles skipped words, ad-libs and recognizer slips without losing your place.
- Takes a script however you have it: paste it (Cmd+V anywhere in the window, or the Paste button), type it, open a file, or drop text or a .txt, .rtf, .docx or .md file onto the window.
- Follows your Mac's light or dark mode. The reading view stays black so it reads well through teleprompter glass.

## Requirements

- macOS 26 or later (Better Pace uses Apple's SpeechAnalyzer).
- The Swift toolchain. The Xcode Command Line Tools are enough; you don't need full Xcode. Install them with `xcode-select --install`.
- Microphone and Speech Recognition permission. macOS asks the first time you run it.

Better Pace uses only Apple frameworks, so there's nothing else to install.

## Build

```
git clone <this repo>
cd better-pace
swift build -c release
```

To make a double-clickable app:

```
./build.sh            # builds build/Better Pace.app
./build.sh --install  # also copies it to /Applications
```

`build.sh` signs the app with a local certificate named "Notetaker Local Signing" if you have one. If not, it signs ad hoc, which works but means macOS may ask for microphone and speech permission again after each rebuild. The bundle ID is `com.chriscordon.pace`. If you fork the app, change it in `build.sh` and `Info.plist`.

## Script format

Scripts are plain text.

- A blank line starts a new paragraph.
- Anything in [square brackets] is a stage note. It shows on screen but is not something you read aloud.

There is a short example in `examples/sample-script.txt`.

## License

Code is MIT licensed, see `LICENSE`. The Sora fonts in `Resources/Fonts` are under the SIL Open Font License, see `Resources/Fonts/OFL.txt`.

The DoBetter name, logo and app icons (including `AppIcon.icns`, `icon-art.swift` and the `DoBetterLogo` images) are not covered by the license. Please don't use them for your own releases.
