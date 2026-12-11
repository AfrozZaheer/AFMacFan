<p align="center"><img src="Resources/AppIcon.png" width="160" alt="AFMacFan icon"></p>

# AFMacFan

A small, free macOS app that shows every temperature sensor in your Mac, controls the fans, and
shows which apps are heating it up. It talks directly to the AppleSMC. No kernel extensions,
no background daemons, no network access.

## Requirements

- A Mac with Apple Silicon and fans (MacBook Pro, Mac mini, Mac Studio, …). Tested on an M5 Pro.
  Intel Macs aren't supported: they report temperatures in a different format.
- macOS 15 or later
- Xcode or the Command Line Tools (`xcode-select --install`) to build

## Build & run

    ./build.sh
    open build/AFMacFan.app      # or drag build/AFMacFan.app into /Applications

To make a shareable disk image, run `./make-dmg.sh`. It creates `dist/AFMacFan-<version>.dmg` with
the app, an Applications shortcut and a short "How to Open" note. The app isn't notarized, so the
first launch needs **System Settings > Privacy & Security > Open Anyway**.

## Layout

The window has a fixed size with three tabs. Nothing scrolls.
- **Home**: key temperatures, fans and mode, the top heat sources, and macOS's own heat status (whether it's slowing the chip down).
- **Sensors**: every sensor, grouped by part (CPU, GPU, Memory, …). Pick a group on the left.
- **Hot Apps**: what's using the most power right now, with Quit and Stop buttons.

The icon is drawn by `Tools/make-icon.swift`. Delete `Resources/AppIcon.icns` and rebuild to regenerate it.

## Fan control

Reading temperatures needs no special rights. Changing fan speed needs root. The first time,
click **Install Helper**. macOS asks for your password and installs a tiny setuid-root tool at
`/usr/local/libexec/afmacfan-smcfan`. That tool can only run three commands:
`set <fan> <rpm>`, `auto <fan>` and `auto-all`. It always clamps the speed to the fan's own min/max.

Modes:
- **Auto**: macOS is in charge (the default).
- **Manual**: one slider sets every fan as a percentage of its range.
- **Curve**: the fans follow the hottest CPU core. They run at minimum speed below *Start* and full speed at *Full*.
- **Max**: all fans at full speed.

When you quit the app, the fans go back to Auto. If macOS takes a fan back, the app sets your
speed again within a few seconds.

If a rebuild changes the helper's code, the app asks you to install it again.

Uninstall the helper:

    sudo rm /usr/local/libexec/afmacfan-smcfan

## Hot Apps

This section lists the apps and programs using the most power right now. Power is in watts, from
macOS's per-process energy counters. CPU is shown too: 300% means three cores fully busy. Each app
is one row, however many processes it has. Each row is labelled by how safe it is to stop:

| Label | Meaning | Button |
|---|---|---|
| Leftover | Its app was deleted, but the process kept running in memory | Stop |
| App | A normal app in the Dock | Quit (normal quit, asks to save) |
| Background | A helper from a third-party app, not part of macOS | Stop |
| Terminal | Started from a terminal window, or by something that was | Stop |
| Simulator | Runs inside the iOS Simulator (shown as one row) | none (quit Simulator instead) |
| macOS | Part of macOS, or runs as admin | none |

Quit and Stop always ask you to confirm first. Quit is a normal app quit. Stop asks the processes
to exit and force-stops any that are still running 3 seconds later.

## Sensor names

Apple doesn't document SMC keys. The groups (CPU, GPU, Memory, SSD, Battery, …) follow community
conventions for Apple Silicon. Each sensor also shows its raw key (e.g. `Tp00`), and unknown keys
are listed under "Other".

## Safety

- The app always starts in **Auto**. It hands the fans back to macOS when you quit, and again on the
  next launch if it ever crashed while they were forced.
- The fan helper only accepts speeds within each fan's own minimum and maximum. It can't stop a fan.
- AFMacFan never offers to stop macOS processes, processes owned by other users, or the iOS Simulator.
- Use at your own risk: see the [license](LICENSE).

## License

MIT
