import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Size;

import '../../core/constants/custom_console.dart';
import '../../core/database/app_database.dart';
import '../../integrations/emulator_adapters/custom_emulator.dart';

/// Themes. Ids are stored in the settings: never rename them (labels can
/// change). The console-inspired ones have neutral names on purpose.
enum AppThemeId {
  modernRetro,
  neonBlue,
  purpleGalaxy,
  retroArcade,
  retroGrey,
  classicRed,
  blue16bit,
  darkGaming,
  minimal,
  wallpaper,
}

extension AppThemeIdLabel on AppThemeId {
  String get label => switch (this) {
        AppThemeId.modernRetro => 'Modern Retro',
        AppThemeId.neonBlue => 'Neon Blue',
        AppThemeId.purpleGalaxy => 'Purple Galaxy',
        AppThemeId.retroGrey => 'Retro Grey',
        AppThemeId.classicRed => 'Classic Red',
        AppThemeId.blue16bit => '16-bit Blue',
        AppThemeId.darkGaming => 'Dark Gaming',
        AppThemeId.retroArcade => 'Classic Arcade',
        AppThemeId.minimal => 'Minimal Dark',
        AppThemeId.wallpaper => 'Custom Wallpaper',
      };
}

enum LowMemoryMode { auto, on, off }

enum GameSort { title, recentlyPlayed, recentlyAdded }

/// Immutable snapshot of user settings, persisted in the `app_settings` table.
class SettingsState {
  const SettingsState({
    this.theme = AppThemeId.modernRetro,
    this.wallpaperPreset = 0,
    this.animations = true,
    this.sounds = false,
    this.rescanOnStartup = true,
    this.lowMemoryMode = LowMemoryMode.auto,
    this.imageCacheMb = 48,
    this.gameSort = GameSort.title,
    this.defaultConsoleId,
    this.romFolders = const [],
    this.autoScan = true,
    this.stickNavigation = true,
    this.pauseDownloadsWhilePlaying = true,
    this.autoImportDownloads = true,
    this.downloadMaxGb = 8,
    this.allowHttpDownloads = false,
    this.libraryLocation,
    this.setupCompleted = false,
    this.rowOrder = RowOrder.mostGames,
    this.playerTouch = PlayerTouch.auto,
    this.saveFolders = const [],
    this.accentColor,
    this.wallpaperImagePath,
    this.playerCores = const {},
    this.customEmulators = const [],
    this.customConsoles = const [],
    this.activeProfileId,
    this.performancePreset = PerformancePreset.balanced,
    this.cardSize = CardSize.small,
    this.showFps = false,
  });

  /// Built-in player: show the frame rate in a corner while playing.
  final bool showFps;

  /// Size of the game cards on HOME (Phase 5).
  final CardSize cardSize;

  /// Built-in player performance preset (Phase 5).
  final PerformancePreset performancePreset;

  /// The player profile chosen last (Phase 4).
  final String? activeProfileId;

  /// Systems the user added (not in GAMEBOX's list).
  final List<CustomConsole> customConsoles;

  /// Emulators the user added (EMULATORS → Add emulator).
  final List<CustomEmulator> customEmulators;

  /// Built-in player settings per core: `player.core.<core>.<name>` → value.
  final Map<String, String> playerCores;

  /// Display filter of [core]'s games (see [PlayerShader]).
  PlayerShader shaderFor(String core) =>
      PlayerShader.values.asNameMap()[playerCores[SettingsKeys.playerCore(core, 'shader')]] ?? PlayerShader.standard;

  /// On-screen controls for [core]: its own choice, else the general one.
  PlayerTouch touchFor(String core) =>
      PlayerTouch.values.asNameMap()[playerCores[SettingsKeys.playerCore(core, 'touch')]] ?? playerTouch;

  /// Whether [core] has its own on-screen controls choice.
  bool hasOwnTouch(String core) => playerCores.containsKey(SettingsKeys.playerCore(core, 'touch'));

  /// Registered emulator save folders.
  final List<SaveFolder> saveFolders;

  /// Custom accent colour (ARGB) or null for the theme default.
  final int? accentColor;

  /// Cached custom wallpaper image (Custom Wallpaper theme).
  final String? wallpaperImagePath;

  /// Downloads must not interfere with gameplay (spec Part 13).
  final bool pauseDownloadsWhilePlaying;

  /// Import finished downloads whose console is known.
  final bool autoImportDownloads;

  /// Largest single download allowed.
  final int downloadMaxGb;

  /// Accept plain http:// sources and downloads (unencrypted).
  final bool allowHttpDownloads;

  /// SAF tree URI of a user-chosen public GAMEBOX folder, or null for the
  /// app-specific folder (`Android/data/com.gamebox.console/files/GAMEBOX`).
  final String? libraryLocation;

  /// The setup wizard was finished (or skipped) once.
  final bool setupCompleted;


