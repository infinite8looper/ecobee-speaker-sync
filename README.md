# spotify-ecobee

Play Spotify on all your ecobee thermostats at once, from a small Mac menu bar app.

The app adds a speaker called **All Ecobees** to Spotify. Pick it on your phone, tablet or computer, and the Mac sends the music to every ecobee you ticked.

> **Early version.** Tests cover the streaming with software AirPlay receivers. Playing music out loud on ecobees has not been tested yet.

<img src="docs/images/panel.png" width="320" alt="The menu bar panel: a tick box and a volume slider for each ecobee">

*The pictures show sample room names.*

## What you need

- A Mac with macOS 14 or newer that stays on while music plays. Only Apple silicon has been tried.
- [Homebrew](https://brew.sh) and Apple's command line tools. The installer offers to install the tools if they are missing.
- Spotify Premium.
- ecobees that support AirPlay, on the same network as the Mac. Developed with the Smart Thermostat Premium.
- An iPhone or iPad, once, to turn on AirPlay. A HomePod was not needed.

## Install

```bash
git clone https://github.com/infinite8looper/spotify-ecobee.git
cd spotify-ecobee
./install.sh
```

This installs [librespot](https://github.com/librespot-org/librespot), downloads [cliairplay](https://github.com/music-assistant/airplay-cli), checks its SHA-256, builds the app and puts it in `~/Applications`.

To update, run `git pull && ./install.sh`. To remove the app, run `./install.sh --uninstall`.

## Set up

The setup guide opens the first time and ticks off each step as it is done.

<img src="docs/images/guide.png" width="480" alt="The setup guide with its four steps">

1. **Turn on AirPlay on each ecobee.** In Apple Home on an iPhone or iPad, open the ecobee's settings and turn on AirPlay. It may be listed as "AirPlay Speaker (Beta)".
2. **Allow local network access** if macOS asks. The app needs it to reach the ecobees.
3. **Tick your ecobees.** Click the thermometer icon in the menu bar. Each ecobee has its own volume.
4. **Pick All Ecobees in Spotify.** Play a song, tap the devices icon and choose it. Spotify's volume control changes all of them together.

## Good to know

- Expect a few seconds before music starts, and about two seconds after a pause or skip.
- The ecobees are released after 20 seconds of silence.
- Anyone on your network with Spotify Premium can pick All Ecobees.
- The app stores the ecobees you ticked and their volumes. It does not store your Spotify login.

## If something is wrong

| Problem | Try |
|-|-|
| No ecobees found | Check AirPlay in Apple Home, then **Search again**. Check System Settings > Privacy & Security > Local Network. |
| All Ecobees is not in Spotify | Use the same network as the Mac, not a guest network. If the macOS firewall is on, allow librespot. |
| "In use elsewhere" | Another device took over that ecobee. Untick and tick it to take it back. |
| "Not reachable, retrying" | Hover over the message for the reason. |

## How it works

librespot acts as the Spotify speaker and hands raw audio to the app. The app gives every 10 ms of audio one wall-clock play time and feeds one cliairplay process per ecobee. The ecobees follow a shared clock, so a given moment of the song is due on all of them at the same instant. An ecobee ticked mid-song joins at the current position.

## Develop

```bash
brew install librespot shairport-sync
scripts/fetch-cliairplay.sh
swift test --parallel
```

The streaming tests use real AirPlay receivers that write to files, so they make no sound. To redraw the pictures, run `swift run SpotifyEcobee --render-screenshots docs/images`.

## Licenses and notices

This project's code is under the [MIT License](LICENSE). It runs two separate programs that keep their own licenses: librespot (MIT) and cliairplay (GPL-3.0).

librespot is an unofficial Spotify client and may stop working if Spotify changes its service. Check Spotify's terms before using it. This project is not affiliated with Spotify, ecobee or Apple.
