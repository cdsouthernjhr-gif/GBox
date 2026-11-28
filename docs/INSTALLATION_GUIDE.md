# Installation guide

1. Download the APK that matches the device from the **GitHub release** (Releases → the latest version), and check it against `SHA256SUMS.txt`:
   * `app-arm64-v8a-release.apk` for 64-bit Android (SETTINGS → Device information shows `arm64-v8a` under ABIs);
   * `app-armeabi-v7a-release.apk` for 32-bit Android (very common on budget boxes, even with 64-bit CPUs);
   * `app-x86_64-release.apk` for x86_64 (PC emulators; no PSP).
   CI artifacts (**gamebox-apks**) also include `app-debug.apk` (universal, larger, slower, debug key: can't update a release install).
2. Copy it to the box (USB drive, or `adb install <file>.apk`) and install it with a file manager. Allow "install unknown apps" for that file manager.
3. Open **GAMEBOX** from the app list or the TV apps row.
4. Press **Set up GAMEBOX** on HOME and follow the steps: allow "All files access" (Android 11+) so games live in `Internal storage/ROMs/<system>`, where RetroArch can read them; *Find ROMs on this device* to collect games you already have; install RetroArch cores and open RetroArch, where the "GAMEBOX - <console>" playlists list your games.
5. To make it the console home screen: **Settings → Default HOME app → Set as default**. Android shows its own chooser or Home settings.
6. To undo: **Settings → Default HOME app → Change**, or Android Settings → Apps → Default apps → Home app. You can always reach Android Settings from GAMEBOX (Settings or ANDROID APPS). No root, firmware change or device-owner mode is used.

Note: some Google TV builds ignore third-party HOME apps. GAMEBOX then works as a normal app (see KNOWN_LIMITATIONS).

## Updating

Install the new APK over the old one; the signing key is the same for all releases, so the library, saves and settings stay. On the first start after an update that changes the database, GAMEBOX:
1. keeps a copy of the old database (`gamebox.before-v<N>.sqlite`, next to it in the app's files);
2. upgrades it in one transaction and checks it (row counts, foreign keys, integrity);
3. if a check fails, leaves the database as it was and says so on the start screen.

ROMs, BIOS files and save files on storage are never changed by an update.

## Going back to an earlier version (rollback)

Opening a database upgraded by a newer GAMEBOX in an older version is **not supported and not tested**. Android also refuses to install an older version over a newer one. The safe way back:
1. In the current version, back up:
   * SETTINGS → System → **Back up library**;
   * SETTINGS → Storage → **Back up all saves** (save files are copied to `GAMEBOX/Backups`).
   **Where backups go:**
   * **Since 0.23.0**, when the library is in *Internal storage* (all-files access), they go to `Internal storage/GAMEBOX/Backups`, which survives uninstalling.
   * **Otherwise**, and for backups made by earlier versions, they are in the app folder (`Android/data/com.gamebox.console/files/GAMEBOX/Backups`), which Android deletes on uninstall. Copy that folder elsewhere first. On Android 11+ use a PC (USB, or `adb pull /sdcard/Android/data/com.gamebox.console/files/GAMEBOX/Backups`).
2. Copy the copy GAMEBOX kept before the last upgrade, `gamebox.before-v<N>.sqlite`, if you need the state from before it. *Restore library…* lists these copies.
3. Uninstall GAMEBOX, install the older APK from the releases page, then use SETTINGS → System → **Restore library…** with a backup made by that older version (or the `before-v<N>` copy matching it).

Games in `ROMs/` and saves under `GAMEBOX/` are files on storage. Uninstalling doesn't remove them when the library location is *Internal storage* or a picked folder. It **does** remove them when the location is the app folder (`Android/data/com.gamebox.console`), so move them first (SETTINGS → Storage).

Every release stays on the GitHub releases page; older APKs are never overwritten.