  /// Order of the systems on HOME.
  final RowOrder rowOrder;

  /// On-screen controls of the built-in player.
  final PlayerTouch playerTouch;

  /// Left stick / hat navigates the launcher using each controller's dead zone.
  final bool stickNavigation;

  /// Rescan game folders at startup and when storage is connected.
  final bool autoScan;

  final AppThemeId theme;
  final int wallpaperPreset;
  final bool animations;
  final bool sounds;
  final bool rescanOnStartup;
  final LowMemoryMode lowMemoryMode;
  final int imageCacheMb;
  final GameSort gameSort;
  final String? defaultConsoleId;

  /// Storage Access Framework tree URIs registered as ROM folders.
  final List<String> romFolders;

  static T _enum<T extends Enum>(List<T> values, String? name, T fallback) =>
      values.firstWhere((v) => v.name == name, orElse: () => fallback);

  factory SettingsState.fromMap(Map<String, String> m) {
    const d = SettingsState();
    List<String> folders = const [];
    try {
      final raw = m[SettingsKeys.romFolders];
      if (raw != null) folders = (jsonDecode(raw) as List).cast<String>();
    } catch (_) {}
    return SettingsState(
      theme: _enum(AppThemeId.values, m[SettingsKeys.theme], d.theme),
      wallpaperPreset:
          int.tryParse(m[SettingsKeys.wallpaperPreset] ?? '') ?? d.wallpaperPreset,
      animations: (m[SettingsKeys.animations] ?? '${d.animations}') == 'true',
      sounds: (m[SettingsKeys.sounds] ?? '${d.sounds}') == 'true',
      rescanOnStartup:
          (m[SettingsKeys.rescanOnStartup] ?? '${d.rescanOnStartup}') == 'true',
      lowMemoryMode:
          _enum(LowMemoryMode.values, m[SettingsKeys.lowMemoryMode], d.lowMemoryMode),
      imageCacheMb: int.tryParse(m[SettingsKeys.imageCacheMb] ?? '') ?? d.imageCacheMb,
      gameSort: _enum(GameSort.values, m[SettingsKeys.gameSort], d.gameSort),
      defaultConsoleId: (m[SettingsKeys.defaultConsole]?.isEmpty ?? true)
          ? null
          : m[SettingsKeys.defaultConsole],
      romFolders: folders,
      autoScan: (m[SettingsKeys.autoScan] ?? 'true') == 'true',
      stickNavigation: (m[SettingsKeys.stickNavigation] ?? 'true') == 'true',
      pauseDownloadsWhilePlaying: (m[SettingsKeys.pauseDownloadsWhilePlaying] ?? 'true') == 'true',
      autoImportDownloads: (m[SettingsKeys.autoImportDownloads] ?? 'true') == 'true',
      downloadMaxGb: int.tryParse(m[SettingsKeys.downloadMaxGb] ?? '') ?? 8,
      allowHttpDownloads: (m[SettingsKeys.allowHttpDownloads] ?? 'false') == 'true',
      libraryLocation: (m[SettingsKeys.libraryLocation]?.isEmpty ?? true) ? null : m[SettingsKeys.libraryLocation],
      setupCompleted: (m[SettingsKeys.setupCompleted] ?? 'false') == 'true',
      rowOrder: RowOrder.values.asNameMap()[m[SettingsKeys.rowOrder]] ?? RowOrder.mostGames,
      playerTouch: PlayerTouch.values.asNameMap()[m[SettingsKeys.playerTouch]] ?? PlayerTouch.auto,
      saveFolders: SaveFolder.decodeList(m[SettingsKeys.saveFolders]),
      accentColor: int.tryParse(m[SettingsKeys.accentColor] ?? ''),
      wallpaperImagePath: (m[SettingsKeys.wallpaperImage]?.isEmpty ?? true) ? null : m[SettingsKeys.wallpaperImage],
      customEmulators: CustomEmulator.decodeList(m[SettingsKeys.customEmulators]),
      customConsoles: CustomConsole.decodeList(m[SettingsKeys.customConsoles]),
      activeProfileId: (m[SettingsKeys.activeProfile]?.isEmpty ?? true) ? null : m[SettingsKeys.activeProfile],
      cardSize: CardSize.values.asNameMap()[m[SettingsKeys.cardSize]] ?? CardSize.small,
      showFps: (m[SettingsKeys.showFps] ?? 'false') == 'true',
      performancePreset:
          PerformancePreset.values.asNameMap()[m[SettingsKeys.performancePreset]] ?? PerformancePreset.balanced,
      playerCores: {
        for (final e in m.entries)
          if (e.key.startsWith(SettingsKeys.playerCorePrefix) && e.value.isNotEmpty) e.key: e.value,
      },
    );
  }
}

class SaveFolder {
  const SaveFolder(this.uri, this.emulatorId);
  final String uri;
  final String? emulatorId;

