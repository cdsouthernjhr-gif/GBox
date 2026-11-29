# GAMEBOX 1.0 — Phase 2 and 3 report (0.19.0, 0.20.0)

## Phase 2 (0.19.0)

| Item | Status | Verification |
|---|---|---|
| Neo Geo + Arcade with FinalBurn Neo (romsets played as archives; BIOS sets skipped by the scan; one BIOS folder) | Done | Unit tests (detection, scan, player files, launch plan); widget test (missing BIOS → found next to the game → starts); CI packaging, checksums, alignment, build IDs |
| Atari 2600 / 7800 / Lynx (Stella, ProSystem, Handy) | Done | Unit tests; CI packaging checks |
| Missing-BIOS warning before launch (neogeo.zip, lynxboot.img) with *Play anyway* | Done | Widget test |
| Console availability (Built-in / Needs an emulator app / Not playable yet) | Done | Rendered in widget tests |
| SHA-256 for ROM files | **Done in 0.24.0** (schema v10): stored with SHA-1/CRC32 when a file is verified; duplicates still use SHA-1 | `rom_library_service_test` |
| BIOS hash verification | **Done in 0.24.0**: SETTINGS → Storage → BIOS → *Check files* compares SHA-1 with libretro's System.dat for 13 files that have one standard dump. Files that differ per console (NDS firmware, Dreamcast flash, arcade ZIP sets) and SAF folders are not checked | `library_location_test` |
| Metadata adapters (screenshots, title screens, refresh) | **Done in 0.24.0**: *Download cover* also saves the libretro-thumbnails snap and title screen; running it again refreshes them. ScreenScraper is still not integrated | widget test *Download cover* |
| Upgrade test from the real 0.17.0 APK on the CI emulator | **Not done**: CI device tests use debug builds signed with the debug key, which can't update a release-signed install | — |

Known issue found and fixed: the on-device test still expected 16 consoles, so CI failed on 0.19.0 until the test compared with the catalogue (no app change).

## Phase 3 (0.20.0)

| Item | Status | Verification |
|---|---|---|
| 10 save-state slots in the built-in player, `.bak` before overwrite, `.json` record (core, GAMEBOX version, profile, time, SHA-256), checks before loading | Done | Kotlin compiles in CI; **not run on a device** (CI device test only checks frames) |
| Backup SHA-256 (schema v7), verified restore, free-space check, confirmation | Done | Unit test (damaged backup and too little space restore nothing; intact backup restores); migration tests v1–v6 → v7 |
| Emulator per game (Play with… → Always use for this game; game page shows it, with undo) | Done | Widget test (used for that game only, reset to console default) |
| Built-in cores in EMULATORS | Done | Widget test |
| Save records with core version in the database for every emulator | **Partly**: built-in player states carry their record in `.json`; external emulators' saves have no core version (emulators don't expose it) | — |
| Export/import to USB/SD | Existing (ZIP export to GAMEBOX/Exports, import with safety backup); no new USB/SD picker | — |

## Not claimed

* None of the new cores (FinalBurn Neo, Stella, ProSystem, Handy) has run on a device or in CI.
* Save slots and per-game emulators are untested on hardware.

## Phase 4 (0.21.0)

| Item | Status | Verification |
|---|---|---|
| Players: create, edit (name, avatar, theme), select, remove (not the first; save files untouched) | Done | Unit tests (isolation of favourites, history and controller setups; removal keeps other players' data; names); widget test (add, refuse duplicate, switch) |
| Controller setups per player (schema v8 `controller_profiles.profile_id`; existing → Player 1); per-console setups (already in the repository) | Done | Unit test; migration tests v1–v7 → v8 |
| Local multiplayer: player slots → built-in player ports (`ports` extra) | Done | Unit test of the launch extras; **not run with real controllers** |
| Split screen | Not applicable: no bundled core offers it | — |
| Netplay | Not available (LibretroDroid has no netplay API), as approved (D7) | — |
| Per-player play statistics on game cards (play count, last played) | **Done in 0.24.0**: cards, HOME rows and game details use the active player's history; game details also show the total of all players | `profiles_test` |

## Phase 5 (0.22.0)

| Item | Status | Verification |
|---|---|---|
| Performance presets Low / Balanced / High (built-in player; option names from the cores' `libretro_core_options.h`; user options win) | Done | Kotlin compiles in CI; extras unit-tested; **effect not measured on a device** |
| Seven themes (neutral names), per-player theme, card sizes, Reduce effects (animations + sounds off) | Done | Widget tests (theme setting, layouts) |
| Navigation sound | Existing (click on focus when Sounds is on) | — |
| Background music | **Not done**: no licensed music to ship | — |
| Local achievements (10 milestones from the player's own stats; goals; schema v9) | Done | Unit tests (unlock once, per player, goals); widget test (screen, add goal); migration tests v1–v8 → v9 |
| FPS / rendering resolution display | **FPS done in 0.24.0** (Settings → Built-in player → Show frame rate: frames drawn per second, counted from LibretroDroid's per-frame event). Rendering resolution is not shown (not exposed by LibretroDroid) | PENDING on device |
