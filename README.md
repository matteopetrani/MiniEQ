<p align="center"><img src="Resources/AppIcon.png" width="128" alt="MiniEQ icon"></p>

# MiniEQ

A native macOS menu bar equalizer for all system audio. It follows whatever
output you pick in System Settings › Sound (speakers, headphones, AirPods, …),
captures what apps play to it, applies a 10-band or a parametric (Expert) EQ,
with AutoEQ profiles, and plays the result to the same device. No driver and no admin password.

```
apps ──▶ selected output device
          │  (CoreAudio process tap captures and mutes this stream)
          ▼
   MiniEQ.app ──▶ biquad EQ (AutoEQ filters or 10 bands) ──▶ same output device
```

## Requirements

- macOS 14.2 or newer (process taps)
- Apple Silicon or Intel (the build targets the Mac it runs on)
- Command Line Tools with a macOS SDK (`xcode-select --install`). **Xcode is not required.**

## Build and run

```bash
xcode-select --install       # once, if the Command Line Tools are missing
git clone https://github.com/matteopetrani/MiniEQ.git
cd MiniEQ
make run                     # builds build/MiniEQ.app and opens it
cp -R build/MiniEQ.app /Applications/   # optional: keep it
```

Building it yourself is the intended way to install it: an app you compile
locally carries no quarantine flag, so Gatekeeper doesn't block it, and no
Apple Developer account is needed. A downloaded prebuilt copy would be
blocked, because it is only ad-hoc signed and not notarized.

The app is a menu bar agent (no Dock icon). On first launch macOS asks for
permission to record system audio; allow it. Until it is granted, the tap has
nothing to capture.

To uninstall, quit MiniEQ from its `…` menu, delete the app, and remove
`~/Library/Application Support/MiniEQ` (profiles and icons) and its
settings with `defaults delete io.github.matteopetrani.minieq`.

## Using it

| Gesture | Action |
|---|---|
| Left-click menu bar icon | Select the next profile (a HUD confirms) |
| ⇧ + left-click | Select the previous profile |
| Right-click (or ctrl-click) | Open / close the panel |

In the panel:

- **Profile chips** switch instantly; `+` creates a manual profile. Drag a chip
  sideways to reorder (or right-click › Move Left/Right): the menu bar click
  cycles in this order.
- **AutoEQ** searches the bundled AutoEq library (about 8,800 measurements) and
  imports the one you pick. These are the same filters autoeq.app gives for
  "eqMac (Expert Equalizer)": a low shelf at 105 Hz, 8 peaks and a high shelf at
  10 kHz. The `…` menu can also import a `ParametricEQ.txt`/`GraphicEQ.txt` file
  or paste AutoEQ text from the clipboard.
- **10 Bands / Expert** tabs: every profile has two equalizers, and the tab you
  pick is the one you hear. **10 Bands** is the fader EQ (peaks at 32 Hz–16 kHz,
  Q √2). **Expert** is a list of filters with type, frequency, Q and gain, with
  add and remove; AutoEQ imports open there and play their real filters. Editing
  one never changes the other, so you can switch back and forth. The first time
  a profile switches to Expert, it starts from its ten bands as peaks, so the
  sound doesn't change. The curve always shows what plays.
- The panel is as tall as its content: in Expert it grows with the number of
  filters so every row shows, and scrolls only if the screen is too short.
- **Numbers** (band dB, preamp, and frequency/Q/gain in Expert) are editable:
  click one, type a value (comma or period), or use ↑/↓ to step by the last
  digit shown (0.1 dB, 0.01 Q, 1 Hz; ⇧ for ten steps). Changes apply as you
  step; Return keeps them, Esc restores the value from before the edit. In
  Expert, ⇥ keeps the value and opens the next field (frequency, Q, gain, then
  the next row) and ⇧⇥ the previous one; with no field open, ⇥ starts at the
  first, so the whole table can be edited from the keyboard.
- **Icons**: right-click a profile chip (or use `…`) › Icon… to give the profile
  an icon from an SVG, PDF or PNG with a transparent background. The menu bar
  then shows the active profile's icon, so cycling profiles is visible at a
  glance. Only the icon's shape is used: it is coloured like any menu bar icon
  (and in the accent colour in the panel), whatever colour the file has.
  Imported icons are copied to `~/Library/Application Support/MiniEQ/Icons`
  and listed on the Icon screen for reuse; ⊖ next to one deletes that copy
  (asking first if profiles use it, which then go back to no icon).
- **Reset Bands** / **Reset Filters** (`…` menu) resets the equalizer of the
  current tab only; Reset Filters goes back to ten flat peaks.
- **Preamp** sets the overall gain. **Auto** keeps it at minus the curve's
  highest boost, so boosts never clip (it matches AutoEq's own preamp).
- Output follows System Settings › Sound; the volume keys work as usual.

## How it works

**Capture** — `SystemAudioTap` creates a CoreAudio process tap bound to the
current default output device (MiniEQ's own process excluded, so its output is
not captured again) and wraps it in a private aggregate device clocked by that
output. The tap mutes the original stream only while MiniEQ is reading it.

**Engine** — one CoreAudio IO proc on the aggregate device reads the tapped
audio and writes to the real hardware on the same clock. In between, a cascade
of biquad filters (RBJ cookbook, double precision) and a ramped preamp run on
the audio thread without locks or allocations. When the default output changes,
the pipeline rebuilds on the new device. The hardware volume keys act after
MiniEQ, so they need no special handling.

**AutoEQ** — `AutoEQParser` reads the standard AutoEQ text formats (the
semicolon-separated `GraphicEQ:` line and the `Filter N: ON …` parametric
blocks). Parametric profiles are applied as real biquads with their own Q (shelves
use Q like AutoEq does) on the Expert tab. Their 10 Bands tab starts from the
closest match (the summed response at each band centre), which you can then
edit separately. A GraphicEQ file becomes the ten bands.
`scripts/fetch-autoeq-catalog.py` rebuilds the bundled library from AutoEq's
`results/INDEX.md`, with brands from AutoEq's `dbtools/manufacturers.tsv`.

## Limitations and distribution notes

- **Ad-hoc signing.** The build script signs with `-` so it runs locally. To
  distribute, sign with a Developer ID Application certificate and notarize.
- **App Store:** not viable (the app is not sandboxed).
- The tap is private to the process: if MiniEQ quits or crashes, the system
  releases it and audio plays unequalized again.
- Protected (DRM) audio may not be capturable.

## Attribution

- AutoEQ filter data and formats come from
  [jaakkopasanen/AutoEq](https://github.com/jaakkopasanen/AutoEq) (MIT, see
  `LICENSES/AutoEq-MIT.txt`): `Resources/AutoEQCatalog.json` is derived from
  its published results. The measurements behind those profiles belong to
  their respective sources (Rtings, Crinacle, oratory1990, Innerfidelity, …);
  keep their attribution if you ship a profile catalogue.

## License

MIT, see `LICENSE`. The bundled AutoEq data stays under AutoEq's MIT license
(`LICENSES/AutoEq-MIT.txt`).
