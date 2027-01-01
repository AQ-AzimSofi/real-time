# Realtime HUD for Windows

The Windows version of Realtime HUD: a separate C# / WPF app that shares the design, prompts and file formats of the macOS app.
Tested on Windows 11. The Windows features it uses start with Windows 10 version 2004.

## Modes

| | Gemini (cloud) | Record only |
| --- | --- | --- |
| What you get | Live transcript, translation, terms, summary, optional recording | One `.m4a` with both sides of the meeting |
| Data leaves the PC | Yes | No |
| API key | Needed | Not needed |

Switch modes from the tray icon or in Settings. In record-only mode, both Ctrl+Alt+S and Ctrl+Alt+R start and stop the recording.

Files go to `Documents\RealtimeHUD`, including `debug.log`.

## Build and run

Requires the .NET 10 SDK (`winget install Microsoft.DotNet.SDK.10`).

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build-windows.ps1 -Install
```

Then open "Realtime HUD" from the Start menu. "Launch at login" is in the tray menu.

## API key

The first key found is used:

1. a key pasted in Settings (encrypted for your Windows account)
2. the environment variable chosen in Settings
3. `GEMINI_API_KEY`
4. `GEMINI_API_KEY` in `.env` in the working directory, then in `~/.config/realtime-hud/.env`
5. `GEMINI_API_KEY_PAID`, then any other `GEMINI_API_KEY_*` variable

Settings shows which one is in use.

## Hotkeys

| Keys | Action |
| --- | --- |
| Ctrl+Alt+S | Start / stop |
| Ctrl+Alt+R | Start / stop recording |
| Ctrl+Alt+E | Explain the last minute in plain English |
| Ctrl+Alt+Y | Update the 要約 now |
| Ctrl+Alt+C | Copy the whole session as Markdown |
| Ctrl+Alt+K | Clear the screen (the saved transcript keeps everything) |
| Ctrl+Alt+H | Show / hide the overlay |
| Ctrl+Alt+Space | Edit mode: click, scroll, select text, drag |
| Ctrl+Alt+, | Open / close Settings |

If another app already owns a shortcut, the overlay says so at startup. The tray menu has the same actions.

## Differences from the macOS app

- No on-device transcription engine. Use record-only mode when audio must not leave the PC.
- Echo cancellation uses the Windows voice processing of the microphone, so how well it works depends on the device. Headphones are still the safest choice.
- The mic is the default input in Windows Sound settings, also when Teams or Zoom uses another one. 相手 is what all apps play, on any output device and at any speaker volume.
- The overlay cannot appear over games in exclusive full-screen mode. Normal full-screen windows are fine.

## Tests

```powershell
dotnet test windows
```

Checks without a meeting. Pipe the output so PowerShell waits for it:

```powershell
build\windows\RealtimeHUD.exe --test Tests\Fixtures\japanese-short.m4a | Out-Host   # Gemini transcription, translation, summary
build\windows\RealtimeHUD.exe --explain | Out-Host                                  # "explain the last minute" on sample lines
build\windows\RealtimeHUD.exe --capture-check | Out-Host                            # opens both audio devices for 3 s, saves nothing
build\windows\RealtimeHUD.exe --snapshot overlay.png                                # renders the overlay with sample content
```
