import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamebox/features/game_library/library_screens.dart' show GameCard;
import 'package:gamebox/features/emulator_manager/launch_service.dart' show LaunchOutcome;
import 'package:gamebox/features/rom_manager/rom_search_service.dart';
import 'package:gamebox/features/setup/rom_search_screen.dart';
import 'package:gamebox/core/rom/scan_planner.dart';
import 'package:gamebox/features/source_manager/find_online_screen.dart';
import 'package:gamebox/features/game_scraper/cover_art_service.dart';
import 'package:gamebox/features/game_library/game_detail_screen.dart';
import 'package:gamebox/features/launcher/launcher_shell.dart';
import 'package:gamebox/features/profiles/profiles_screen.dart';
import 'package:gamebox/features/achievements/achievements_screen.dart';
import 'package:gamebox/integrations/emulator_adapters/custom_emulator.dart';
import 'package:gamebox/features/settings/settings_screen.dart';
import 'player_covers_test.dart' show ps2Iso;
import 'package:gamebox/app/app_services.dart';
import 'package:gamebox/app/gamebox_app.dart';
import 'package:gamebox/core/online/download_engine.dart';
import 'package:drift/drift.dart' show Value;
import 'package:gamebox/core/services/platform_gateway.dart';
import 'package:gamebox/core/database/app_database.dart';
import 'package:gamebox/data/repositories/settings_repository.dart';
import 'package:gamebox/features/compatibility/device_report_screen.dart';

import 'rom_logic_test.dart' show gbaRom, nesRom;

import 'support/fakes.dart';

/// Pumps frames while letting real async database work complete.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  }
  await tester.pump(const Duration(milliseconds: 100));
}

