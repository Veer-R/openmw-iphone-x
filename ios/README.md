# OpenMW for iOS and iPadOS (unofficial port)

This branch (`openmw-ios`) ports OpenMW 0.53 (in development) to iPad and iPhone. It renders with desktop OpenGL
through Mesa's Zink driver on MoltenVK (Vulkan on Metal) and uses SDL2's UIKit backend, so the engine runs largely
unchanged.

This is an unofficial port: it is not supported by the OpenMW team, so please don't ask about it on the OpenMW
forums. The app contains no game data: you need your own copy of Morrowind for the PC. OpenMW is licensed under the
GPLv3 (see [LICENSE](../LICENSE)); the dependencies come with their own licenses, whose notices the app carries in its
`licenses` folder (see [licenses/README.txt](licenses/README.txt)).

## Requirements

- A Mac with Apple silicon and Xcode 27.1 with the iOS 27 platform installed (Xcode > Settings > Components).
  Tested on macOS 27 (M2 Pro) with Python 3.14; other Xcode versions are untested.
- [Homebrew](https://brew.sh) with the host tools the build uses:

  ```
  brew install cmake ninja meson xcodegen pkgconf python bison
  ```
- Network access for the first build (it downloads about 0.8 GB of pinned dependency sources) and about 10 GB of
  disk space.
- A device with iOS or iPadOS 16.3 or later (this fork; upstream needs 18.0). Aimed at the iPhone X, not tested on it yet. The app is made for the iPad; on the iPhone it runs in landscape only and
  the user interface is not adapted to the small screen.
- For device builds: an Apple Developer team. The app uses the Increased Memory Limit capability; a free Personal
  Team is untested.

## Building

```
git clone --branch openmw-ios https://github.com/joedemo42/OpenMW.git
cd OpenMW
./build-ios.sh build
```

`build` builds a debug app for the iOS Simulator. The first run builds all dependencies from source (MoltenVK, Mesa,
SDL2, OpenSceneGraph, Boost, ICU, FFmpeg, OpenAL Soft and more) into `ios-deps/` and takes about 20 minutes on an
M2 Pro; the first device build adds about 10 minutes for the device libraries. Later builds are incremental. The
app does not run in the Simulator, though (see Known limitations): to play, build for a device.

### Device builds

Device builds are signed with your own team and bundle ID. Copy `ios/build.config.sample` to `ios/build.config`
(git-ignored) and fill in at least:

```
TEAM_ID=<your Apple Developer Team ID>
BUNDLE_ID=<a bundle ID of your own, e.g. com.example.openmw>
```

The same file can set the home-screen name (`APP_NAME`) and the app icon (`APP_ICON`). Then, with the device
connected:

```
./build-ios.sh build device --release
./build-ios.sh install --release --device "<device name or UDID>"
```

`--release` builds an optimized app; without it you get a debug build. `./build-ios.sh ipa --release` packages the
current device build as an IPA in `DerivedData/ipa/`. `./build-ios.sh --help` lists all commands; the dependencies
can also be built on their own with `./build-ios.sh deps build all`. The dependency versions are pinned in
`ios-deps/recipes/`, the patches applied to them are described in
[ios-deps/patches/README.md](../ios-deps/patches/README.md).

## Game data

1. Install the app and launch it. After a one-time notice that this is an unofficial port, the setup assistant opens
   and creates the folders `Config` and `Data` in the app's documents: Files app > On My iPad > OpenMW (or the
   `APP_NAME` you chose), or in Finder on a Mac: the device > Files.
2. Put the Morrowind folder of your PC installation (the one with `Data Files` and `Morrowind.ini`) somewhere the
   Files app reaches: on the iPad, in iCloud Drive, on a USB drive or a network share. On the Game Data page, tap
   Copy from Files… and choose that folder or its `Data Files` folder: the assistant copies the contents of
   `Data Files` into `Data` and `Morrowind.ini` into `Config` (Choose Morrowind.ini… if the folder has none). A copy
   that was cancelled or interrupted continues where it stopped when you copy the folder again; files only in `Data`
   (mods) stay.
   In builds with the Steam download (`STEAM_DOWNLOAD=yes` in `ios/build.config`; off by default, and not for
   builds distributed through Apple): tap Download from Steam… and sign in with the Steam account that owns Morrowind: account name and password
   (then the Steam Guard code or the approval in the Steam app), or Show QR Code and scan it with the Steam app.
   Choose English, German or French and tap Download: the assistant downloads Steam's `Data Files` into `Data` and
   `Morrowind.ini` into `Config` (about 1.1 GB; German and French come on top of the base files). It continues for a
   while when you leave the app (on iOS 26 and later as a system task with its progress); stopped or interrupted,
   Resume Download continues where it stopped. The password goes only to Steam; the app keeps Steam's sign-in token
   in the keychain until you tap Sign Out, and logs to `Logs/steam.log` without account names or tokens. The Steam
   client is [Playport](https://github.com/playportdev/playport) (GPLv3 or later).
   Or copy them yourself: the contents of `Data Files` into `Data` (keep the folder structure: `Morrowind.esm`,
   `Morrowind.bsa`, `Meshes/`, `Textures/`, ...) and `Morrowind.ini` into `Config` or, along with the game files,
   into `Data` (the app moves it to `Config`); Check Again after a copy from the Finder.
3. Once the Game Data page shows Morrowind.ini and Morrowind, Tribunal and Bloodmoon as found, choose the language of
   your game and tap Play: the assistant imports `Morrowind.ini` (content files, archives, game settings) into
   `Config/openmw.cfg` and starts the game. Game files the ini names that are not in `Data` are listed first.

Settings > Apps > OpenMW > "Set Up Game Data at Next Launch" opens the assistant again, e.g. to change the language
or to import the ini again: the import updates `Config/openmw.cfg` like OpenMW's wizard (your own `data=` lines stay,
the content files are those of the ini).

