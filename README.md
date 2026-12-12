<p align="center"><img src="Resources/AppIcon.png" width="128" alt="MiniEQ icon"></p>

<h1 align="center">MiniEQ</h1>

<p align="center">A tiny equalizer for your Mac's menu bar.<br>Make every app sound better, on any headphones or speakers.</p>

## Download

On a Mac with Apple Silicon, download `MiniEQ.zip` from the [latest release](https://github.com/matteopetrani/MiniEQ/releases/latest), unzip it and drag MiniEQ into Applications.

MiniEQ isn't signed with a paid Apple developer account, so the first time macOS refuses to open it. Try to open it once, then go to System Settings › Privacy & Security and click **Open Anyway**. Or run this in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/MiniEQ.app
```

When a new version is out, a dot appears on MiniEQ's **…** menu, with a link to download it.

On an Intel Mac, or to skip the warning, build it yourself as below.

## Install in one step

Paste this into an AI coding assistant on your Mac (Claude Code, Codex, Gemini CLI…) and let it do the rest:

```text
Install MiniEQ on my Mac from https://github.com/matteopetrani/MiniEQ: install Apple's Command Line Tools if they're missing, clone the repo, run `make build`, copy build/MiniEQ.app to /Applications and open it.
```

When MiniEQ opens, macOS asks to let it record system audio: click **Allow**. That's how it can change the sound of your other apps.

<p align="center">
  <img src="docs/bands.png" width="320" alt="MiniEQ with the 10-band equalizer">
  &nbsp;&nbsp;
  <img src="docs/expert.png" width="320" alt="MiniEQ with an AutoEQ headphone profile">
</p>

## What it does

- **Equalizes everything** you hear: music, videos, calls, games.
- **Fixes your headphones in one click.** Search for your model among almost 9,000 headphones and pick its correction from [AutoEq](https://github.com/jaakkopasanen/AutoEq).
- **Profiles** for each pair of headphones or mood. Click the menu bar icon to jump to the next one.
- **Simple or detailed.** Ten sliders for quick tweaks, or an Expert mode with precise filters.
- **Follows your output.** Speakers, headphones, AirPods: MiniEQ uses whatever you choose in System Settings › Sound, and each output remembers the profile you last used on it: plug in your headphones and their profile comes back, unplug them and the speakers get theirs. Volume keys work as usual.
- **Nothing else to install.** No drivers, no admin password, no account.

## How to use it

MiniEQ lives in the menu bar, not in the Dock.

| Do this | To |
|---|---|
| Click the menu bar icon | Switch to the next profile |
| Shift-click it | Go back to the previous profile |
| Right-click it | Open the panel |

In the panel:

- Use the **power button** to turn the equalizer on and off and compare.
- Click **AutoEQ**, type your headphones' name, and pick a result.
- Drag the **sliders**, or click a number and type a value.
- Press **+** to create a new profile, and drag profiles to reorder them.
- Right-click a profile to rename it, give it an icon, or delete it.
- Leave **Auto** on next to Preamp, so loud boosts never distort.

## Requirements

A Mac with macOS 14.2 (Sonoma) or newer, Apple Silicon or Intel.

## Install by hand

If you'd rather type the commands yourself, open Terminal and run:

```bash
xcode-select --install    # only the first time, if asked
git clone https://github.com/matteopetrani/MiniEQ.git
cd MiniEQ
make run
```

Then drag `build/MiniEQ.app` into your Applications folder to keep it.

Why build it instead of downloading it? An app you build on your own Mac opens without any security warnings, and nobody needs a paid Apple developer account.

## Uninstall

Quit MiniEQ from its **…** menu and delete the app. To remove your profiles too, delete the folder `~/Library/Application Support/MiniEQ`.

## Good to know

- If MiniEQ quits, your Mac simply goes back to its normal sound.
- If you hear silence, check System Settings › Privacy & Security › Screen & System Audio Recording and make sure MiniEQ is allowed.
- Some protected streams may not pass through the equalizer.

## Credits and license

Headphone corrections come from [AutoEq](https://github.com/jaakkopasanen/AutoEq) by Jaakko Pasanen (MIT license, see `LICENSES/AutoEq-MIT.txt`). The measurements belong to their publishers (Rtings, Crinacle, oratory1990 and others).

MiniEQ is released under the MIT license (see `LICENSE`). Curious how it works inside? See [CLAUDE.md](CLAUDE.md).
