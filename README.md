# ecobee-speaker-sync

Play your Mac's sound on all your ecobee thermostats at once. Music, podcasts, a browser tab: whatever the Mac plays goes to every ecobee you tick.

macOS can send its sound to [only one AirPlay speaker at a time](https://support.apple.com/en-us/105068) from Control Center. This small menu bar app sends it to several and starts them together.

> **Early version.** Tests cover the capture and the streaming, using software AirPlay receivers. It has played in sync on three ecobees in one home.

<img src="docs/images/panel.png" width="320" alt="The menu bar panel: an on/off switch, then a tick box and a volume slider for each ecobee">

*The pictures show sample room names.*

## What you need

- A Mac with macOS 14.4 or newer. Only Apple silicon has been tried.
- Apple's command line tools. If they are missing, macOS offers to install them when you run the install command. Run it again afterwards.
- ecobees that support AirPlay, on the same network as the Mac. Developed with the Smart Thermostat Premium.
- An iPhone or iPad, once, to turn on AirPlay. A HomePod was not needed.

## Install

Paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/infinite8looper/ecobee-speaker-sync/main/install.sh | bash
```

This downloads the code to a temporary folder, gets [cliairplay](https://github.com/music-assistant/airplay-cli) and checks its SHA-256, builds the app and puts it in `~/Applications`.

To update, run the same command again. macOS may then ask for the permissions again. To remove the app:

```bash
curl -fsSL https://raw.githubusercontent.com/infinite8looper/ecobee-speaker-sync/main/install.sh | bash -s -- --uninstall
```

From a copy of this repo, `./install.sh` and `./install.sh --uninstall` do the same.

## Set up

The setup guide opens the first time and ticks off each step as it is done.

<img src="docs/images/guide.png" width="480" alt="The setup guide with its four steps">

1. **Turn on AirPlay on each ecobee.** In Apple Home on an iPhone or iPad, open the ecobee's settings and turn on AirPlay. It may be listed as "AirPlay Speaker (Beta)".
2. **Allow local network access** if macOS asks. The app needs it to reach the ecobees.
3. **Tick your ecobees.** Click the speaker icon in the menu bar. Each ecobee has its own volume slider.
4. **Switch it on and play something.** The first time, macOS asks to let the app record system audio. Choose **Allow**.

## Good to know

- **Not for video.** Sound reaches the ecobees about two seconds after the Mac plays it, so it will not match the picture. Pausing and skipping lag by the same amount.
- **The Mac goes silent** while the switch is on. Switch it off to hear the Mac again.
- **The Mac's volume keys** change all ecobees together, and mute mutes them. The sliders set how loud each one is compared with the others. If the Mac's output has no volume control, as with some monitors, only the sliders work.
- **Everything is sent**, including alerts and calls. Turn on a Focus to keep notifications quiet.
- The app keeps the Mac from sleeping on its own while it plays. After 10 minutes of silence it lets go of the ecobees, and the next sound brings them back after a few seconds.
- Nothing is recorded to disk. The app stores only which ecobees you ticked and their volumes.

## If something is wrong

| Problem | Try |
|-|-|
| No ecobees found | Check AirPlay in Apple Home, then **Search again**. Check System Settings > Privacy & Security > Local Network. |
| Connected, but no sound | Check System Settings > Privacy & Security > Screen & System Audio Recording, then switch off and on. |
| "In use elsewhere" | Another device took over that ecobee. Untick and tick it to take it back. |
| "Not reachable, retrying" | Hover over the message for the reason. |

## How it works

A Core Audio process tap captures what the Mac plays. The app gives every 10 ms of audio one wall-clock play time and feeds one cliairplay process per ecobee. The ecobees follow a shared clock, so a given moment is due on all of them at the same instant. An ecobee ticked later joins at the current position. The Mac's audio clock and its system clock differ slightly, so the app adjusts the audio rate by up to 0.1% to keep the delay steady.

## Develop

```bash
brew install shairport-sync
scripts/fetch-cliairplay.sh
swift test -c release -Xswiftc -enable-testing --parallel
```

The streaming tests use real AirPlay receivers that write to files. The capture test plays a tone to a virtual audio device, such as [BlackHole](https://github.com/ExistentialAudio/BlackHole). None of them makes a sound, but the capture test mutes the Mac for a few seconds, and the terminal needs the System Audio Recording permission.

To redraw the pictures, run `swift run EcobeeSpeakerSync --render-screenshots docs/images`.

## Licenses and notices

This project's code is under the [MIT License](LICENSE). It runs cliairplay as a separate program, which keeps its own license (GPL-3.0).

This project is not affiliated with ecobee or Apple.
