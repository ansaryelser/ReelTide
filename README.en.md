<p align="center">
  <img src="docs/images/reeltide.png" width="76" alt="ReelTide icon">
</p>
<h1 align="center">ReelTide 映潮</h1>
<p align="center">A Flutter video player for Windows. Search across subscriptions, resume episodes and watch live TV.</p>
<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong> · <a href="https://github.com/ansaryelser/ReelTide/releases/latest">Download for Windows x64</a> · <a href="CONTRIBUTING.en.md">Contribute</a> · <a href="LICENSE">MIT</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/night.png">
  <img src="docs/images/home.png" alt="ReelTide home with a featured series and a row of posters">
</picture>

> This page shows the `main` development build. The published v0.2.2 release predates the new interface and features below. To try them, sign in to GitHub, open the latest successful main run in [Windows CI](https://github.com/ansaryelser/ReelTide/actions/workflows/windows.yml?query=branch%3Amain) and download the portable build under **Artifacts**.

## Get started

1. Extract all of `ReelTide-Windows-x64.zip` and launch `ReelTide.exe`. Follow the first-run prompt to download and verify the playback components (about 14 MB).
2. The UI is in Simplified Chinese. Add a trusted TVBox JSON URL or local file under **设置 → 配置源** (Settings → Sources). The [sample configuration](assets/public-sources.json) contacts third-party sites on first use. You can disable or remove it.
3. Press `Ctrl + K` to search one site, a group or all sites. Local suggestions support pinyin and initials. During playback, press `L` for the side panel or `F` for full screen.

## In development

- **On demand**　Browse episodes across sources. On interruption, the player can reconnect and look for the same episode elsewhere. Lock a stream, skip intros and credits, play the next episode, sync subtitles or load timed comments.
- **Live TV**　Import M3U or grouped TXT playlists. View schedules, check streams and switch channels in the player. Catch-up requires provider support.
- **Sources**　Connect XML or JSON feeds, declarative rules, remote services and authorized personal libraries. Run staged checks and export anonymized results. Subscriptions cannot launch plugin code.

[Controls and usage](docs/usage.md#english) · [Source examples](docs/sources.md) · [Optional companion](docs/devices.md#english) · [Offline setup](docs/third-party.md)

## Screenshots

| Library and rankings | Cross-source search |
| :---: | :---: |
| [![Browse titles by channel and score](docs/images/library.png)](docs/images/library.png) | [![Filter grouped results](docs/images/search.png)](docs/images/search.png) |
| **Episodes and resume** | **Built-in player** |
| [![Choose an episode and stream](docs/images/detail.png)](docs/images/detail.png) | [![Playback with the episode panel](docs/images/player.png)](docs/images/player.png) |
| **Live channels and schedules** | **Source diagnostics** |
| [![Channel groups and response times](docs/images/live.png)](docs/images/live.png) | [![Inspect and retry individual stages](docs/images/audit.png)](docs/images/audit.png) |

These Windows screenshots use fictional titles, original artwork and a local demo video. ReelTide hosts no media. Only access, save or cast content you are authorized to use.

## Data and development

The default `data/tvbox.json` file contains history and subscriptions and may include plain-text credentials. Back it up before upgrades and keep it private. AI summaries and online subtitle or comment matching send relevant metadata on request.

Install [Flutter for Windows](https://docs.flutter.dev/platform-integration/windows/setup) and the Visual Studio **Desktop development with C++** workload. Tested with Flutter 3.41.7.

```powershell
flutter pub get
flutter run -d windows
```

[![Windows CI](https://github.com/ansaryelser/ReelTide/actions/workflows/windows.yml/badge.svg?branch=main)](https://github.com/ansaryelser/ReelTide/actions/workflows/windows.yml) · [Build and test](docs/development.md) · [Release process](docs/releasing.md) · [Third-party components](docs/third-party.md)

## Credits and license

ReelTide is an independently maintained Flutter rewrite of [hgtuj5688/tvbox-desktop](https://github.com/hgtuj5688/tvbox-desktop). It retains the original copyright notice and sample configuration. The project source is available under the [MIT License](LICENSE).
