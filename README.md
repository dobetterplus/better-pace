# Better Pace

A Mac teleprompter that follows your voice. It listens while you read and scrolls the script to keep your place, so you can speak at your own speed. The idea was inspired by a video from Rafael Ludwig.

![Better Pace](docs/screenshot.png)

## What it does

- Shows your script in a prompter window and underlines the word you're on.
- Listens through the microphone with Apple's on-device speech recognition. Audio stays on your Mac.
- Handles skipped words, ad-libs and recognizer slips without losing your place.
- Takes a script however you have it: paste it (Cmd+V anywhere in the window, or the Paste button), type it, open a file, or drop text or a .txt, .rtf, .docx or .md file onto the window.
- Follows your Mac's light or dark mode. The reading view stays black so it reads well through teleprompter glass.

## Install

You don't need to know how to code. It takes about ten minutes, most of it waiting on Apple's download.

1. Check your Mac's version: Apple menu, then About This Mac. You need macOS 26 or newer.
2. Open Terminal (in Applications, inside the Utilities folder).
3. Paste this line and press Return, then click Install on the box that comes up. It installs Apple's free developer tools, which is how Better Pace gets built on your Mac. Wait for it to finish.

   ```
   xcode-select --install
   ```

4. Paste these lines into Terminal one at a time, pressing Return after each. The last one opens the app.

   ```
   git clone https://github.com/dobetterplus/better-pace.git
   cd better-pace
   ./build.sh --install
   open "/Applications/Better Pace.app"
   ```

Better Pace is now in your Applications folder.

## First run

1. Press the GO button. macOS asks to use your microphone. Click Allow.
2. The first time you start listening, Better Pace downloads Apple's English speech model. It happens once and the app shows a message while it works. If macOS also asks for Speech Recognition, allow that too.
3. If macOS didn't ask, or you clicked Don't Allow, open System Settings, then Privacy & Security, then Microphone, and turn Better Pace on. If Speech Recognition is listed in Privacy & Security, turn it on there as well. Then quit Better Pace and open it again.

To load a script, press Paste (or Cmd+V), press Open, or drop a file onto the window. Press GO and start reading. The button changes to ON AIR while it listens, and the prompter follows your voice. Press it again to stop, and press BACK TO TOP to start over.

## Update

To get the newest version, open Terminal and paste:

```
cd better-pace && git pull && ./build.sh --install
```

Then quit Better Pace and open it again. If macOS asks for the microphone again after an update, allow it.

## For developers

Better Pace needs macOS 26 or later because it uses Apple's SpeechAnalyzer. It uses only Apple frameworks, so there's nothing else to install. The Swift toolchain is required, and the Xcode Command Line Tools are enough; you don't need full Xcode. `swift build -c release` builds the executable.

`./build.sh` builds `build/Better Pace.app`. `./build.sh --install` also copies it to `/Applications`.

`build.sh` signs the app with a local certificate named "Notetaker Local Signing" if you have one. If not, it signs ad hoc, which works but means macOS may ask for microphone and speech permission again after each rebuild. The bundle ID is `com.chriscordon.pace`. If you fork the app, change it in `build.sh` and `Info.plist`.

## Script format

Scripts are plain text.

- A blank line starts a new paragraph.
- Anything in [square brackets] is a stage note. It shows on screen but is not something you read aloud.

There is a short example in `examples/sample-script.txt`.

## License

Code is MIT licensed, see `LICENSE`. The Sora fonts in `Resources/Fonts` are under the SIL Open Font License, see `Resources/Fonts/OFL.txt`.

The DoBetter name, logo and app icons (including `AppIcon.icns`, `icon-art.swift` and the `DoBetterLogo` images) are not covered by the license. Please don't use them for your own releases.
