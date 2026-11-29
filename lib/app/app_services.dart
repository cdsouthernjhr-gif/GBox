import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../core/database/app_database.dart';
import '../core/errors/app_logger.dart';
import '../core/device/device_intelligence_service.dart';
import '../core/services/platform_gateway.dart';
import '../core/services/system_services.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/controller_profile_repository.dart';
import '../features/emulator_manager/player_files.dart';
import '../core/constants/console_catalog.dart' show customConsoles;
import '../core/constants/custom_console.dart';
import '../core/rom/console_detector.dart';
import '../integrations/emulator_adapters/launcher_registry.dart' show setCustomEmulators;
import '../features/game_scraper/cover_art_service.dart';
import '../features/profiles/profile_service.dart';
import '../features/achievements/achievement_service.dart';
import '../features/emulator_manager/retroarch_playlist_service.dart';
import '../features/rom_manager/rom_search_service.dart';
import '../features/storage_manager/roms_migration_service.dart';
import '../features/storage_manager/library_location_service.dart';
import '../features/controller_manager/controller_config_service.dart';
import '../core/online/download_engine.dart';
import '../features/download_manager/download_service.dart';
import '../features/compatibility/compatibility_service.dart';
import '../features/emulator_manager/launch_service.dart';
import '../features/performance/benchmark_service.dart';
import '../features/save_manager/save_service.dart';
import '../features/source_manager/source_service.dart';
import '../features/rom_manager/rom_library_service.dart';

/// Dependency container. Built once at startup and exposed to widgets via
/// [AppScope]. Tests construct it with a fake [PlatformGateway] and an
/// in-memory database.
class AppServices {
  AppServices({
    required this.gateway,
    required this.db,
    Future<List<String>> Function()? appRoots,
    Future<String> Function()? artworkDir,
    DownloadEngine? downloadEngine,
    CoverFetcher? coverFetch,
  })  : settings = SettingsRepository(db),
        device = DeviceIntelligenceService(gateway, db) {
    connectivity = ConnectivityService(gateway);
    controllers = ControllerService(gateway, db, device);
    storage = StorageService(gateway, db, device);
    emulators = EmulatorDetectionService(gateway, db);
    library = RomLibraryService(
      gateway: gateway,
      db: db,
      settings: settings,
      appRoots: appRoots ?? _defaultAppRoots,
      artworkDir: artworkDir ?? _defaultArtworkDir,
    );
    controllerConfig = ControllerConfigService(
      gateway: gateway,
      repo: ControllerProfileRepository(db),
      settings: settings,
      exportDir: () async {
        final roots = await (appRoots ?? _defaultAppRoots)();
        return roots.isEmpty ? null : '${roots.first}/GAMEBOX/Controllers';
      },
    );
    launcher = LaunchService(
      gateway: gateway,
      db: db,
      emulators: emulators,
      device: device,
      beforeLaunch: () {
        PaintingBinding.instance.imageCache.clear();
        downloads.pauseForGameplay();
      },
    );
    final engine = downloadEngine ?? DownloadEngine(freeSpace: gateway.freeSpace);
    void applyHttpSetting() => engine.userAllowsHttp = settings.state.value.allowHttpDownloads;
    settings.state.addListener(applyHttpSetting);
    applyHttpSetting();
    sources = SourceService(db, engine);
    Future<String> gameboxRoot() async {
      final roots = await (appRoots ?? _defaultAppRoots)();
      if (roots.isEmpty) throw StateError('No storage available');
      return '${roots.first}/GAMEBOX';
    }

    this.gameboxRoot = gameboxRoot;
    // Save backups and exports go to the library location (e.g. Internal
    // storage/GAMEBOX), which survives uninstalling; the app folder otherwise.
    saves = SaveService(gateway: gateway, db: db, settings: settings, gameboxRoot: dataRoot);
    compatibility = CompatibilityService(db, device);
    benchmarks = BenchmarkService(db, device);
    location = LibraryLocationService(
      gateway: gateway,
      settings: settings,
      appRoot: gameboxRoot,
      saves: saves,
      installedEmulators: () => [
        for (final i in emulators.installations.value ?? const <EmulatorInstallation>[])
          if (i.isInstalled) i.emulator.id,
      ],
      appBases: appRoots ?? _defaultAppRoots,
    );
    library.extraLocalRoots = location.localScanRoots;
    launcher
      ..playerFiles = PlayerFiles(
        gateway: gateway,
        // Hidden folder: the library scan skips it.
        cacheDir: () async => '${await gameboxRoot()}/.cache',
        dataBase: () async => await location.localBase() ?? await location.appBase(),
      )
      ..touchControls = ((core) => settings.state.value.touchFor(core).name)
      ..playerShader = ((core) => settings.state.value.shaderFor(core).wire)
      ..performancePreset = (() => settings.state.value.performancePreset.name)
      ..showFps = (() => settings.state.value.showFps)
      ..controllerPorts = (() => {
            for (final e in controllerConfig.players.value.entries)
              if (e.value != null && e.value! >= 1 && e.value! <= 4) e.key: e.value! - 1,
          });
    achievements = AchievementService(db);
    profiles = ProfileService(db: db, settings: settings, onSwitched: () => controllerConfig.reload());
    covers = CoverArtService(
      db: db,
      library: library,
      fetch: coverFetch,
      // Hidden folder: the library scan skips it.
      tempDir: () async => Directory('${await gameboxRoot()}/.cache').create(recursive: true),
    );
    romSearch = RomSearchService(db: db, library: library, location: location);
    migration = RomsMigrationService(db, location);
    playlists = RetroArchPlaylistService(db, location);
    downloads = DownloadService(
      db: db,
      engine: engine,
      library: library,
      settings: settings,
      connectivity: connectivity.status,
      downloadsDir: () async {
        final roots = await (appRoots ?? _defaultAppRoots)();
        if (roots.isEmpty) throw StateError('No storage available for downloads');
        return '${roots.first}/GAMEBOX/Downloads';
      },
      location: location,
      onImported: refreshPlaylistsSoon,
    );
  }