If a Morrowind, Tribunal or Bloodmoon file that `Config/openmw.cfg` names is missing at launch (e.g. `Data` was
renamed), the setup assistant opens again. Other missing game files (mods) are listed in `missing.log` in the app's
documents, with where each one is expected, e.g. `./Data/MyMod.esp`; it is removed again at the next launch.

Settings > Apps > OpenMW > "Log contents of Datafiles to file" writes a list of everything in the app's documents
(`./Data/Morrowind.esm` and the size in bytes, sorted) to `Datafiles-<date>.log` there, the next time the app starts
or you switch back to it; the switch then turns itself off. Useful to check a copy of the game data or to attach to
a bug report.

The app's documents also hold `Saves/`, `Screenshots/`, `Logs/openmw.log` (attach it to bug reports) and
`Config/settings.cfg`. There is no launcher on iOS:
add mods with `data=` and `content=` lines in `Config/openmw.cfg` (paths relative to `Config/`, e.g.
`data="../Mods/MyMod"`).

For development, `./build-ios.sh documents zip` packs a `Data/` folder in the repository root into
`DerivedData/ipa/Documents.zip`, and `./build-ios.sh documents install` copies it into the installed app. Keep that
folder out of git, e.g. with a `/Data/` line in `.git/info/exclude`.

## Controls and iOS options

- Keyboard with mouse or trackpad, game controllers, or on-screen touch controls when nothing is connected (both
  sticks, D-pad, face buttons, shoulders, triggers, L3/R3, View/Menu). The touch controls are
  [Melo-Controller](https://github.com/stossy11/Melo-Controller) by Stossy11 (GPLv3), with this port's changes in
  `ios-deps/patches/melo-controller/`. Settings > Apps > OpenMW > "Button Labels" chooses Xbox (default),
  PlayStation or Nintendo labels; the game's button hints match. In the game, dragging outside the controls looks
  around and a tap does what "Taps outside the controls" says: nothing (default), attack or interact; menus take taps
  as clicks.
  While the game menu is open, the pencil button (top left) opens the layout editor: move, resize or hide buttons and
  sticks, make a button toggle, import or export a layout. Layouts are saved in `Config/Controller/`.
  Menus switch to the controller layout automatically.
- Options > Video has iOS-specific settings: Render Scale (50 to 200 % of the display resolution), MetalFX Upscaling
  and MetalFX Sharpening, Frame Rate Limit (60 fps by default) and the Metal Performance HUD.

## Known limitations

- Rendering is limited to OpenGL 2.1 (compatibility profile) and GLSL 1.20, which is what Zink offers on MoltenVK.
  Mesa stays on 25.1, because newer Zink versions need a Vulkan feature MoltenVK lacks.
- Each frame is copied into a Metal layer for display, which adds one frame of latency.
- The app builds for the iOS Simulator but exits a few seconds after launch there: the Simulator's GPU lacks features
  MoltenVK needs. Use a device.
- No launcher, editor (OpenMW-CS) or command-line tools. The setup assistant covers the installation wizard's import of
  an existing installation, not the installation from the retail CD.
- LuaJIT runs as an interpreter only (iOS does not allow code generation at runtime).
- Only English game data was tested; the Polish (Windows-1250) and Russian (Windows-1251) encodings are untested.

## Binary releases

An IPA you pass on to others must come with its source code (GPLv3). FFmpeg, OpenAL Soft and parts of OpenSceneGraph
are licensed under the LGPL, Melo-Controller under the GPLv3 and Playport under the GPLv3 or later; their source is
not in this repository, so the release must also say where it is.

1. Commit and tag the state you release and build it from a checkout without local changes (`git status --short`
   prints nothing), so the revision in the main menu is the tagged commit:

   ```
   ./build-ios.sh build device --release
   ./build-ios.sh ipa --release --unsigned
   ```

   The unsigned IPA (`DerivedData/ipa/OpenMW-unsigned.ipa`) is for others to sign with their own team. A signed one
   contains your provisioning profile (team, certificate name, registered device IDs) and installs only on those
   devices. Your `BUNDLE_ID` and `APP_NAME` stay in the IPA's Info.plist.
2. Publish the IPA, name the tag as the release's source and link the source archives of FFmpeg, OpenAL Soft,
   OpenSceneGraph, Melo-Controller and Playport: their pinned download URLs are in `ios-deps/recipes/`, the archives
   the build used in `ios-deps/source/`. Give each link the archive's SHA-256, so anyone can check it is the source
   the app was built from. The build scripts fetch the other dependencies from the pinned URLs in `ios-deps/recipes/`
   as well.

With the source and these scripts, anyone can rebuild the app with modified versions of these libraries; installing
it needs their own signing. The app carries the license notices of OpenMW and its libraries in its `licenses` folder.
The App Store and TestFlight are not covered here: Apple's terms are widely considered incompatible with the GPL.

## Repository layout

- `build-ios.sh`: entry point for all commands.
- `ios/`: the app host (`project.yml` for xcodegen, `OpenMW/` with Info.plist, entitlements, icon, the setup assistant
  (`SetupAssistant.swift`, its Steam download in `Steam.swift` and `SteamPage.swift`) and its Settings switch,
  `licenses/` with the index of the app's license notices),
  `build.sh` (app build, install, run, IPA) and `perf.sh` (profiling on a device).
- `ios-deps/`: `build-deps.sh` builds the dependencies as xcframeworks from the recipes in `recipes/` and the patches
  in `patches/`.
- iOS code in the engine: `apps/openmw/ios/` (first launch, platform integration, MetalFX) and
  `components/files/iospath.*` (paths).
