import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamebox/core/controllers/controller_profile.dart';
import 'package:gamebox/core/database/app_database.dart';
import 'package:gamebox/data/repositories/controller_profile_repository.dart';
import 'package:gamebox/data/repositories/settings_repository.dart';
import 'package:gamebox/features/profiles/profile_service.dart';
import 'package:gamebox/integrations/builtin/builtin_player_launcher.dart';
import 'package:gamebox/integrations/emulator_adapters/emulator_adapter.dart';

void main() {
  late AppDatabase db;
  late SettingsRepository settings;
  late ProfileService profiles;
  var switched = 0;

  setUp(() async {
    switched = 0;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    db = AppDatabase(NativeDatabase.memory());
    settings = SettingsRepository(db);
    await settings.initialize();
    profiles = ProfileService(db: db, settings: settings, onSwitched: () async => switched++);
    await profiles.initialize();
  });
  tearDown(() async {
    settings.dispose();
    await db.close();
  });

  Future<int> game(String title) => db.insertGameWithFiles(
        GamesCompanion.insert(title: title, sortTitle: title.toLowerCase(), consoleId: 'nes', addedAt: DateTime(2026)),
        [GameFilesCompanion.insert(gameId: 0, uri: '/r/$title.nes', displayPath: '$title.nes', extension: 'nes')],
      );

  Future<Set<String>> favourites() async =>
      {for (final g in await db.watchAllGames().first) if (g.isFavorite) g.game.title};

  test('play count and last played on game cards are the active player\'s', () async {
    final alpha = await game('Alpha');
    await db.startPlaySession(alpha, 'gamebox', DateTime(2026, 1, 1));
    await db.startPlaySession(alpha, 'gamebox', DateTime(2026, 1, 2));
    var g = (await db.watchAllGames().first).single;
    expect(g.playerPlays, 2);
    expect(g.playerLastPlayed, DateTime(2026, 1, 2));

    final ana = await profiles.create('Ana');
    await profiles.select(ana.id);
    g = (await db.watchAllGames().first).single;
    expect(g.playerPlays, 0, reason: "Player 1's sessions are not Ana's");
    expect(g.playerLastPlayed, isNull);
    expect(g.game.playCount, 2, reason: 'the library-wide total is kept');
    await db.startPlaySession(alpha, 'gamebox', DateTime(2026, 2, 1));
    g = (await db.watchAllGames().first).single;
    expect(g.playerPlays, 1);
    expect((await db.watchGame(alpha).first)!.playerPlays, 1);
    expect((await db.watchLibrary(sort: 'recentlyPlayed').first).single.playerLastPlayed, DateTime(2026, 2, 1));
  });

  test('starts on the default profile', () async {
    expect(profiles.active.value?.id, defaultProfileId);
    expect(db.activeProfileId, defaultProfileId);
  });

  test('favourites, play history and controller setups belong to the active player', () async {
    final alpha = await game('Alpha');
    await game('Beta');
    await db.setFavorite(alpha, true);
    await db.startPlaySession(alpha, 'gamebox', DateTime(2026, 1, 1));
    final repo = ControllerProfileRepository(db);
    await repo.save(const ControllerProfile(name: 'Pad', descriptor: 'pad-1', deadZone: 0.3));

    final ana = await profiles.create('Ana', avatar: 'star', themeId: AppThemeId.retroArcade.name);
    await profiles.select(ana.id);
    expect(switched, 1);
    expect(settings.state.value.activeProfileId, ana.id);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(settings.state.value.theme, AppThemeId.retroArcade, reason: 'the player\'s theme');
    expect(await favourites(), isEmpty, reason: "Player 1's favourites are not Ana's");
    expect(await repo.all(), isEmpty, reason: "Player 1's controller setup is not Ana's");

    final beta = (await db.watchAllGames().first).firstWhere((g) => g.game.title == 'Beta').game.id;
    await db.setFavorite(beta, true);
    await repo.save(const ControllerProfile(name: 'Pad', descriptor: 'pad-1', deadZone: 0.1));
    final history = await db.select(db.gameHistory).get();
    expect(history.single.profileId, defaultProfileId);

    await profiles.select(defaultProfileId);
    expect(await favourites(), {'Alpha'});
    expect((await repo.all()).single.deadZone, 0.3);

    // Removing Ana: her favourites and setup go; Player 1 keeps everything.
    expect(await profiles.delete(ana.id), isNull);
    expect(await favourites(), {'Alpha'});
    expect((await repo.all()).single.deadZone, 0.3);
    expect(await profiles.delete(defaultProfileId), isNotNull, reason: 'the first profile stays');
  });

  test('names must be unique and not empty', () async {
    expect(await profiles.nameProblem(''), isNotNull);
    expect(await profiles.nameProblem('player 1'), isNotNull, reason: 'taken (case-insensitive)');
    expect(await profiles.nameProblem('Ana'), isNull);
  });

  test('local multiplayer: player slots are handed to the built-in player', () {
    final p = BuiltInPlayerLauncher().plan(
      const LaunchTarget(consoleId: 'snes', originalUri: 'x', extension: 'sfc', localPath: '/r/a.sfc'),
      const LaunchEnvironment(
          installedPackage: 'com.gamebox.console', sdkInt: 34, controllerPorts: {'pad-a': 0, 'pad-b': 1}),
      const {},
    ) as LaunchReady;
    expect(jsonDecode(p.spec.extras['ports']!), {'pad-a': 0, 'pad-b': 1});
  });
}
