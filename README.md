<img src="icon/AppIcon.png" width="128" alt="MonitorBar icon">

# MonitorBar

A tiny macOS menu bar app to control external monitor brightness (over DDC/CI) and Night Shift. One click to dim everything for bedtime.

Built for Apple Silicon Macs with external monitors, where the brightness keys don't work.

## Features

- One-click modes. Built-in presets:
  - **Kerja** (work): 70%, Night Shift off
  - **Baca/Malam** (reading at night): 25%, Night Shift medium
  - **Tidur** (bedtime): 5%, Night Shift at warmest
  - **Movie**: 40%, Night Shift off
- Custom modes: set the sliders, then "Simpan setelan sekarang sebagai mode" (save current settings as a mode). Each mode stores brightness per monitor plus Night Shift. Use the pencil icon to overwrite, delete, or restore the built-in presets.
- Per-monitor brightness sliders
- Night Shift toggle and warmth slider
- Per-monitor power toggle: software-disconnects an external display so macOS treats it as unplugged, with a "Nyalakan" button to bring it back
- Starts at login

## Requirements

- macOS 14+ on Apple Silicon
- Xcode Command Line Tools (`xcode-select --install`)
- [m1ddc](https://github.com/waydabber/m1ddc): `brew install m1ddc`
- A monitor that supports DDC/CI (most do; some USB-C hubs and HDMI ports on certain Macs block it)

## Install

### Download (recommended)

1. `brew install m1ddc`
2. Download `MonitorBar-x.y.z.dmg` from [Releases](https://github.com/yolkmonday/monitor-bar/releases/latest). It is signed with a Developer ID and notarized by Apple.
3. Open the DMG and drag MonitorBar to Applications.
4. Launch it, then turn on "Jalankan saat login" (launch at login) in the panel if you want.

### Build from source

```sh
git clone https://github.com/yolkmonday/monitor-bar.git
cd monitor-bar
./build.sh
```

`build.sh` compiles the app, ad-hoc signs it, installs it to `~/Applications/MonitorBar.app`, and registers a LaunchAgent so it starts at login. Re-run it any time to rebuild.

### Releasing (maintainer)

Bump `VERSION`, then `./release.sh` builds, signs with Developer ID, notarizes and staples the app and the DMG into `dist/`.

## Uninstall

DMG install: turn off "Jalankan saat login", quit, and delete `/Applications/MonitorBar.app`.

Source build:

```sh
launchctl bootout gui/$(id -u)/com.yolk.monitorbar
rm ~/Library/LaunchAgents/com.yolk.monitorbar.plist
rm -rf ~/Applications/MonitorBar.app
```

## Notes

- Brightness is sent to the monitor when you release the slider.
- Night Shift is controlled through Apple's private `CoreBrightness` framework. It works on current macOS but may break after a macOS update.
- The monitor power toggle uses a private CoreGraphics API (`CGSConfigureDisplayEnabled`). The effect lasts until reboot or replug, and the last active display can't be turned off.
- Modes are saved in UserDefaults (`com.yolk.monitorbar`). Built-in preset values live in `Sources/main.swift` (`DisplayMode.presets`).
- The UI labels are in Indonesian.

## License

MIT
