# Tabara: Last Hearth

An offline Android settlement-defense game built in **Godot 4.6.3**. Build a
settlement in a wooded valley, gather supplies, and defend the main hall. Defeat
the **final Warlord arriving at 15:00** to unlock endless survival.

![Crown age at the Hearthvale pass](docs/screenshots/settlement-crown.webp)

## Settlement economy on main

Every new settlement starts in **Wood** with **450 wood, 320 stone and 360 gold**.
Tap **Hall → Age** and use the arrows to
compare any building with its next-age painting. The same panel shows new
research, its rank limit and the price to advance. Stone, Iron, Steel,
Keep, Castle, Citadel and Crown each bring new paintings for buildings, walls
and Workshop projects. Each age adds 10% of the Wood-age value to building
health, Hall and tower damage, and wood, stone and Marketplace income at
the same upgrade level. A wounded building keeps its health percentage.
The Hall's **Building** tab upgrades its health and weapon. [See the Marketplace and Hall panels](docs/screenshots/market-age.webp).

In Wood, the Workshop offers **Arrowheads** for arrow damage and **Round shot**
for cannon damage. Stone adds arrow range and cannon blast radius. Iron adds
faster firing and reloading. Later ages raise the maximum research rank. Each
weapon's three project rows show their exact effects together. Arrowheads also
shows the damage it adds to Rain of Arrows. [Workshop screenshot](docs/screenshots/workshop-projects.webp).

A single timber track leads from the settlement road to the log landing at
the northern forest edge. The quarry works a limestone bank east of the Hall,
away from the western approach. Tap a producer's catalogue card after building
to see the next output and purchase its local upgrade. [Compare the two workyard positions](docs/screenshots/aligned-workyards.webp).

| Wood-age output per game second | Level 1 | Level 2 | Level 3 | Level 4 |
| --- | ---: | ---: | ---: | ---: |
| Woodcutter | 5 | 7 | 8.5 | 10 |
| Stonemason | 6.25 | 8.75 | 10.625 | 12.5 |

Each further level adds 8% to the previous level's output. Existing single-site
settlements get the new yields at their paid levels. Established saves keep
their foundations. A destroyed yard can be rebuilt at level one.

## Play on Android

