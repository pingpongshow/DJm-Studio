# DJm Studio

A DJ app for the Mac. Mix by hand on two or four decks, let the AI suggest what comes next, or switch on **Autopilot** and let it DJ a whole set while you steer.

DJm Studio was **Marquee DJ**, part of [Marquee](https://github.com/pingpongshow/marquee), the self-hosted media server, until Marquee 1.16.1. It's now a project of its own, and it no longer needs Marquee: it mixes music in folders on your Mac, a Marquee server's music library, or both.

## Features

- **Decks:** two or four, with beat-sync, key lock and key shifting, hot cues, loops and rolls, slip mode, beat jumps, and scratching.
- **Stems:** each track split into vocals, melody, bass and drums on the Mac's graphics chip, with each stem muted, looped or put through its own effects.
- **Effects and mixer:** beat-synced echo, reverb, flanger, phaser, gate and more, an X/Y pad, a three-band mixer with filters, and a sampler for your own samples.
- **Autopilot and Assist:** suggestions for what mixes next, or a whole set DJed to a goal you pick or describe in words. Transitions land on phrases and use bass swaps, stem blends, mashups, echo outs and drop swaps that cut on the one. You can hear the next transition in your headphones before it happens.
- **Your music, analysed:** tempo, beat grid, key, energy, sections, vocals and mix points, worked out on the Mac for music in folders, or by a Marquee server for its library.
- **Track prep, sets and recording:** fix beat grids and name cues, save and edit sets with each transition's moves, see a set's energy and keys, and record mixes with a tracklist.
- **Controllers:** ready-made mappings for 37 DJ controllers from Pioneer, Numark, Hercules, Denon DJ, Reloop, Roland, Behringer, Korg and Allen & Heath, and MIDI learn for any control.
- **Playing out:** a full-screen performance layout, four-channel audio interfaces for headphone cueing, and playing on when the server drops out.

The [guide](GUIDE.md) explains all of it.

## Requirements

- A Mac with **macOS 15** or later. Stems are fastest on Apple silicon.
- Music in MP3, AAC or ALAC (M4A), FLAC, WAV or AIFF.
- **Optional:** a [Marquee](https://github.com/pingpongshow/marquee) server, to mix its music library. An admin turns on its DJ app in **Settings → Music → DJ app**.
- **Optional:** requests in words without a Marquee server need Apple Intelligence (macOS 26).

## Install

Download `DJm-Studio-<version>.dmg` from the [releases page](https://github.com/pingpongshow/DJm-Studio/releases), open it and drag **DJm Studio** to Applications.

It's signed but not notarised by Apple, so the first time you open it, macOS says it can't check it. Open **System Settings → Privacy & Security**, scroll down to the message about DJm Studio, click **Open Anyway** and confirm.

When it opens, sign in to your Marquee server, or choose **Use Music on This Mac** and add your music folders.

### Coming from Marquee DJ

DJm Studio replaces Marquee DJ (`Marquee-DJ-<version>.dmg` in Marquee's releases up to 1.16.1). It's the same app with the same bundle identifier (`app.marquee.DJ`), so your sign-in, library, sets, cues, stems, samples, MIDI mappings and settings carry over. Recordings move from **Music → Marquee DJ Recordings** to **Music → DJm Studio Recordings** the first time you record. Once DJm Studio is working, you can delete Marquee DJ from Applications.

Marquee's server side of the DJ app (the DJ analysis, people's cues and loops, and the `/dj` API) stays in Marquee.

## Building from source

You need Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
git clone --recurse-submodules https://github.com/pingpongshow/DJm-Studio.git
cd DJm-Studio
xcodegen generate
open DJmStudio.xcodeproj
```

Set your team, then run the **DJmStudio** scheme. The project file is generated from `project.yml`, so edit that rather than the project.

**Stems model:** the app bundles Demucs (htdemucs) converted to Core ML, which isn't in the repository. Make it once with `scripts/make-stems-model.py` (its first lines say which Python packages it needs); it's written to `Models/`. Without it the app builds and runs, with stems unavailable.

**Tests:** the audio engine has its own tests.

```sh
xcodebuild -project DJmStudio.xcodeproj -scheme DJEngine -destination 'platform=macOS' test CODE_SIGNING_ALLOWED=NO
```

**A release:** `scripts/make-dmg.sh <version>` archives a universal app, signs it with a Developer ID certificate and makes `DJm-Studio-<version>.dmg` in `build/release`. Set the version in `project.yml` (`MARKETING_VERSION`) first.

### Marquee's shared code

To talk to a Marquee server, DJm Studio uses Marquee's shared Swift package, MarqueeKit: signing in, finding the server on the network, and the API client generated from Marquee's API definition. It comes from Marquee itself, as the git submodule `Marquee/`, pinned to a Marquee commit.

When Marquee's API changes, move the pin to a newer Marquee commit:

```sh
git submodule update --remote Marquee
git add Marquee
```

Then build, test and commit. If you cloned without `--recurse-submodules`, run `git submodule update --init` first.

## Repository layout

| Path | Contents |
|---|---|
| `App/` | The app: SwiftUI interface, library, Autopilot, stems, sets, MIDI, recording |
| `Engine/` | The audio engine (`DJEngine`): decks, time-stretching, mixer, effects, transitions, analysis, stem separation |
| `EngineTests/` | The engine's tests |
| `scripts/` | The release DMG, the stems model and the app icon |
| `Marquee/` | Marquee, as a submodule, for MarqueeKit |
| `GUIDE.md` | The user guide |

## Licence

DJm Studio is free software under the [GNU Affero General Public License v3.0](LICENSE). See [NOTICE](NOTICE). The stems model is Demucs by Meta, under the MIT licence; it and other third-party work are listed in [App/ThirdPartyLicences.txt](App/ThirdPartyLicences.txt).
