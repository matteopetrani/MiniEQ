# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

MiniEQ: a native macOS menu bar system-wide equalizer. It follows the output device chosen in System Settings, captures system audio with a CoreAudio process tap, runs it through its own biquad EQ inside a CoreAudio IO proc, and plays it back to the same device. See `README.md` for user-facing behavior.

## Build and run

No Xcode project, no SwiftPM, no tests, no linter. Plain `swiftc` driven by a shell script (Command Line Tools only, host architecture via `uname -m`, macOS 14.2 target because of process taps).

```bash
make build    # ./scripts/build.sh → build/MiniEQ.app (wipes build/ each run, ad-hoc signs)
make run      # build + open
open build/MiniEQ.app --args -showPanel YES [-panelScreen expert|browser|icons] -snapshot /tmp/panel.png   # open the panel (or a screen) and save it as a PNG
```

- The app is compiled from `Sources/App/*.swift` + `Sources/Shared/*.swift` (globbed, so new files are picked up).
- `Resources/AppIcon.png` is the 1024 px icon master, already on the macOS icon grid (824 px body, 100 px margin); `build.sh` turns it into `AppIcon.icns` with `sips` + `iconutil`. The panel header shows it via `NSApp.applicationIconImage`.
- `Resources/AutoEQCatalog.json` is copied into the bundle; regenerate it with `python3 scripts/fetch-autoeq-catalog.py` (stdlib only, ~9k downloads from raw.githubusercontent.com, a few minutes; `--limit N --out /tmp/x.json` for a quick check). It lists files from AutoEq's `results/INDEX.md`, not the GitHub tree API: the recursive tree is truncated for that repo and the API is rate-limited to 60 calls/hour. Entries: `m` model, `b` brand (from `dbtools/manufacturers.tsv`), `s` source (+ rig), `c` form, `p` preamp, `f` filters `TYPE,freq,gain,Q;…` — AutoEq's `8_PEAKING_WITH_SHELVES` config, which is what autoeq.app uses for eqMac Expert.
- Using the tap requires System Audio Recording permission (`NSAudioCaptureUsageDescription` in `Resources/Info.plist`). `build.sh` pins the ad-hoc signature's designated requirement to the bundle ID so the TCC grant survives rebuilds; don't drop that flag. Running the app mutes the output device's normal playback while the tap is read, so audio goes silent if the tap is denied or broken.
- Never touch `AVAudioEngine.inputNode`: it binds the default input (microphone), triggers a Microphone TCC prompt and blocks the main thread until it is answered.
- Screenshots via `screencapture` only show the desktop unless the terminal has Screen Recording permission; use the `-snapshot` launch argument instead (it renders the panel flat, without the live material blur).
- UI input can be tested in-process without Accessibility permission: compile `Sources/App/*.swift` (minus `Main.swift`) + `Sources/Shared/*.swift` with a `main.swift` that hosts a view in an `NSWindow` and feeds `window.sendEvent(NSEvent.mouseEvent/keyEvent…)`; synthesized events take the real responder path (except `NSButton`s, e.g. in alerts, whose mouse tracking loop waits for a queued mouse-up: use `performClick`). Point `ProfileStore.storeURL` and `ProfileIcons.folder` at a temp dir first (inside `MainActor.assumeIsolated`) so the user's profiles and icons are untouched. `EditableNumber` edits through `NumberField` (an `NSTextField`) because arrow keys arrive there as `moveUp:`/`moveDown:` in `control(_:textView:doCommandBy:)`.
- DSP can be tested offline: compile `Sources/Shared/*.swift` with a `main.swift` that feeds sine buffers through `EQProcessor.process` and compares against `Profile.responseDB`.

## Architecture

- `Sources/Shared/SystemAudioTap.swift`: creates a private `CATapDescription` tap bound to the default output device UID (own process excluded to avoid feedback, `muteBehavior = .mutedWhenTapped`) and wraps it in a private aggregate device whose main sub-device is that output. Destroying it (or crashing) restores normal audio.
- `Sources/Shared/AudioEngine.swift`: `AudioEngineController` (main actor, UI-facing) follows the default output and rebuilds (debounced 0.35 s) when it changes. `AudioPipeline` does all CoreAudio setup on a private serial queue (creating the IO proc can wait on a permission prompt): tap → aggregate → `AudioDeviceCreateIOProcIDWithBlock`, whose input is the tap and whose output is the real hardware, on one clock. Headset mic streams are switched off via `kAudioDevicePropertyIOProcStreamUsage`. Hardware volume keys act after MiniEQ, so there is no volume handling.
- `Sources/Shared/EQProcessor.swift`: real-time processor run inside the IO proc. Up to 32 biquads (Double precision, transposed DF-II) plus a ramped preamp. Settings arrive via `update` and are adopted with `os_unfair_lock_trylock`; no allocation or blocking on the IO thread.
- `Sources/Shared/Biquad.swift`: RBJ cookbook coefficients (shelves use Q like AutoEQ), used by both the DSP and the curve display, so the curve is what plays. `Profile.effectiveFilters` = the AutoEQ filters, or one peak per fixed band at Q √2 for manual profiles.
- `Sources/Shared/AudioHardware.swift`: CoreAudio helpers (device enumeration, default output, `DefaultOutputListener`).
- `Sources/Shared/AutoEQ.swift`, `AutoEQCatalog.swift`, `Profile.swift`: AutoEQ text parsing, embedded catalog search (`AutoEQCatalog.json`: 10 parametric filters per model, encoded as `TYPE,freq,gain,Q;…`), profile model/persistence (`ProfileStore.playing` is the selected profile with the auto preamp applied; always hand that to the engine and the curve). `Profile.expertFilters`/`setFilters` back the expert view; `automaticPreamp` = minus the curve's peak boost. Dragging a fader on a filter-based profile converts it to a manual 10-band profile.
- `Sources/App/`: SwiftUI/AppKit UI. `StatusItemController` owns the menu bar item, the `NSVisualEffectView`-backed panel and the profile-cycling HUD (click = next profile, ⇧-click = previous, right-click/ctrl-click = open panel). `Design.swift` holds the adaptive `Palette` (accent is darker in light mode for contrast; use `Color.primary.opacity` for neutral fills, never hard-coded white/black), the glass styling (`NativeGlass`: `.glassEffect` on macOS 26, `.regularMaterial` before), `Fader`, the curve view and the editable dB field; `PanelView` (with `PreampRow` and `ProfileChips`, the drag-to-reorder chip row), `ExpertView`, `AutoEQBrowser` and `IconPicker` are the screens, switched by `PanelState`. The order of `ProfileStore.profiles` is the cycling order (`move(_:to:)`). `ProfileIcons` copies user icons (SVG/PDF/PNG) into `~/Library/Application Support/MiniEQ/Icons` and serves them as template images (`Profile.iconFile` holds the file name); the status item follows the selected profile's icon and greys out when bypassed. The panel's rounded shape comes from `NSVisualEffectView.maskImage` (a stretchable rounded rect): a layer corner radius alone leaves the behind-window blur and the window shadow square.

## Publishing

Public at github.com/matteopetrani/MiniEQ; people build it themselves (`make run`), which avoids Gatekeeper because a locally built app has no quarantine flag. Own code is MIT (`LICENSE`); the bundled catalog derives from AutoEq, whose MIT license is in `LICENSES/AutoEq-MIT.txt` and must stay. The app is unsandboxed and only ad-hoc signed. Bundle ID `io.github.matteopetrani.minieq` (Info.plist, the designated requirement in `build.sh`, the audio queue and aggregate-device UIDs).
