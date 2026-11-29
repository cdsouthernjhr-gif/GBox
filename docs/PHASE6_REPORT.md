# Phase 6 report: compatibility, regression, release preparation (0.23.0)

Status of every item is from an actual run unless marked PENDING.

## Completed

### Built-in player in its own process
* `PlayerActivity` runs in `com.gamebox.console:player`. Each game starts a new process and the process ends when the game closes.
* **Why:** the CI core matrix ran several cores one after another in one process. LibretroDroid then crashed with a SIGSEGV in `LibretroDroid::step()` on the GL thread, and the whole app ended. Libretro cores keep global native state, which isn't safe to reuse for a second game.
* **Inter-process communication:**
  * the player writes its state to `files/player_status.json`;
  * GAMEBOX reads it;
  * GAMEBOX marks the launch before the player starts, so it never reads the previous game's state;
  * a player that says "starting/running" but whose process is gone is reported as **crashed**;
  * closing uses a broadcast limited to the package (`RECEIVER_NOT_EXPORTED`);
  * a leftover player process (for example one still showing an error) is ended before the next game starts. Otherwise Android started the next game inside it.
* **Result in CI:**
  * the N64 core crashing on an empty image no longer ends GAMEBOX;
  * the matrix continues with the next core;
  * the crash is reported as `crashed`.

### CI core matrix
Run on API 24 and 34 x86_64 emulators with synthetic images. See [EMULATOR_INVENTORY.md](EMULATOR_INVENTORY.md#ci-core-matrix-0230).

| Group | Cores |
|---|---|
| **Required:** fail CI if no frames | FCEUmm, Snes9x, Gambatte, Genesis Plus GX |
| Rendered frames in the latest run, reported only | Stella, ProSystem, DeSmuME |
| Not testable with empty images | mGBA, PCSX ReARMed (they reject the image), Mupen64Plus-Next (crashes on it) |
| Not in the matrix | PPSSPP, FBNeo |

### Migration tests
* **Schema:** each published schema, v1 (0.1.0) to v8 (0.22.0), upgraded to v9 matches the v9 schema exactly.
* **New: data:** each of v1…v8 is upgraded to v9 with a game, a file, a favourite and a play session in it. All rows survive, and `PRAGMA integrity_check` returns `ok` and `foreign_key_check` returns nothing.
* **Existing:**
  * v5 → v6 profile and uuid assignment;
  * the pre-upgrade copy (`gamebox.before-v<N>.sqlite`);
  * failure injection: a failed upgrade changes nothing.

### Test totals (commit of this report)
* `flutter analyze`: no issues.
* `flutter test`: 266 tests passed.
* CI `build`: debug and release APKs for arm64-v8a, armeabi-v7a and x86_64, plus checks for 16 KB alignment, core build IDs and R8 mapping.
* CI `device-tests` on API 24 and 34:
  * integration tests;
  * HOME/BACK launcher checks;
  * a release build (R8) starting the player through adb.

## Not completed / PENDING

* **Real hardware pass** (UPGRADE_PLAN Phase 6 item 3): one ARM64 phone, one ARM TV box, one controller. Use the checklist in [TESTING_GUIDE.md](TESTING_GUIDE.md#10-device-checklist). Until it is reported, the next release stays a **pre-release** and ARM devices, controllers, TV remotes and USB/SD stay untested.
* Real games on any core. CI uses empty images only.
* External emulator launches on a device.

## Known issues

* Stella (Atari 2600) did not render frames within 20 s in one of three API 24 runs. The cause is not known, so it is not required in CI.
* Starting a game is slightly slower: a new process, and the player engine is loaded again each time.
* Native crash details are still only in the Android log. The crash report shows the player's last log lines where Android allows an app to read its own log.

## Rollback

Installing 0.22.0 over 0.23.0 works without data changes: 0.23.0 has no schema change (still v9). See [INSTALLATION_GUIDE.md](INSTALLATION_GUIDE.md) for older versions.
