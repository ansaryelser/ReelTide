<p align="center">
  <img src="docs/images/reeltide.png" width="76" alt="ReelTide icon">
</p>
<h1 align="center">ReelTide 映潮</h1>
<p align="center">A Flutter video player for Windows. Search across subscriptions, resume episodes and watch live TV.</p>
<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong> · <a href="https://github.com/ansaryelser/ReelTide/releases/latest">Download for Windows x64</a> · <a href="CONTRIBUTING.en.md">Contribute</a> · <a href="LICENSE">MIT</a>
</p>

![ReelTide home screen with two shelves of films and series](docs/images/home.png)

## Get started

1. Extract the entire `ReelTide-Windows-x64.zip` archive into a writable folder and run `ReelTide.exe`. On first launch, follow the prompt to download and verify the playback components (about 14 MB).
2. The interface is in Simplified Chinese. Open **设置 → 配置源** (Settings → Sources) to add a trusted TVBox JSON URL or local file. The [sample configuration](assets/public-sources.json) loads automatically and contacts third-party sites. You can disable or remove it.
3. Press `Ctrl + K` to search. Open a grouped result to choose a provider, stream or episode. During playback, press Space to pause or `F` for full screen.

ReelTide supports MacCMS JSON and XML feeds, basic CSS rules, and M3U and TXT live playlists. It does not run Android scraper JARs or complex website scripts.

## Screenshots

| Cross-source search | Episode selection and resume |
| :---: | :---: |
| [![Grouped search results](docs/images/search.png)](docs/images/search.png) | [![Switch providers, streams and episodes](docs/images/detail.png)](docs/images/detail.png) |
| **Built-in player** | **Live channels and stream checks** |
| [![Playback controls and speed selector](docs/images/player.png)](docs/images/player.png) | [![Channel groups, favorites and connectivity checks](docs/images/live.png)](docs/images/live.png) |

These Windows screenshots use fictional titles, original artwork and a local demo video. ReelTide hosts no media. Third-party content and availability may change. Only access content you are authorized to use.

## Data and development

Subscriptions, favorites and progress are stored in `data/tvbox.json` by default. The optional AI feature sends the title and synopsis only when requested. It stores the API key in plain text on your device. Back up this file before upgrading and keep it private.

Install [Flutter for Windows](https://docs.flutter.dev/platform-integration/windows/setup) and the Visual Studio **Desktop development with C++** workload. Tested with Flutter 3.41.7.

```powershell
flutter pub get
flutter run -d windows
```

[![Windows CI](https://github.com/ansaryelser/ReelTide/actions/workflows/windows.yml/badge.svg?branch=main)](https://github.com/ansaryelser/ReelTide/actions/workflows/windows.yml) · [Build and test](docs/development.md) · [Release process](docs/releasing.md) · [Third-party components](docs/third-party.md)

## Credits and license

ReelTide is an independently maintained Flutter rewrite of [hgtuj5688/tvbox-desktop](https://github.com/hgtuj5688/tvbox-desktop). It retains the original copyright notice and sample configuration. The project source is available under the [MIT License](LICENSE).
