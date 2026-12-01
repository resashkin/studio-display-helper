<p align="center"><img src="icon/icon_1024.png" width="160" alt="Studio Display Helper icon"></p>

<h1 align="center">Studio Display Helper</h1>

<p align="center">A tiny macOS menu bar app for people who use a MacBook with an Apple Studio Display.</p>

It replaces two apps I was running just for this setup (an equalizer and a display manager):

- **Cleaner voice from the Studio Display speakers.** Cuts the bass (low-shelf, 250 Hz, −17 dB by default, adjustable from the menu). It only works while the Studio Display speakers are the sound output. When the monitor is off or you switch to headphones, it gets out of the way by itself.
- **Built-in screen off while the Studio Display is connected.** The MacBook screen is switched off entirely (not just dimmed) and comes back by itself when you turn the monitor off or unplug it.
- **Press ⌘ five times in a row** to bring the built-in screen back at any moment.
- **Keyboard backlight stays on.** macOS turns it off together with the built-in screen; the helper turns it back on.

## Install

### Homebrew

```sh
brew tap resashkin/tap
brew trust resashkin/tap   # newer Homebrew asks to trust third-party taps
brew install --cask studio-display-helper
```

### Download

Grab `StudioDisplayHelper-x.y.z.zip` from [Releases](https://github.com/resashkin/studio-display-helper/releases), unzip and move `StudioDisplayHelper.app` to `/Applications`.

The app is not notarized, so macOS will refuse to open it the first time. Either run

```sh
xattr -dr com.apple.quarantine /Applications/StudioDisplayHelper.app
```

or open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.

## First launch

The app lives in the menu bar (monitor icon) and adds itself to **Open at Login**. macOS will ask for two permissions:

| Permission | Why |
|---|---|
| **System Audio Recording** | to pass the sound through the equalizer |
| **Accessibility** | to notice the ⌘ ×5 shortcut |

Everything else is in the menu: switch features on and off, set the bass level, turn the built-in screen on or off by hand.

## How it works

- **EQ**: a Core Audio process tap on the Studio Display speakers (macOS 14.4+) mutes the original stream; a private aggregate device plays it back through a low-shelf biquad. If the app quits or crashes, the system sound simply comes back unprocessed.
- **Built-in screen**: the private `CGSConfigureDisplayEnabled` call, the same one other display utilities use. A switched-off Studio Display stays in the macOS display list for minutes, so the helper treats it as gone as soon as its USB speakers disappear.
- **Keyboard backlight**: the private `KeyboardBrightnessClient` from CoreBrightness.

Private APIs can break with a macOS update. Tested on macOS 27 with an Apple Silicon MacBook.

Log: `~/Library/Logs/studio_display_helper.log` (also in the menu).

## Build from source

Needs Xcode Command Line Tools.

```sh
./build.sh           # → build/StudioDisplayHelper.app + zip (universal, ad-hoc signed)
./deploy.sh          # build signed with your Apple Development identity, install to /Applications, restart
```

## License

MIT