Download the signed Android APK from the [latest Tabara release on GitHub](https://github.com/Mirne/Tabara/releases/latest).
On Samsung, open the APK from **My Files → Downloads**. Choose **Update**
when installing over an earlier version to keep your settlement.

The public release is v0.13.2. The v0.14.0 Playtest uses the launcher name
**Tabara Playtest** and keeps a separate settlement. Updating an existing
v0.13.2 installation requires its original signing key.

ARM64 and x86-64, Android 7.0/API 24 or later, OpenGL ES 3.0. The S23 Ultra is
supported. This is a development-signed sideload build. No accounts, purchases,
advertising, analytics, or runtime network connection are required.

1. Start Hearthvale Basin. Enemies spawn immediately at the western entrance;
   the main hall fires automatically when they reach its range.
2. Build producers on their matching sites. Resources are scenery and cannot be
   clicked. Producers and the hall supply materials; kills award gold.
3. Establish a wall line covered by arrow and cannon towers. Every fifth wave is
   a great horde. Attackers route around impassable terrain and destroy buildings
   blocking them. Red cells reject construction and block passage.
4. Use Rain of Arrows against clustered enemies; preview and confirm its circle.
   Upgrade producers at their own panels. The Marketplace earns passive gold
   and offers 60 wood or 60 stone for 90 gold per purchase.
   Advance the Hall to open new tower research. The Workshop also upgrades walls and Regeneration.
5. Defeat the final Warlord arriving at 15:00, then continue until the hall falls.

| Building | Role |
| --- | --- |
| Main hall | Age advancement, automatic arrows and starting income |
| Woodcutter | Timber income from the northern working forest |
| Stonemason | Stone income from the limestone yard |
| Arrow tower | Rapid single-target damage |
| Wall | Single-cell, joined draggable fortifications |
| Cannon tower | Slower area damage |
| Marketplace | Passive gold, local income upgrades and wood or stone purchases |
| Workshop | Tower research, wall upgrades and automatic Regeneration |

Drag to pan, pinch to zoom, and tap the minimap to travel. **Hall** returns to the
headquarters. Speed cycles **1× → 2× → 5× → 10×**. Android Back cancels placement
or toggles pause. Desktop: drag or WASD/arrows pan, wheel zooms, **1–7** select
construction, **U** opens the Workshop, **R** opens Regeneration, **F** finds the hall,
**Space** pauses, and **Esc** goes back.

The game saves every ten real seconds, on pause, when backgrounded and when
returning to the menu. After foregrounding, tap Resume. Save format 13 loads
frontier versions 2–12. Existing tower purchases keep their effects when
the new research tracks appear. Older saved settlements also retain their
foundations, producer levels, Regeneration purchases and earned endless
victories. Starting a new settlement replaces the active one after confirmation.
Details of earlier formats are in [save migration](docs/gameplay/upgrades.md).

## Development

Read the [owner's instructions](docs/gameplay/NOTES.md) and the affected
[building and NPC specifications](docs/gameplay/INDEX.md) before editing.
Work directly on **main**. Keep the latest tested APK and checksum in `builds/`
and signing keys outside Git. Previous versions and their verification records
are linked from [release history](docs/HISTORY.md).

Open `project.godot` in Godot 4.6.3 and press F5. For Android, install matching
export templates, SDK build-tools 36.0.0 and OpenJDK 17 or 21. Configure Android
SDK and Java paths in Godot's Editor Settings.

```sh
godot --headless --editor --single-threaded-scene --path . --import --quit
mkdir -p builds
godot --headless --path . --export-release Android builds/tabara-frontier-v0.14.0-unpacked.apk
python3 tools/package_android.py builds/tabara-frontier-v0.14.0-unpacked.apk builds/tabara-frontier-v0.14.0.apk --sdk "$ANDROID_HOME"
```

Set the Godot Android release keystore environment variables before exporting.
The signer passed to `tools/package_android.py` must match the installed game's
certificate for an update to retain a settlement. Set `--keystore` and supply
`TABARA_KEY_ALIAS` and `TABARA_KEY_PASSWORD` for a non-default development key.
The tool compresses texture containers, verifies all uncompressed payloads,
aligns the APK and signs it. Keep certificate credentials outside Git.

Use an isolated `XDG_DATA_HOME`: tests write test settlements.

```sh
python3 tools/verify.py --ui
godot --headless --path . --script res://tests/balance.gd -- --seeds=3
godot --path . --max-fps 30 --script res://tests/soak.gd -- --seconds=300
godot --path . --max-fps 30 --script res://tests/stress.gd -- --seconds=65
```

Balance and soak use a normal-cost player bot. Stress explicitly grants resources
and creates 512 structures plus 1,000 high-health enemies; it is not a balance
claim. Soak records confirmed active time and excludes long stalls.

`tests/android_smoke.py` installs the actual APK on a disposable emulator and
checks touch placement, green tiles, filtered walls, instant upgrades, Regeneration, minibosses, pause,
Back, saves, restart, panning and app switching. Configure `ANDROID_ADB`,
`ANDROID_SERIAL`, `ANDROID_ADB_PORT`, `ANDROID_APK`, `ANDROID_REPORT_NAME` and
`ANDROID_COMMAND_TIMEOUT` and `ANDROID_TAP_DELAY` as needed. Slower software
emulators can use an eight-second tap delay. It clears only this game's data on that
emulator. For a release template, use a disposable rooted AOSP emulator with
`adb root` and `ANDROID_TEST_ROOT=1` so the harness can verify the app's saved
state.

`tests/android_patch_update.py` starts a fresh game in the public v0.13.2 APK.
It buys both yards, a Workshop, Stone age, Arrowheads and a woodcutter upgrade
at their regular prices. With a v0.14.0 APK signed by the original key it can
install that update over the game and check the save,
camera, stockpiles, positions, paid levels and in-game income after cold launch.
It then builds both revised workyards in a fresh mission, buys their first
upgrades and measures the materials actually credited per game second. The older
`tests/android_upgrade.py` covers the v0.12-to-v0.13.0 migration and all seven
age advancements with a controlled budget. Both upgrade checks preserve any
settlement already on the disposable emulator.

The Android GitHub workflow defaults to a fresh Playtest build on Android 16
at 1544×720. The signed-update option checks the original certificate and the
APK checksum before running the in-place update test. Other options include
API 24, 35 and 36, the full fresh-install smoke test and a system Back check. See the
[verification record](docs/QA.md), [game design](docs/DESIGN.md) and
[art credits](docs/ASSETS.md).