  Map<String, Object?> toJson() => {'uri': uri, 'emulator': emulatorId};

  static List<SaveFolder> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [
        for (final e in jsonDecode(raw) as List)
          SaveFolder((e as Map)['uri'] as String, e['emulator'] as String?),
      ];
    } catch (_) {
      return const [];
    }
  }

  static String encodeList(List<SaveFolder> list) => jsonEncode([for (final f in list) f.toJson()]);
}

abstract final class SettingsKeys {
  static const theme = 'general.theme';
  static const wallpaperPreset = 'general.wallpaper_preset';
  static const animations = 'general.animations';
  static const sounds = 'general.sounds';
  static const rescanOnStartup = 'startup.rescan_hardware';
  static const lowMemoryMode = 'performance.low_memory_mode';
  static const imageCacheMb = 'performance.image_cache_mb';
  static const gameSort = 'gaming.sort';
  static const defaultConsole = 'gaming.default_console';
  static const romFolders = 'storage.rom_folders';
  static const autoScan = 'gaming.auto_scan';
  static const stickNavigation = 'controller.stick_navigation';
  static const pauseDownloadsWhilePlaying = 'downloads.pause_while_playing';
  static const autoImportDownloads = 'downloads.auto_import';
  static const downloadMaxGb = 'downloads.max_size_gb';
  static const allowHttpDownloads = 'downloads.allow_http';
  static const libraryLocation = 'storage.library_location';
  static const setupCompleted = 'setup.completed';
  static const rowOrder = 'launcher.row_order';
  static const playerTouch = 'player.touch_controls';
  static const saveFolders = 'saves.folders';
  static const accentColor = 'theme.accent_color';
  static const wallpaperImage = 'theme.wallpaper_image';
  static const playerCorePrefix = 'player.core.';
  static const customEmulators = 'emulators.custom';
  static const customConsoles = 'consoles.custom';
  static const activeProfile = 'profiles.active';
  static const performancePreset = 'performance.preset';
  static const cardSize = 'launcher.card_size';
  static const showFps = 'player.show_fps';
  static String playerCore(String core, String name) => '$playerCorePrefix$core.$name';
}

class SettingsRepository {
  SettingsRepository(this._db);
  final AppDatabase _db;

  final ValueNotifier<SettingsState> state = ValueNotifier(const SettingsState());
  StreamSubscription<Map<String, String>>? _sub;

  Future<void> initialize() async {
    final completer = Completer<void>();
    _sub = _db.watchSettings().listen((m) {
      state.value = SettingsState.fromMap(m);
      if (!completer.isCompleted) completer.complete();
    });
    await completer.future;
  }

  Future<void> set(String key, Object value) => _db.setSetting(key, '$value');

  /// Saves the user-added emulators (one per app).
  Future<void> setCustomEmulators(List<CustomEmulator> list) =>
      _db.setSetting(SettingsKeys.customEmulators, CustomEmulator.encodeList(list));

  /// Saves the systems the user added.
  Future<void> setCustomConsoles(List<CustomConsole> list) =>
      _db.setSetting(SettingsKeys.customConsoles, CustomConsole.encodeList(list));

  Future<void> setRomFolders(List<String> uris) =>
      _db.setSetting(SettingsKeys.romFolders, jsonEncode(uris));

  void dispose() => _sub?.cancel();
}

enum RowOrder { mostGames, recentlyPlayed, alphabetical }

/// Built-in player on-screen controls: automatic (phones without a
/// controller), always, never.
enum PlayerTouch { auto, on, off }

/// HOME game card sizes (cover ratio 3:4). Small is the 0.14 default.
enum CardSize {
  small('Small (more games per row)', Size(84, 112)),
  medium('Medium', Size(104, 139)),
  large('Large (easier to read from afar)', Size(124, 165));

  const CardSize(this.label, this.size);
  final String label;
  final Size size;
}

/// Built-in player performance preset. Balanced keeps the emulators'
/// defaults; Low lowers N64/PSP/NDS rendering resolution and lets PS1 skip
/// frames; High raises the resolution. Options changed in game win.
enum PerformancePreset {
  low('Low (older or slower devices)'),
  balanced('Balanced (the emulators\' defaults)'),
  high('High (fast devices, sharper 3D)');

  const PerformancePreset(this.label);
  final String label;
}

/// Built-in player display filter (LibretroDroid shaders). [wire] is the
/// value sent to the player.
enum PlayerShader {
  standard('default', 'Standard'),
  sharp('sharp', 'Sharp pixels'),
  crt('crt', 'CRT TV (scanlines)'),
  lcd('lcd', 'LCD (handheld screen)'),
  smooth('smooth', 'Smooth (upscaled edges)');

  const PlayerShader(this.wire, this.label);
  final String wire;
  final String label;
}