  /// App-specific external directories on every mounted volume (internal,
  /// SD, USB). Readable and writable without any storage permission.
  static Future<List<String>> _defaultAppRoots() async =>
      [for (final d in await getExternalStorageDirectories() ?? <Directory>[]) d.path];

  static Future<String> _defaultArtworkDir() async {
    final dir = Directory('${(await getApplicationSupportDirectory()).path}/artwork');
    await dir.create(recursive: true);
    return dir.path;
  }

  final PlatformGateway gateway;
  final AppDatabase db;
  final SettingsRepository settings;
  final DeviceIntelligenceService device;
  late final ConnectivityService connectivity;
  late final ControllerService controllers;
  late final StorageService storage;
  late final EmulatorDetectionService emulators;
  late final RomLibraryService library;

  /// Box art downloads (libretro-thumbnails).
  late final CoverArtService covers;

  /// Local player profiles.
  late final ProfileService profiles;

  /// Local achievements of the active player.
  late final AchievementService achievements;
  late final LaunchService launcher;
  late final ControllerConfigService controllerConfig;
  late final SourceService sources;
  late final DownloadService downloads;
  late final SaveService saves;
  late final CompatibilityService compatibility;
  late final BenchmarkService benchmarks;

  /// Where games (ROMs/) and GAMEBOX data live.
  late final LibraryLocationService location;
  late final RomSearchService romSearch;
  late final RomsMigrationService migration;
  late final RetroArchPlaylistService playlists;
  Timer? _playlistDebounce;

  /// Rewrites the RetroArch playlists shortly after the library changed.
  void refreshPlaylistsSoon() {
    _playlistDebounce?.cancel();
    _playlistDebounce = Timer(const Duration(seconds: 2), () async {
      try {
        await playlists.writeAll();
      } catch (e, st) {
        AppLogger.instance.error('RetroArch playlists failed', e, st);
      }
    });
  }

  void _onScanProgress() {
    if (!library.progress.value.running && library.progress.value.finishedAt != null) {
      refreshPlaylistsSoon();
      unawaited(achievements.evaluate().then((_) {}, onError: (Object e) => AppLogger.instance.warn('$e')));
    }
  }

  /// `<primary app folder>/GAMEBOX`.
  late final Future<String> Function() gameboxRoot;

  /// GAMEBOX's data folder at the library location (`<base>/GAMEBOX`) when
  /// GAMEBOX can write there directly, else [gameboxRoot]. Backups go here,
  /// so they survive uninstalling.
  Future<String> dataRoot() async {
    try {
      final base = await location.localBase();
      if (base != null) return '$base/GAMEBOX';
    } catch (_) {}
    return gameboxRoot();
  }
  AppLifecycleListener? _lifecycle;
  Timer? _autoScanDebounce;