/// Awaits [work] while pumping the widget tree. Use it for work that
/// writes tables HOME watches (play history, artwork): awaiting it inside
/// runAsync alone deadlocks Drift's stream re-queries in the fake-async zone.
Future<T> whilePumping<T>(WidgetTester tester, Future<T> work) async {
  T? out;
  Object? error;
  var done = false;
  work.then<void>((v) {
    out = v;
    done = true;
  }, onError: (Object e) {
    error = e;
    done = true;
  });
  for (var i = 0; !done && i < 1000; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  if (error != null) throw error!;
  expect(done, isTrue, reason: 'the work finished');
  await tester.pump();
  return out as T;
}

void main() {
  late FakeGateway gateway;
  late AppServices services;

  Future<void> boot(WidgetTester tester,
      {Map<String, dynamic>? scan,
      void Function(String appRoot)? prepare,
      void Function(FakeGateway)? configure,
      DownloadEngine? engine,
      CoverFetcher? coverFetch,
      Size physicalSize = const Size(1920, 1080),
      double pixelRatio = 2}) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    // 1920x1080 at xhdpi = 960x540 logical, a typical Android TV layout size.
    tester.view.physicalSize = physicalSize;
    tester.view.devicePixelRatio = pixelRatio;
    addTearDown(tester.view.reset);

    gateway = FakeGateway(scan: scan);
    configure?.call(gateway);
    final temp = Directory.systemTemp.createTempSync('gamebox_widget');
    addTearDown(() => temp.deleteSync(recursive: true));
    prepare?.call('${temp.path}/ext0');
    services = AppServices(
      gateway: gateway,
      db: AppDatabase(NativeDatabase.memory()),
      appRoots: () async => ['${temp.path}/ext0'],
      artworkDir: () async => '${temp.path}/artwork',
      downloadEngine: engine,
      coverFetch: coverFetch,
    );
    await tester.runAsync(() async {
      await services.initialize();
      // Let background detection + first scan finish.
      for (var i = 0;
          i < 100 && (services.device.state.value.profile == null || services.library.progress.value.finishedAt == null);
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpWidget(GameboxApp(services: services));
    await settle(tester);
  }

  Future<void> shutdown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // Flush Drift's stream-cleanup timers (fake time) before closing.
    await tester.pump(const Duration(seconds: 1));
    services.dispose();
    var closed = false;
    services.db.close().whenComplete(() => closed = true);
    for (var i = 0; i < 50 && !closed; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(closed, isTrue, reason: 'database closed cleanly');
  }

  /// Pumps until [done] (real file I/O of the built-in player's preparation
  /// only advances in runAsync windows).
  Future<void> settleUntil(WidgetTester tester, bool Function() done, {int max = 30}) async {
    for (var i = 0; i < max && !done(); i++) {
      await settle(tester);
    }
  }

  /// Opens a menu section (focus on its menu entry).
  Future<void> go(WidgetTester tester, LauncherSection section) async {
    tester.state<LauncherShellState>(find.byType(LauncherShell)).select(section, focusNav: true);
    await settle(tester);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester);
  }

  testWidgets('launcher shows all navigation sections and offline status', (tester) async {
    await boot(tester);
    await go(tester, LauncherSection.home); // the menu has focus: full labels
    for (final label in ['HOME', 'GAMES', 'ADD GAMES', 'EMULATORS', 'SETTINGS', 'ANDROID APPS']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    expect(LauncherSection.values, hasLength(6));
    expect(find.text('Offline'), findsWidgets);
    expect(gateway.scanCount, 1);
    await shutdown(tester);
  });

  testWidgets('D-pad down moves through the menu and switches sections', (tester) async {
    await boot(tester);
    await go(tester, LauncherSection.home);
    await press(tester, LogicalKeyboardKey.arrowDown); // GAMES
    expect(find.text('No games in your library yet'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown); // ADD GAMES
    expect(find.text('Add games'), findsOneWidget);
    expect(find.text('Find ROMs on this device'), findsOneWidget);
    await shutdown(tester);
  });

  testWidgets('BACK never closes the launcher and returns to HOME', (tester) async {
    await boot(tester);
    await go(tester, LauncherSection.home);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    // Simulate Android's system BACK (flutter/navigation popRoute).
    var appExited = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
        (call) async {
      if (call.method == 'SystemNavigator.pop') appExited = true;
      return null;
    });
    final message = const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute'));
    await tester.binding.defaultBinaryMessenger
        .handlePlatformMessage('flutter/navigation', message, (_) {});
    await settle(tester);
    expect(appExited, isFalse, reason: 'the launcher never closes on BACK');
    expect(find.text('No games yet'), findsOneWidget, reason: 'back on HOME');
    await shutdown(tester);
  });

  testWidgets('emulator screen reflects detected installs', (tester) async {
    await boot(tester);
    await go(tester, LauncherSection.emulators);
    expect(find.text('Emulators'), findsOneWidget);
    expect(find.text('BUILT INTO GAMEBOX'), findsOneWidget);
    expect(find.text('FCEUmm'), findsOneWidget, reason: 'built-in cores listed first');
    await tester.scrollUntilVisible(find.textContaining('Installed 1.17.1'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.textContaining('Installed 1.17.1'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Not installed'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('Not installed'), findsWidgets);
    await shutdown(tester);
  });

  testWidgets('settings change theme and persist to the database', (tester) async {
    await boot(tester);
    await go(tester, LauncherSection.settings);
    await tester.scrollUntilVisible(find.text('Modern Retro'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('Modern Retro'), findsOneWidget, reason: 'the 1.0 default theme');
    await tester.runAsync(() => services.settings.set(SettingsKeys.theme, AppThemeId.retroArcade.name));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Classic Arcade'), findsOneWidget);
    expect(await tester.runAsync(() => services.db.getSetting(SettingsKeys.theme)), 'retroArcade');
    await shutdown(tester);
  });

  testWidgets('unknown hardware values are shown as UNKNOWN', (tester) async {
    final scan = syntheticNativeScan(renderer: null, cpuInfo: null)..remove('buildId');
    await boot(tester, scan: scan);
    await go(tester, LauncherSection.settings);
    await tester.scrollUntilVisible(find.text('Device information & compatibility report'), 200,
        scrollable: find.byType(Scrollable).last);
    await tester.ensureVisible(find.text('Device information & compatibility report'));
    await settle(tester);
    await tester.tap(find.text('Device information & compatibility report'));
    await settle(tester);
    await settle(tester);
    expect(find.byType(DeviceReportScreen), findsOneWidget);
    expect(find.text('Device compatibility report'), findsOneWidget);
    expect(find.text('UNKNOWN'), findsWidgets);
    await shutdown(tester);
  });

  testWidgets('startup scan fills My Games and search filters it', (tester) async {
    await boot(tester, prepare: (root) {
      for (final (folder, name, bytes) in [
        ('NES', 'Space Quest (USA).nes', nesRom()),
        ('GBA', 'Farm Life.gba', gbaRom()),
      ]) {
        File('$root/GAMEBOX/Games/$folder/$name')
          ..createSync(recursive: true)
          ..writeAsBytesSync(bytes);
      }
    });
    await go(tester, LauncherSection.games);
    // Each card shows the title on the generated cover and in the caption.
    expect(find.text('Space Quest'), findsWidgets);
    expect(find.text('Farm Life'), findsWidgets);
    expect(find.textContaining('2 added'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'farm');
    await settle(tester);
    expect(find.text('Farm Life'), findsWidgets);
    expect(find.text('Space Quest'), findsNothing);
    await shutdown(tester);
  });

  testWidgets('Play on the game page starts the built-in player and records the session', (tester) async {
    await boot(
      tester,
      configure: (g) => g.installed['com.retroarch'] = '1.20.0',
      prepare: (root) => File('$root/GAMEBOX/Games/NES/Space Quest.nes')
        ..createSync(recursive: true)
        ..writeAsBytesSync(nesRom()),
    );
    await go(tester, LauncherSection.games);
    await tester.tap(find.text('Space Quest').last);
    await settle(tester);
    await settle(tester);
    expect(find.text('Play with…'), findsOneWidget);

    await tester.tap(find.text('Play'));
    await settleUntil(tester, () => gateway.launchedSpecs.isNotEmpty);
    await settle(tester);
    // NES plays in the built-in player by default, straight from GAMEBOX's
    // own folder (no copy needed).
    expect(gateway.launchedSpecs, hasLength(1));
    final spec = gateway.launchedSpecs.single;
    expect(spec['package'], 'com.gamebox.console');
    expect(spec['className'], 'com.gamebox.console.player.PlayerActivity');
    final extras = spec['extras'] as Map;
    expect(extras['core'], 'fceumm');
    expect(extras['rom'], endsWith('/GAMEBOX/Games/NES/Space Quest.nes'));
    expect(extras['saves'], endsWith('/GAMEBOX/Saves/GAMEBOX/nes'));
    expect(extras['layout'], 'nes');
    expect(find.textContaining('Starting Space Quest in GAMEBOX Player'), findsOneWidget);
    final game = (await tester.runAsync(() => services.db.select(services.db.games).get()))!.single;
    expect(game.playCount, 1);
    await shutdown(tester);
  });

  testWidgets('mapping wizard: binds pad keys, ignores B→BACK fallback, remote BACK skips', (tester) async {
    await boot(tester);
    await go(tester, LauncherSection.settings);
    await tester.scrollUntilVisible(find.text('Controllers'), 120, scrollable: find.byType(Scrollable).last);
    await settle(tester);
    await tester.tap(find.text('Controllers'));
    await settle(tester);
    await settle(tester);
    expect(find.text('Back'), findsOneWidget, reason: 'opened as its own page');
    await tester.tap(find.text('Map buttons'));
    await settle(tester);
    expect(find.text('A'), findsOneWidget);

    Future<void> padKey(int code) async {
      gateway.raw.add(RawInputEvent(type: 'key', deviceId: 5, keyCode: code, keyName: '$code', isDown: true));
      await tester.pump();
      // Real time must pass: the wizard ignores input for 350 ms after a bind.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 380)));
      await tester.pump();
    }

    Future<void> systemBack() async {
      final message = const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute'));
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage('flutter/navigation', message, (_) {});
      await tester.pump();
    }

    // A ← physical B (97). Android then falls back to BACK immediately:
    gateway.raw.add(const RawInputEvent(type: 'key', deviceId: 5, keyCode: 97, keyName: 'BUTTON_B', isDown: true));
    await tester.pump();
    await systemBack(); // must NOT skip the next step
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 380)));
    await tester.pump();
    expect(find.text('B'), findsOneWidget, reason: 'now asking for B');

    await padKey(96); // B ← physical A
    expect(find.text('X'), findsOneWidget);
    await systemBack(); // remote BACK: skip X
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 380)));
    await tester.pump();
    expect(find.text('Y'), findsOneWidget);
    for (final code in [100, 102, 103, 104, 105, 108, 109, 19, 20, 21, 22, 106, 107]) {
      await padKey(code);
    }
    await settle(tester);
    expect(find.text('Save mapping'), findsOneWidget);
    expect(find.textContaining('not mapped'), findsOneWidget, reason: 'X was skipped');

    await tester.tap(find.text('Save mapping'));
    await settle(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(tester);
    final remaps = gateway.lastInputConfig!['remaps'] as Map;
    expect(remaps['abc123'], {97: 96, 96: 97});
    await shutdown(tester);
  });

  testWidgets('Downloads: completed file can be imported from the queue; Sources view', (tester) async {
    // Network transfers are covered by test/online_services_test.dart (real
    // local server). Here: the UI for a finished download.
    late String file;
    await boot(tester, prepare: (root) {
      file = '$root/GAMEBOX/Downloads/demo.nes';
      File(file)
        ..createSync(recursive: true)
        ..writeAsBytesSync(nesRom());
    });
    await go(tester, LauncherSection.addGames);
    final now = DateTime.now();
    final insert = services.db.into(services.db.downloadQueue).insert(DownloadQueueCompanion.insert(
          name: 'demo.nes',
          url: 'https://example.org/demo.nes',
          destination: File(file).parent.path,
          status: 'completed',
          createdAt: now,
          updatedAt: now,
          filePath: Value(file),
          totalBytes: const Value(16400),
          downloadedBytes: const Value(16400),
        ));
    await settle(tester);
    await insert;
    await settle(tester);
    expect(find.text('COMPLETED'), findsOneWidget);

    await tester.tap(find.text('Import into library'));
    for (var i = 0; i < 4; i++) {
      await settle(tester);
    }
    expect(find.text('IN LIBRARY'), findsOneWidget);

    await tester.tap(find.text('Sources'));
    await settle(tester);
    expect(find.text('No sources'), findsOneWidget);
    await shutdown(tester);
  });

  testWidgets('after returning from a game, GAMEBOX asks how it ran and stores the answer', (tester) async {
    await boot(
      tester,
      configure: (g) => g.installed['com.retroarch'] = '1.20.0',
      prepare: (root) => File('$root/GAMEBOX/Games/NES/Space Quest.nes')
        ..createSync(recursive: true)
        ..writeAsBytesSync(nesRom()),
    );
    await go(tester, LauncherSection.games);
    await tester.tap(find.text('Space Quest').last);
    await settle(tester);
    await settle(tester);
    await tester.tap(find.text('Play'));
    await settleUntil(tester, () => gateway.launchedSpecs.isNotEmpty);
    await settle(tester);
    expect(gateway.launchedSpecs, hasLength(1));

    final back = services.launcher.onReturned(); // user comes back from the game
    await settle(tester);
    await back;
    await settle(tester);
    expect(find.text('How did Space Quest run?'), findsOneWidget);
    await tester.tap(find.text('Good'));
    await settle(tester);
    await settle(tester);
    final results = services.db.select(services.db.compatibilityTestResults).get();
    await settle(tester);
    final rows = await results;
    expect(rows.single.result, 'good');
    expect(rows.single.emulatorId, 'gamebox');
    expect(rows.single.consentToShare, isFalse, reason: 'sharing is opt-in');
    await shutdown(tester);
  });

  testWidgets('performance screen shows live data and honest unavailability', (tester) async {
    await boot(tester);
    await go(tester, LauncherSection.settings);
    await tester.scrollUntilVisible(find.text('Performance & benchmarks'), 200,
        scrollable: find.byType(Scrollable).last);
    // Bring the whole row on screen (scrollUntilVisible can stop at the edge).
    await tester.ensureVisible(find.text('Performance & benchmarks'));
    await settle(tester);
    await tester.tap(find.text('Performance & benchmarks'));
    await settle(tester);
    await settle(tester);
    expect(find.text('Not accessible to apps on Android 8+'), findsOneWidget);
    expect(find.text('52.0 °C'), findsOneWidget);
    expect(find.text('1200 / 1800 MHz'), findsOneWidget);
    await tester.tap(find.text('Back'));
    await settle(tester);
    await shutdown(tester);
  });

  testWidgets('HOME: games first, then the systems with their emulator and number of games', (tester) async {
    await boot(
      tester,
      prepare: (root) {
        for (final (folder, name, bytes) in [
          ('NES', 'Alpha Quest.nes', nesRom()),
          ('NES', 'Beta Run.nes', nesRom()),
          ('GBA', 'Gamma Race.gba', gbaRom()),
          // Saturn: no built-in emulator and none installed.
          ('SATURN', 'Delta.cue', null),
        ]) {
          final f = File('$root/GAMEBOX/Games/$folder/$name')..createSync(recursive: true);
          bytes == null ? f.writeAsStringSync('FILE "Delta.bin" BINARY') : f.writeAsBytesSync(bytes);
        }
      },
    );
    expect(find.byKey(const ValueKey('game-home')), findsOneWidget);
    expect(find.text('ADD GAMES'), findsNothing, reason: 'the menu is icons only');
    expect(find.text('Recently added'), findsOneWidget);
    expect(find.text('My systems'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Recently added')).dy, lessThan(tester.getTopLeft(find.text('My systems')).dy));
    // Systems: most games first, with the number of games and the emulator.
    await settle(tester);
    expect(find.text('2 games'), findsOneWidget);
    expect(find.text('1 game'), findsNWidgets(2));
    expect(find.text('Built-in player'), findsNWidgets(2));
    expect(find.text('Needs an emulator'), findsOneWidget, reason: 'Saturn');
    expect(find.text('Game Boy Advance'), findsWidgets);

    // The first game has focus and fills the panel; right moves to the next.
    Text hero() => tester.widget<Text>(find.byKey(const ValueKey('hero-title')));
    final first = hero().data;
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(hero().data, isNot(first));
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(hero().data, first);

    // Y toggles the favourite: a Favourites row appears.
    await press(tester, LogicalKeyboardKey.gameButtonY);
    await settle(tester);
    expect(find.text('Favourites'), findsOneWidget);

    // A / OK plays straight away.
    await press(tester, LogicalKeyboardKey.enter);
    await settleUntil(tester, () => gateway.launchedSpecs.isNotEmpty || find.textContaining('Get an emulator').evaluate().isNotEmpty);
    await settle(tester);
    if (gateway.launchedSpecs.isEmpty) {
      // The first game was Saturn's: the get-emulator popup.
      await tester.tap(find.text('Close'));
      await settle(tester);
    } else {
      expect(gateway.launchedSpecs.single['className'], 'com.gamebox.console.player.PlayerActivity');
    }

    // Down to the systems; OK on the first system opens its games under GAMES.
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(find.text('ADD GAMES'), findsOneWidget, reason: 'left on the first system opens the menu');
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/navigation', const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')), (_) {});
    await settle(tester);
    expect(find.text('ADD GAMES'), findsNothing, reason: 'BACK returns to the games');

    await tester.ensureVisible(find.text('2 games', skipOffstage: false));
    await settle(tester);
    await tester.tap(find.text('2 games'));
    await settle(tester);
    await settle(tester);
    expect(find.text('Games'), findsOneWidget);
    expect(find.text('Alpha Quest'), findsWidgets);
    expect(find.text('Beta Run'), findsWidgets);
    expect(find.text('Gamma Race'), findsNothing, reason: 'only NES games');
    expect(tester.takeException(), isNull);
    await shutdown(tester);
  });

  testWidgets('Game Home with an empty library offers setup and the ROM search', (tester) async {
    await boot(tester);
    expect(find.text('No games yet'), findsOneWidget);
    expect(find.text('Set up GAMEBOX'), findsOneWidget);
    expect(find.text('Find ROMs on this device'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(find.text('SETTINGS'), findsOneWidget, reason: 'left opens the menu');
    expect(tester.takeException(), isNull);
    await shutdown(tester);
  });

  testWidgets('after a player crash, GAMEBOX shows the details to copy on its next start', (tester) async {
    await boot(
      tester,
      configure: (g) => g.crashReport = {
        'core': 'fceumm',
        'rom': '/storage/emulated/0/ROMs/nes/Hero.nes',
        'frames': 0,
        'message': '',
        'log': 'F libc: Fatal signal 6 (SIGABRT)',
      },
    );
    await settle(tester);
    expect(find.text('The game stopped unexpectedly'), findsOneWidget);
    expect(find.textContaining('Fatal signal 6'), findsOneWidget);
    expect(find.text('Copy details'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await settle(tester);
    expect(find.text('The game stopped unexpectedly'), findsNothing);
    await shutdown(tester);
  });

  testWidgets('ROM search lists games per console with their folder and a summary before copying', (tester) async {
    await boot(tester);
    RomSearchHit hit(String name, String? console, int size) {
      final e = ScannedEntry(uri: '/storage/emulated/0/Download/$name', name: name, dirSegments: const ['Download'], size: size);
      return RomSearchHit(files: [e], primary: e, consoleId: console, candidates: console == null ? ['psp', 'ps2'] : const []);
    }

    services.romSearch.last.value = RomSearchResult(hits: [
      hit('Alpha.nes', 'nes', 40960),
      hit('Beta.nes', 'nes', 40960),
      hit('Gamma.gba', 'gba', 4194304),
      hit('mystery.iso', null, 1048576),
    ], foldersSearched: 12);
    Navigator.of(tester.element(find.byType(Scaffold).first))
        .push(MaterialPageRoute<void>(builder: (_) => const RomSearchScreen()));
    await settle(tester);

    expect(find.text('NES · 2'), findsOneWidget);
    expect(find.textContaining('→ ROMs/nes/'), findsOneWidget);

    // Select all NES games, then summarise.
    await tester.tap(find.text('All').first);
    await settle(tester);
    expect(tester.widget<Text>(find.byKey(const ValueKey('search-selection'))).data, contains('2 game(s)'));
    await tester.tap(find.text('Copy 2 to ROMs…'));
    await settle(tester);
    expect(find.text('Copy 2 game(s) to ROMs?'), findsOneWidget);
    expect(find.text('NES: 2 game(s)'), findsOneWidget);
    expect(find.textContaining('→  ROMs/nes/'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(find.text('Copy 2 game(s) to ROMs?'), findsNothing);

    // "None" for NES clears the selection.
    await tester.tap(find.text('None').first);
    await settle(tester);
    expect(find.byKey(const ValueKey('search-selection')), findsNothing);

    // Further down: the GBA section with its folder, then files needing a console.
    final list = find.descendant(of: find.byType(RomSearchScreen), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('GAME BOY ADVANCE · 1'), 200, scrollable: list);
    expect(find.textContaining('→ ROMs/gba/'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('NEEDS A CONSOLE (1)'), 200, scrollable: list);
    await settle(tester);
    expect(tester.takeException(), isNull);
    await shutdown(tester);
  });

  testWidgets('no emulator installed: a popup offers the official sources', (tester) async {
    await boot(
      tester,
      // Saturn: not built in, and no emulator installed.
      prepare: (root) => File('$root/GAMEBOX/Games/SATURN/Race.cue')
        ..createSync(recursive: true)
        ..writeAsStringSync('FILE "Race.bin" BINARY'),
    );
    await press(tester, LogicalKeyboardKey.enter); // play the focused game
    await settleUntil(tester, () => find.textContaining('Get an emulator for').evaluate().isNotEmpty);
    expect(find.textContaining('Get an emulator for'), findsOneWidget);
    expect(find.text('RetroArch'), findsOneWidget);
    expect(gateway.launchedSpecs, isEmpty);

    await tester.tap(find.text('Play Store').first);
    await settle(tester);
    expect(gateway.openedUrls, ['market://details?id=com.retroarch']);

    gateway.canOpenUrls = false;
    await tester.tap(find.text('Official site').first);
    await settle(tester);
    expect(find.textContaining('No app on this device can open the link'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await settle(tester);
    await shutdown(tester);
  });

  testWidgets('Find games online: search opens the browser; homebrew sources open their sites', (tester) async {
    await boot(tester);
    Navigator.of(tester.element(find.byType(Scaffold).first))
        .push(MaterialPageRoute<void>(builder: (_) => const FindOnlineScreen()));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('web-search')), 'pixel quest');
    await tester.tap(find.text('Search'));
    await settle(tester);
    expect(gateway.openedUrls, ['https://www.google.com/search?q=pixel+quest']);
    await tester.tap(find.text('Homebrew Hub'));
    await settle(tester);
    expect(gateway.openedUrls.last, 'https://hh.gbdev.io/');
    expect(tester.takeException(), isNull);
    await shutdown(tester);
  });

  testWidgets('a PS2 disc in the PSP list: popup to move it or get a PS2 emulator', (tester) async {
    await boot(
      tester,
      prepare: (root) => File('$root/GAMEBOX/Games/PSP/Racer.iso')
        ..createSync(recursive: true)
        ..writeAsBytesSync(ps2Iso()),
    );
    await press(tester, LogicalKeyboardKey.enter); // play the focused game
    await settleUntil(tester, () => find.textContaining('This looks like a PlayStation 2 game').evaluate().isNotEmpty);
    expect(find.textContaining('it is in the PSP list'), findsOneWidget);
    expect(gateway.launchedSpecs, isEmpty, reason: 'not started with the PSP emulator');
    await tester.tap(find.text('Get PlayStation 2 emulator'));
    await settleUntil(tester, () => find.text('Get a PlayStation 2 emulator').evaluate().isNotEmpty);
    expect(find.text('AetherSX2 / NetherSX2'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await settle(tester);

    // Moving it files the game under PS2 (no PS2 emulator: the get-emulator popup).
    final game = (await tester.runAsync(() => services.db.watchAllGames().first))!.single.game;
    await tester.runAsync(() => services.db.setGameConsole(game.id, 'ps2'));
    final moved = (await tester.runAsync(() => services.db.gameById(game.id)))!;
    expect(moved.consoleId, 'ps2');
    await shutdown(tester);
  });

  testWidgets('the built-in player could not open the game: other emulators are offered', (tester) async {
    await boot(
      tester,
      prepare: (root) => File('$root/GAMEBOX/Games/NES/Hero.nes')
        ..createSync(recursive: true)
        ..writeAsBytesSync(nesRom()),
    );
    await press(tester, LogicalKeyboardKey.enter);
    await settleUntil(tester, () => gateway.launchedSpecs.isNotEmpty);
    expect(gateway.launchedSpecs.single['className'], 'com.gamebox.console.player.PlayerActivity');
    expect((gateway.launchedSpecs.single['extras'] as Map)['shader'], 'default');
    gateway.player = {'state': 'error', 'errorKind': 'load_game', 'frames': 0};
    await tester.runAsync(() => services.launcher.onReturned());
    await settleUntil(tester, () => find.text('GAMEBOX could not open this game').evaluate().isNotEmpty);
    expect(find.text('RetroArch'), findsOneWidget, reason: 'where to get another NES emulator');
    expect(find.textContaining('How did'), findsNothing, reason: 'no rating question');
    await tester.tap(find.text('Close'));
    await settle(tester);
    await shutdown(tester);
  });

  testWidgets('game details: Download cover finds the box art, or asks for the name', (tester) async {
    final asked = <String>[];
    // A 1x1 PNG.
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
    await boot(
      tester,
      prepare: (root) => File('$root/GAMEBOX/Games/NES/Hero Quest (USA).nes')
        ..createSync(recursive: true)
        ..writeAsBytesSync(nesRom()),
      coverFetch: (url) async {
        asked.add(Uri.decodeComponent(url.pathSegments.last));
        if (url.host == 'thumbnails.libretro.com') throw const SocketException('blocked');
        return url.pathSegments.last == 'Hero Quest (Proto).png' ? png : null;
      },
    );
    final game = (await tester.runAsync(() => services.db.watchAllGames().first))!.single.game;
    Navigator.of(tester.element(find.byType(Scaffold).first))
        .push(MaterialPageRoute<void>(builder: (_) => GameDetailScreen(gameId: game.id)));
    await settle(tester);
    await tester.ensureVisible(find.text('Download cover'));
    await tester.tap(find.text('Download cover'));
    await settleUntil(tester, () => find.text('No cover found').evaluate().isNotEmpty);
    // The server could not be reached: GitHub was used; the file name was tried first.
    expect(asked.first, 'Hero Quest (USA).png');
    expect(asked[1], 'Hero Quest (USA).png');
    expect(asked, contains('Hero Quest (Japan).png'), reason: 'common regions are tried');
    await tester.enterText(find.byKey(const ValueKey('cover-name')), 'Hero Quest (Proto)');
    await tester.tap(find.text('Search'));
    await settleUntil(tester, () => find.textContaining('Cover downloaded').evaluate().isNotEmpty);
    expect(asked.last, 'Hero Quest (Proto).png');
    final covers = await tester.runAsync(() => services.db.watchCoverPaths().first);
    expect(covers![game.id], isNotNull);
    // The snap and the title screen of the same name are saved as screenshots.
    final shots = await tester.runAsync(() => services.db.watchScreenshots(game.id).first);
    expect({for (final a in shots!) a.provider}, {'libretro-thumbnails snap', 'libretro-thumbnails title'});
    expect(shots.every((a) => a.sourceUrl!.contains('raw.githubusercontent.com')), isTrue,
        reason: 'from the server that answered');
    await shutdown(tester);
  });

  testWidgets('emulator settings: each built-in emulator has its own display filter and controls', (tester) async {
    await boot(tester, configure: (g) => g.savedCoreOptions['snes9x'] = {'snes9x_region': 'PAL'});
    Navigator.of(tester.element(find.byType(Scaffold).first))
        .push(MaterialPageRoute<void>(builder: (_) => const PlayerCoresScreen()));
    await settle(tester);
    expect(find.text('Game Boy, Game Boy Color'), findsOneWidget);
    await tester.tap(find.text('SNES'));
    await settle(tester);
    expect(find.text('snes9x_region'), findsOneWidget, reason: 'options changed in game are listed');
    await tester.tap(find.text('Display filter'));
    await settle(tester);
    await settleUntil(tester, () => services.settings.state.value.shaderFor('snes9x') == PlayerShader.sharp);
    expect(find.text('Sharp pixels'), findsOneWidget);
    await tester.tap(find.text('On-screen controls'));
    await settleUntil(tester, () => services.settings.state.value.hasOwnTouch('snes9x'));
    expect(services.settings.state.value.touchFor('snes9x'), PlayerTouch.auto);
    await tester.ensureVisible(find.text('Reset emulator options'));
    await tester.tap(find.text('Reset emulator options'));
    await settleUntil(tester, () => find.text('Emulator options reset').evaluate().isNotEmpty);
    expect(gateway.savedCoreOptions['snes9x'], isNull);
    await shutdown(tester);
  });

  testWidgets('Download cover: names that differ are matched through the cover list', (tester) async {
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
    final asked = <String>[];
    await boot(
      tester,
      prepare: (root) => File('$root/GAMEBOX/Games/NES/zelda.nes')
        ..createSync(recursive: true)
        ..writeAsBytesSync(nesRom()),
      coverFetch: (url) async {
        asked.add(url.toString());
        if (url.host == 'api.github.com') {
          return utf8.encode(url.path.endsWith('/master')
              ? '{"tree":[{"path":"Named_Boxarts","type":"tree","sha":"abc"}]}'
              : '{"tree":[{"path":"Zelda II (USA).png","type":"blob"},{"path":"Zelda (Japan).png","type":"blob"},'
                  '{"path":"Zelda (USA).png","type":"blob"}]}');
        }
        return Uri.decodeComponent(url.pathSegments.last) == 'Zelda (USA).png' ? png : null;
      },
    );
    final game = (await tester.runAsync(() => services.db.watchAllGames().first))!.single.game;
    final r = await whilePumping(tester, services.covers.download(game));
    // "zelda (USA)" etc. are not exact names (case); the list gives "Zelda (USA)".
    expect(r.found, isTrue, reason: r.error);
    expect(r.name, 'Zelda (USA)');
    expect(r.tried.first, 'zelda');
    expect(asked.where((u) => u.contains('api.github.com')), hasLength(2));
    expect(asked.lastWhere((u) => u.contains('Named_Boxarts')), startsWith('https://thumbnails.libretro.com/'));
    await shutdown(tester);
  });

  testWidgets('EMULATORS: add an emulator by hand, then games play with it', (tester) async {
    await boot(
      tester,
      configure: (g) {
        g.apps = const [InstalledApp('com.example.tv', 'Example TV', true), InstalledApp('org.example.yaba', 'Yaba Saturn', false)];
        g.installed['org.example.yaba'] = '2.1';
      },
      prepare: (root) {
        gateway.fileProviderBase = '$root/';
        File('$root/GAMEBOX/Games/SATURN/Race.cue')
          ..createSync(recursive: true)
          ..writeAsStringSync('FILE "Race.bin" BINARY');
      },
    );
    await go(tester, LauncherSection.emulators);
    await tester.tap(find.text('Add emulator'));
    await settle(tester);
    await tester.tap(find.text('Yaba Saturn'));
    await settle(tester);
    // Without a console it can't be saved.
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.text('Choose at least one console it plays.'), findsOneWidget);
    await tester.ensureVisible(find.text('Sega Saturn'));
    await tester.tap(find.text('Sega Saturn'));
    await settle(tester);
    await tester.tap(find.text('Save'));
    await settleUntil(tester, () => services.settings.state.value.customEmulators.isNotEmpty);
    await settle(tester);
    final e = services.settings.state.value.customEmulators.single;
    expect((e.packageName, e.name, e.method), ('org.example.yaba', 'Yaba Saturn', CustomLaunchMethod.openFile));
    expect(e.consoleIds, {'saturn'});
    await tester.scrollUntilVisible(find.text('Installed 2.1'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('Installed 2.1'), findsOneWidget);
    expect(find.text('Added by you', skipOffstage: false), findsWidgets);

    // The Saturn game now plays with it (no other Saturn emulator installed).
    await go(tester, LauncherSection.home);
    final game = (await tester.runAsync(() => services.db.watchAllGames().first))!.single.game;
    final outcome = await tester.runAsync(() => services.launcher.play(game.id));
    expect(outcome!.ok, isTrue, reason: outcome.reasons.join());
    expect(outcome.emulatorName, 'Yaba Saturn');
    expect(gateway.launchedSpecs.single['package'], 'org.example.yaba');
    expect(gateway.launchedSpecs.single['action'], 'android.intent.action.VIEW');
    await shutdown(tester);
  });

  testWidgets('a system GAMEBOX does not list can be added, scanned and given an emulator', (tester) async {
    await boot(
      tester,
      configure: (g) {
        g.apps = const [InstalledApp('org.example.vec', 'Vec Emu', false)];
        g.installed['org.example.vec'] = '1.0';
      },
    );
    await go(tester, LauncherSection.emulators);
    await tester.tap(find.text('Add emulator'));
    await settle(tester);
    await tester.tap(find.text('Vec Emu'));
    await settle(tester);
    await tester.ensureVisible(find.text('Other system…'));
    await tester.tap(find.text('Other system…'));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('console-name')), 'Vectrex');
    await settle(tester);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('console-folder'))).controller!.text, 'vectrex');
    await tester.tap(find.text('Save').last);
    await settle(tester);
    expect(find.byKey(const ValueKey('console-error')), findsOneWidget, reason: 'file types are required');
    await tester.enterText(find.byKey(const ValueKey('console-exts')), 'vec, zip');
    await tester.tap(find.text('Save').last);
    await settleUntil(tester, () => services.settings.state.value.customConsoles.isNotEmpty);
    await settleUntil(tester, () => find.byType(AlertDialog).evaluate().isEmpty);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await settle(tester);
    expect(services.settings.state.value.customConsoles.single.id, 'user_vectrex');
    // Selected for the emulator straight away.
    await tester.tap(find.text('Save'));
    await settleUntil(tester, () => services.settings.state.value.customEmulators.isNotEmpty);
    expect(services.settings.state.value.customEmulators.single.consoleIds, {'user_vectrex'});

    // Games in its folder are scanned into it and play with its emulator.
    final root = (await tester.runAsync(() => services.gameboxRoot()))!;
    await tester.runAsync(() async {
      File('$root/Games/vectrex/minestorm.vec')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List.filled(4096, 1));
      await services.library.scanAll();
    });
    await settle(tester);
    final games = (await tester.runAsync(() => services.db.watchAllGames().first))!;
    expect(games.single.game.consoleId, 'user_vectrex');
    final choices = (await tester.runAsync(() => services.launcher.choicesFor('user_vectrex')))!;
    expect(choices.single.adapter.emulator.name, 'Vec Emu');
    expect(choices.single.installed, isTrue);
    await shutdown(tester);
  });

  testWidgets('HOME quick actions and status tiles open what they describe', (tester) async {
    await boot(
      tester,
      prepare: (root) => File('$root/GAMEBOX/Games/NES/Alpha.nes')
        ..createSync(recursive: true)
        ..writeAsBytesSync(nesRom()),
    );
    Future<void> visible(String text) async {
      await tester.ensureVisible(find.text(text, skipOffstage: false));
      await settle(tester);
    }

    expect(find.text('Quick actions', skipOffstage: false), findsOneWidget);
    expect(find.text('Status', skipOffstage: false), findsOneWidget);

    // Quick action → ADD GAMES section.
    await visible('Find, import, download');
    await tester.tap(find.text('Find, import, download'));
    await settle(tester);
    expect(find.text('Find ROMs on this device'), findsOneWidget, reason: 'ADD GAMES shown');
    await go(tester, LauncherSection.home);
    await press(tester, LogicalKeyboardKey.arrowRight); // back into the games
    await settle(tester);

    // Status: the controller count and its page.
    final pads = find.byKey(const ValueKey('status-controllers'), skipOffstage: false);
    await tester.ensureVisible(pads);
    await settle(tester);
    expect(find.descendant(of: pads, matching: find.text('1 controller')), findsOneWidget);
    await tester.tap(pads);
    await settle(tester);
    await settle(tester);
    expect(find.text('Controllers'), findsWidgets);
    expect(find.text('Back'), findsOneWidget, reason: 'opened as its own page');
    await tester.tap(find.text('Back'));
    await settle(tester);

    // Status: system → device report.
    final system = find.byKey(const ValueKey('status-system'), skipOffstage: false);
    await tester.ensureVisible(system);
    await settle(tester);
    expect(find.descendant(of: system, matching: find.textContaining('Android')), findsOneWidget);
    await tester.tap(system);
    await settle(tester);
    await settle(tester);
    expect(find.text('Device compatibility report'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await shutdown(tester);
  });

  testWidgets('phone held sideways: compact pages; games visible; one filter button; header scrolls away', (tester) async {
    // Samsung Galaxy S21+ sideways: 2400x1080 at 2.625 = 914x411 logical.
    await boot(
      tester,
      physicalSize: const Size(2400, 1080),
      pixelRatio: 2.625,
      prepare: (root) {
        for (var n = 0; n < 12; n++) {
          File('$root/GAMEBOX/Games/NES/Game $n.nes')
            ..createSync(recursive: true)
            ..writeAsBytesSync(nesRom());
        }
      },
    );
    await tester.runAsync(() => services.db.setFavorite(1, true));
    for (final sec in LauncherSection.values) {
      await go(tester, sec);
      expect(tester.takeException(), isNull, reason: sec.name);
    }
    await go(tester, LauncherSection.games);
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(tester);
    expect(find.text('Your local library — available offline'), findsNothing, reason: 'no subtitle');
    expect(find.text('Favourites'), findsNothing, reason: 'filters are in one button');
    expect(find.byTooltip('Import files'), findsOneWidget, reason: 'icon buttons keep their names');
    final firstCard = tester.getTopLeft(find.byType(GameCard).first);
    expect(firstCard.dy, lessThan(260), reason: 'games start in the upper part of the screen');
    expect(find.byType(GameCard), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('games-filter')));
    await settle(tester);
    await tester.tap(find.text('Favourites only'));
    await settle(tester);
    expect(find.byType(GameCard), findsOneWidget, reason: 'favourites only');
    await tester.tap(find.byKey(const ValueKey('games-filter')));
    await settle(tester);
    await tester.tap(find.text('Favourites only'));
    await settle(tester);

    // The header scrolls away with the games.
    final searchY = tester.getTopLeft(find.byType(TextField)).dy;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
    await settle(tester);
    final search = find.byType(TextField);
    expect(search.evaluate().isEmpty || tester.getTopLeft(search).dy < searchY - 100, isTrue,
        reason: 'the search box scrolled up (or out of view)');
    expect(tester.takeException(), isNull);
    await shutdown(tester);
  });

  testWidgets('phone with a controller: BACK focuses the bottom bar, D-pad moves along it, OK opens', (tester) async {
    await boot(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    await settle(tester);
    String? focusedLabel() {
      final ctx = FocusManager.instance.primaryFocus?.context;
      if (ctx == null) return null;
      final bar = find.byKey(const ValueKey('bottom-nav')).evaluate().single;
      var inBar = false;
      ctx.visitAncestorElements((e) => !(inBar = identical(e, bar)));
      if (!inBar) return null;
      return (ctx.findAncestorWidgetOfExactType<Tooltip>())?.message;
    }

    final message = const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute'));
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage('flutter/navigation', message, (_) {});
    await settle(tester);
    expect(focusedLabel(), LauncherSection.home.label, reason: 'BACK in the content focuses the current section');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(), LauncherSection.games.label);
    await press(tester, LogicalKeyboardKey.select);
    await settle(tester);
    expect(find.byKey(const ValueKey('game-home')), findsNothing, reason: 'GAMES opened');
    expect(tester.takeException(), isNull);
    await shutdown(tester);
  });

  testWidgets('phone held upright: bottom navigation; every section lays out without overflow', (tester) async {
    // 1080x2340 at 3x = 360x780 logical, a common phone.
    await boot(
      tester,
      physicalSize: const Size(1080, 2340),
      pixelRatio: 3,
      prepare: (root) {
        for (final (folder, name, bytes) in [('NES', 'Alpha Quest (USA).nes', nesRom()), ('GBA', 'Gamma Race.gba', gbaRom())]) {
          File('$root/GAMEBOX/Games/$folder/$name')
            ..createSync(recursive: true)
            ..writeAsBytesSync(bytes);
        }
      },
    );
    expect(find.byKey(const ValueKey('bottom-nav')), findsOneWidget);
    expect(find.text('ADD GAMES'), findsNothing, reason: 'no side menu');
    for (final label in ['Games', 'Add', 'Emulators', 'Settings', 'Apps', 'Home']) {
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('bottom-nav')), matching: find.text(label)));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: label);
    }
    expect(find.byKey(const ValueKey('game-home')), findsOneWidget);
    // The game page too.
    final game = (await tester.runAsync(() => services.db.watchAllGames().first))!.first.game;
    Navigator.of(tester.element(find.byType(Scaffold).first))
        .push(MaterialPageRoute<void>(builder: (_) => GameDetailScreen(gameId: game.id)));
    await settle(tester);
    expect(tester.takeException(), isNull, reason: 'game page');
    await shutdown(tester);
  });

  testWidgets('Neo Geo without neogeo.zip: GAMEBOX says where the BIOS goes; with it, the game starts', (tester) async {
    late String root0;
    await boot(
      tester,
      prepare: (root) {
        root0 = root;
        File('$root/GAMEBOX/Games/NEOGEO/mslug.zip')
          ..createSync(recursive: true)
          ..writeAsBytesSync(List.filled(64, 1));
      },
    );
    final game = (await tester.runAsync(() => services.db.watchAllGames().first))!.single.game;
    expect(game.consoleId, 'neogeo');
    final blocked = (await tester.runAsync(() => services.launcher.play(game.id)))!;
    expect(blocked.ok, isFalse);
    expect(blocked.missingBios, ['neogeo.zip']);
    expect(gateway.launchedSpecs, isEmpty);

    // A BIOS set next to the game is found (and is not a game itself).
    await tester.runAsync(() async {
      File('$root0/GAMEBOX/Games/NEOGEO/neogeo.zip').writeAsBytesSync(List.filled(64, 2));
      await services.library.scanAll();
    });
    expect((await tester.runAsync(() => services.db.watchAllGames().first))!, hasLength(1), reason: 'neogeo.zip is no game');
    final started = (await tester.runAsync(() => services.launcher.play(game.id)))!;
    expect(started.ok, isTrue, reason: started.reasons.join());
    expect((gateway.launchedSpecs.single['extras'] as Map)['core'], 'fbneo');
    await shutdown(tester);
  });

  testWidgets('an emulator chosen for one game is used for it, and only for it, until reset', (tester) async {
    await boot(
      tester,
      configure: (g) => g.installed['com.retroarch'] = '1.20.0',
      prepare: (root) {
        gateway.fileProviderBase = '$root/';
        for (final n in ['Alpha', 'Beta']) {
          File('$root/GAMEBOX/Games/NES/$n.nes')
            ..createSync(recursive: true)
            ..writeAsBytesSync(nesRom());
        }
      },
    );
    debugPrint('STEP booted');
    final games = (await tester.runAsync(() => services.db.watchAllGames().first))!.map((g) => g.game).toList();
    final alpha = games.firstWhere((g) => g.title == 'Alpha'), beta = games.firstWhere((g) => g.title == 'Beta');
    String? lastPackage() => gateway.launchedSpecs.last['package'] as String?;
    // Coming back from the emulator: the session ends; skip the rating question.
    Future<void> back() async {
      final f = services.launcher.onReturned();
      await settle(tester);
      await tester.runAsync(() => f);
      await settle(tester);
      if (find.text('Skip').evaluate().isNotEmpty) {
        await tester.tap(find.text('Skip'));
        await settle(tester);
      }
    }

    Future<LaunchOutcome> playGame(int id, {String? emulatorId, bool rememberForGame = false}) => whilePumping(
        tester, services.launcher.play(id, emulatorId: emulatorId, rememberForGame: rememberForGame));

    // Play with… RetroArch, "always for this game" (not as the console default).
    debugPrint('STEP play1');
    final first = await playGame(alpha.id, emulatorId: 'retroarch', rememberForGame: true);
    expect(first.ok, isTrue, reason: first.reasons.join());
    debugPrint('STEP played ${first.ok} ${first.reasons}');
    expect((await tester.runAsync(() => services.db.gameById(alpha.id)))!.preferredEmulatorId, 'retroarch');
    await back();
    debugPrint('STEP pref ok');

    await playGame(alpha.id);
    expect(lastPackage(), 'com.retroarch', reason: 'the game keeps its emulator');
    await back();
    await playGame(beta.id);
    expect(lastPackage(), 'com.gamebox.console', reason: 'other NES games use the built-in player');
    await back();

    await tester.runAsync(() => services.db.setPreferredEmulator(alpha.id, null));
    await playGame(alpha.id);
    expect(lastPackage(), 'com.gamebox.console', reason: 'back to the console default');
    await shutdown(tester);
  });

  testWidgets('Players: add a player, switch to them; duplicate names are refused', (tester) async {
    await boot(tester);
    Navigator.of(tester.element(find.byType(Scaffold).first))
        .push(MaterialPageRoute<void>(builder: (_) => const ProfilesScreen()));
    await settle(tester);
    expect(find.text('Player 1'), findsOneWidget);
    await tester.tap(find.text('Add player'));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('profile-name')), 'player 1');
    await tester.tap(find.text('Save'));
    await settleUntil(tester, () => find.byKey(const ValueKey('profile-error')).evaluate().isNotEmpty);
    expect(find.text('That name is taken.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('profile-name')), 'Ana');
    await tester.tap(find.text('Save'));
    await settleUntil(tester, () => find.text('Ana').evaluate().isNotEmpty);
    await tester.tap(find.text('Ana'));
    await settleUntil(tester, () => services.profiles.active.value?.name == 'Ana');
    expect(services.db.activeProfileId, services.profiles.active.value!.id);
    expect(find.text('Playing now'), findsOneWidget);
    await shutdown(tester);
  });

  testWidgets('Achievements screen shows milestones and adds a goal', (tester) async {
    await boot(tester);
    Navigator.of(tester.element(find.byType(Scaffold).first))
        .push(MaterialPageRoute<void>(builder: (_) => const AchievementsScreen()));
    await settleUntil(tester, () => find.text('Press Start').evaluate().isNotEmpty);
    expect(find.text('Press Start'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('goal-text')), 200, scrollable: find.byType(Scrollable).last);
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('goal-text')), 'Finish Alpha');
    await tester.tap(find.text('Add goal'));
    await settleUntil(tester, () => find.text('Finish Alpha', skipOffstage: false).evaluate().isNotEmpty);
    expect(find.text('Finish Alpha', skipOffstage: false), findsOneWidget);
    expect(tester.takeException(), isNull);
    await shutdown(tester);
  });

  testWidgets('backups go to the library location when GAMEBOX can write there (they survive uninstalling)',
      (tester) async {
    late String pub;
    await boot(tester, prepare: (root) {
      pub = '${Directory(root).parent.path}/emulated0';
      gateway.storageStatus =
          StorageAccessStatus(sdkInt: 33, granted: true, allFilesMode: true, settingsAvailable: true, publicRoot: pub);
    });
    await tester.runAsync(() => services.location.refreshAccess());
    expect(await tester.runAsync(() => services.dataRoot()), '$pub/GAMEBOX');
    expect(await tester.runAsync(() => services.gameboxRoot()), isNot('$pub/GAMEBOX'), reason: 'the app folder is elsewhere');
    await shutdown(tester);
  });
}
