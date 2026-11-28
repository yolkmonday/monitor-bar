# MonitorBar

A tiny macOS menu bar app to control external monitor brightness (over DDC/CI) and Night Shift. One click to dim everything for bedtime.

Built for Apple Silicon Macs with external monitors, where the brightness keys don't work.

## Features

- **Bedtime mode**: all monitors to 5% brightness + Night Shift at warmest
- **Normal mode**: all monitors to 30% + Night Shift off
- Per-monitor brightness sliders
- Night Shift toggle and warmth slider
- Starts at login

## Requirements

- macOS 14+ on Apple Silicon
- Xcode Command Line Tools (`xcode-select --install`)
- [m1ddc](https://github.com/waydabber/m1ddc): `brew install m1ddc`
- A monitor that supports DDC/CI (most do; some USB-C hubs and HDMI ports on certain Macs block it)

## Install

```sh
git clone https://github.com/yolkmonday/monitor-bar.git
cd monitor-bar
./build.sh
```

`build.sh` compiles the app, ad-hoc signs it, installs it to `~/Applications/MonitorBar.app`, and registers a LaunchAgent so it starts at login. Re-run it any time to rebuild.

## Uninstall

```sh
launchctl bootout gui/$(id -u)/com.yolk.monitorbar
rm ~/Library/LaunchAgents/com.yolk.monitorbar.plist
rm -rf ~/Applications/MonitorBar.app
```

## Notes

- Brightness is sent to the monitor when you release the slider.
- Night Shift is controlled through Apple's private `CoreBrightness` framework. It works on current macOS but may break after a macOS update.
- Preset values live in `Sources/main.swift` (`applyPreset`) if you want different levels.

## License

MIT
