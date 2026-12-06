# Realtime HUD

A macOS menu bar app that pins a glasses-style HUD to the top-left corner of the screen during meetings:
live Japanese transcription, English translation, term lookups and a running summary.

- Mic is labelled 自分 and Mac audio output (Zoom / Meet / Teams) is labelled 相手; each source is a separate stream.
- The overlay sits above full-screen apps, appears on every Space, and is hidden from screen sharing.
- Clicks pass through the overlay until edit mode is turned on.
- Every session is saved as Markdown in `~/Documents/RealtimeHUD/`, with the summary and TODOs appended when it stops. With "Save audio" on, each source is also saved as `<session>_me.m4a` and `<session>_them.m4a`.

## Engines

| | Gemini (cloud) | Apple (on-device) |
| --- | --- | --- |
| Transcription | `gemini-3.5-transcribe-live` (Live API, WebSocket) | SpeechAnalyzer / SpeechTranscriber (`ja-JP`) |
| Translation + terms | `gemini-3.5-flash-lite`, one call per utterance | Translation framework, plus the on-device LLM for terms |
| Summary | `gemini-3.5-flash-lite`, rolling, every 60 s | Foundation Models (needs Apple Intelligence) |
| Data leaves the Mac | Yes | No |

## Build and run

Requires macOS 26 and the Swift toolchain (Command Line Tools is enough; Xcode is not needed).

```sh
./scripts/create-signing-cert.sh      # once: stable signature so permissions survive rebuilds
./scripts/build-app.sh --install      # builds and copies to /Applications
```

Then open "Realtime HUD" from Spotlight. The menu bar icon has the engine switch and "Launch at login".

On first start, macOS asks for Microphone and Screen & System Audio Recording permission. Without the signing certificate the build is ad-hoc signed, and these permissions have to be granted again after every rebuild.

API key: put it in `.env` (gitignored, see `.env.example`):

```sh
echo "GEMINI_API_KEY=..." > .env
```

The app looks for the key in this order: the `GEMINI_API_KEY` environment variable, `.env` in the repo root (next to `build/`), `.env` in the working directory, `~/.config/realtime-hud/.env`, and finally a key pasted in Settings (stored in the Keychain).

Settings (menu bar icon > Settings):

- Vocabulary: names and project terms that improve recognition, for example `検収, SLA, 稟議`
- For the Apple engine: the "Download ja→en translation pack" button, and Apple Intelligence turned on in System Settings

## Hotkeys

| Keys | Action |
| --- | --- |
| ⌃⌥S | Start / stop |
| ⌃⌥Space | Edit mode: click, scroll the full history, select text |
| ⌃⌥H | Show / hide the overlay |
| ⌃⌥, | Open / close Settings (engine, opacity, display toggles) |
| ⌃⌥K | Clear the screen (the saved transcript keeps everything) |

## Testing without a meeting

```sh
say -v Kyoko -o /tmp/ja.aiff "来週のリリースは稟議が通ってから検収します"
GEMINI_API_KEY=... .build/debug/RealtimeHUD --test /tmp/ja.aiff --engine gemini
.build/debug/RealtimeHUD --test /tmp/ja.aiff --engine apple
.build/debug/RealtimeHUD --snapshot /tmp/overlay.png   # renders the overlay with sample content
```

## Notes

- Use headphones, or turn on "Echo cancellation" in Settings, so the mic does not pick up the other side a second time.
- A Gemini transcription session lasts at most 10 minutes. The app rotates the WebSocket every 9 minutes without dropping audio.
