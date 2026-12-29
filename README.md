# TinyVoice

Offline dictation keyboard for iPhone, built with SwiftUI, UIKit and [TinyASR](https://github.com/dkaraush/tinyasr). The app and keyboard use Russian. The recognizer handles Russian speech with English terms like `GitLab` and `merge request`.

[Инструкция на русском](README.ru.md) · [Build](#build) · [Privacy](#privacy) · [Raycast](#raycast)

<p align="center">
  <img src="Docs/Screenshots/home.png" width="31%" alt="TinyVoice microphone controls and vocabulary in dark mode">
  <img src="Docs/Screenshots/keyboard.png" width="31%" alt="TinyVoice keyboard after inserting a mixed Russian and English sentence in a test app">
  <img src="Docs/Screenshots/comparison.png" width="31%" alt="Recognition of the same sample with and without vocabulary hints">
</p>

The screenshots show an iPhone 13 with a custom vocabulary. VoicePad is a separate app used for testing.

[Light mode](Docs/Screenshots/light.png) · [Light keyboard](Docs/Screenshots/keyboard-light.png) · [Recording](Docs/Screenshots/recording.png)

## Dictate

1. Install the app on your iPhone using the steps below. Open **Settings → General → Keyboard → Keyboards → Add New Keyboard**. Select **TinyVoice**, then enable **Allow Full Access** for it.
2. In TinyVoice, tap **Включить без таймера** and grant microphone access. This keeps the audio session active until stopped or interrupted by iOS.
3. In a text field, hold the globe key and select TinyVoice. Tap **Диктовать**, speak, then tap **Остановить и вставить**. Each recording lasts up to 60 seconds.
4. To end the microphone session, return to TinyVoice and tap **Выключить микрофон**.

If you hide the keyboard during dictation, reopen it within 30 seconds to insert the draft. After a call, TinyVoice attempts to resume when iOS permits. If the app is terminated, start the microphone again. Some apps and secure fields restrict third-party keyboards.

## Vocabulary

Open **Словарь → Править**. Separate entries with spaces or newlines. Use quotation marks for multiword phrases.

```text
GitLab pipeline "merge request" YouTrack
Kubernetes Docker ClickHouse Postgres
```

The first 64 entries are passed to TinyASR. Recognition depends on the model's vocabulary and the recording. **Вес подсказок** controls the strength of the hints (default 1.3). **Сравнить распознавание** runs the same audio twice. Try the built-in example to compare the transcriptions before changing the weight.

## Build

Use an Apple Silicon Mac with full Xcode, Git, Rust via [rustup](https://rustup.rs), [XcodeGen](https://github.com/yonaskolb/XcodeGen) and FFmpeg. The deployment target is iOS 17. The development setup used Xcode 27.3, XcodeGen 2.46 and Rust 1.99.

```sh
brew install xcodegen ffmpeg
git clone https://github.com/Kaidstor/TinyVoice.git
cd TinyVoice
export TINYVOICE_BUNDLE_ID=org.example.myvoice
export TINYVOICE_TEAM=YOURTEAMID
./Scripts/prepare.sh
open TinyVoice.xcodeproj
```

Choose your own unique bundle ID and Apple Developer team ID before running the script. Your team must be able to provision App Groups. The generated app and keyboard use the same group, `group.$TINYVOICE_BUNDLE_ID`. Check **Signing & Capabilities** for both targets. Run the **TinyVoice** scheme on your iPhone. Regenerate the project after changing these variables or `project.yml`.

The preparation script fetches the [pinned TinyASR source](https://github.com/dkaraush/tinyasr/tree/c2e03f26442ab2e4b9e14c3919a85eede2f86d84), checks SHA-256 hashes for the two compressed models, applies the explicit phrase API patch, and builds static libraries for iPhone and Apple Silicon Simulator. It uses macOS `say` and FFmpeg to generate the Russian demo locally. If needed, list voices with `say -v '?'` and export `TINYVOICE_VOICE` with the name of an installed Russian voice. Generated data stays under `.build/` and the Xcode project is disposable.

For an unsigned compile check, omit both environment variables and run this after preparation.

```sh
xcodebuild -project TinyVoice.xcodeproj -scheme TinyVoice \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## Privacy

The keyboard uses a shared App Group to send commands to the app and receive text. Full Access enables this communication. The app captures microphone input and performs recognition locally. Neither target needs an API key or a network service at runtime.

- The iOS microphone indicator stays visible while the session is active, including between dictations. Only audio from an active keyboard dictation is buffered for recognition.
- The standalone comparison recorder writes a temporary WAV file and removes it when recording finishes. Its sample stays in memory for repeated comparisons.
- Vocabulary is stored in app preferences. The latest transcription can exist in the shared container until the response is replaced or cleared. The receiving app controls any text you insert or copy.

## Raycast

The optional Mac tool imports missing entries from **Raycast Dictation → Vocabulary** into a **Debug** build. Launch TinyVoice once and turn its microphone off first. Connect and unlock your paired iPhone. Keep the same `TINYVOICE_BUNDLE_ID` used for signing.

```sh
xcrun devicectl list devices
export TINYVOICE_DEVICE=YOUR_IPHONE_UDID
./Tools/tinyvoice-sync --list
./Tools/tinyvoice-sync --check
./Tools/tinyvoice-sync
```

The command reads the visible English Raycast settings through macOS Accessibility. Authorize the terminal and confirm the Vocabulary command in Raycast if prompted. Changes to Raycast's UI can affect this tool. It compares entries case-insensitively, preserves existing entries, and relaunches TinyVoice only when adding terms. It never writes to Raycast. No background sync is installed.

## License and credits

TinyVoice is released under the [MIT License](LICENSE). [TinyASR and its language model](https://github.com/dkaraush/tinyasr#license) are licensed under [Apache 2.0](Licenses/TinyASR.txt). [Silero VAD](https://github.com/snakers4/silero-vad) is licensed under [MIT](Licenses/Silero-VAD.txt). The model files and demo audio are generated or downloaded during setup and are excluded from this repository.

[Scripts/phrases.patch](Scripts/phrases.patch) extends the TinyASR C interface in `include/tinyasr.h` and `src/ffi.rs` to accept one explicit phrase per line. This lets the keyboard send separate hints without joining unrelated neighboring words.