  /// Settings load first (theme), then the cached hardware profile; slower
  /// scans continue in the background so the launcher appears quickly.
  Future<void> initialize() async {
    // Returning from an emulator ends the play session.
    _lifecycle = AppLifecycleListener(onResume: () {
      // Back from a game: the session ends, then milestones are checked.
      launcher.onReturned().then((_) => achievements.evaluate()).catchError((Object e) {
        AppLogger.instance.warn('Checking achievements failed: $e');
        return const <Achievement>[];
      });
      downloads.resumeAfterGameplay();
      unawaited(_onStorageAccessMaybeChanged());
    });
    await settings.initialize();
    // The active profile first: controller setups and favourites depend on it.
    await profiles.initialize();
    // User-added emulators follow the settings.
    void syncCustom() {
      final list = settings.state.value.customEmulators;
      setCustomEmulators(list);
      // Rows for per-game choices (games reference the emulators table).
      unawaited(db
          .upsertUserEmulators([for (final e in list) (e.id, e.name, e.consoleIds.toList())])
          .catchError((Object e) => AppLogger.instance.warn('Registering added emulators failed: $e')));
    }
    syncCustom();
    settings.state.addListener(syncCustom);
    // So do the systems the user added: registered in the database (games
    // reference it), recognised by the scan, and given a ROMs/ folder.
    String? lastConsoles;
    Future<void> syncConsoles() async {
      final list = settings.state.value.customConsoles;
      final key = CustomConsole.encodeList(list);
      if (key == lastConsoles) return;
      // Folders are made when a system is added, not on every start.
      final added = lastConsoles != null && list.isNotEmpty;
      lastConsoles = key;
      customConsoles
        ..clear()
        ..addAll([for (final c in list) c.toDefinition()]);
      library.detector = ConsoleDetector();
      try {
        await db.upsertConsoles(customConsoles);
        if (added) await location.ensureStructure();
      } catch (e, st) {
        AppLogger.instance.error('Registering added systems failed', e, st);
      }
    }

    await syncConsoles();
    settings.state.addListener(() => unawaited(syncConsoles()));
    await device.initialize(rescan: false);
    await controllerConfig.initialize();
    // After a crash of the built-in player (which ends the app), report it.
    unawaited(launcher.checkPlayerCrash());
    // Background work; failures are logged and never block the UI.
    () async {
      await Future.wait([
        connectivity.initialize(),
        controllers.initialize(),
        storage.initialize(),
        emulators.detect(),
      ]);
      if (settings.state.value.rescanOnStartup || device.state.value.profile == null) {
        await device.scan();
      }
      // Recreate any missing folders of the layout (e.g. deleted by the user,
      // or new folders added by an update), and register save folders of
      // newly installed emulators when a public folder is used.
      try {
        await location.refreshAccess();
        await location.ensureStructure();
        if (location.isPublic) await location.registerSaveFolders();
      } catch (e, st) {
        AppLogger.instance.error('Preparing the GAMEBOX folders failed', e, st);
      }
      await downloads.initialize();
      if (settings.state.value.autoScan) await library.scanAll();
      library.progress.addListener(_onScanProgress);
      // Storage connected/removed: recheck files and rescan (debounced).
      storage.volumes.addListener(_onVolumesChanged);
    }();
  }

  /// Returning from Android's "All files access" screen: when access was
  /// just granted, create ROMs/ and the GAMEBOX folders and scan them.
  Future<void> _onStorageAccessMaybeChanged() async {
    final before = location.access.value.granted;
    final now = (await location.refreshAccess()).granted;
    if (now && !before) {
      try {
        await location.ensureStructure();
        await location.registerSaveFolders();
        await library.scanAll();
      } catch (e, st) {
        AppLogger.instance.error('Preparing ROMs folders failed', e, st);
      }
    }
  }

  void _onVolumesChanged() {
    if (!settings.state.value.autoScan) return;
    _autoScanDebounce?.cancel();
    _autoScanDebounce = Timer(const Duration(seconds: 3), () async {
      await library.refreshMissing();
      await library.scanAll();
    });
  }

  void dispose() {
    _autoScanDebounce?.cancel();
    _playlistDebounce?.cancel();
    library.progress.removeListener(_onScanProgress);
    _lifecycle?.dispose();
    storage.volumes.removeListener(_onVolumesChanged);
    controllerConfig.dispose();
    downloads.dispose();
    settings.dispose();
    connectivity.dispose();
    controllers.dispose();
    storage.dispose();
  }
}

class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.services, required super.child});
  final AppServices services;

  static AppServices of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope missing');
    return scope!.services;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) => services != oldWidget.services;
}
