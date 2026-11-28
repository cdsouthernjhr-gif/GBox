import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamebox/core/database/app_database.dart';
import 'package:gamebox/data/repositories/settings_repository.dart';
import 'package:gamebox/features/achievements/achievement_service.dart';
import 'package:gamebox/features/profiles/profile_service.dart';

void main() {
  late AppDatabase db;
  late SettingsRepository settings;
  late AchievementService a;
  late ProfileService profiles;

  setUp(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    db = AppDatabase(NativeDatabase.memory());
    settings = SettingsRepository(db);
    await settings.initialize();
    profiles = ProfileService(db: db, settings: settings);
    await profiles.initialize();
    a = AchievementService(db);
  });
  tearDown(() async {
    settings.dispose();
    await db.close();
  });

  Future<int> game(String title, String console) => db.insertGameWithFiles(
        GamesCompanion.insert(title: title, sortTitle: title, consoleId: console, addedAt: DateTime(2026)),
        [GameFilesCompanion.insert(gameId: 0, uri: '/r/$title', displayPath: title, extension: 'x')],
      );

  Future<void> session(int gameId, Duration d) async {
    final start = DateTime(2026, 1, 1);
    final id = await db.startPlaySession(gameId, 'gamebox', start);
    await db.endPlaySession(id, start.add(d));
  }

  test('milestones unlock from the player\'s own stats, once', () async {
    expect(await a.evaluate(), isEmpty);
    final nes = await game('Alpha', 'nes');
    final gba = await game('Gamma', 'gba');
    final ps1 = await game('Delta', 'ps1');
    await session(nes, const Duration(minutes: 40));
    await session(gba, const Duration(minutes: 30));
    await session(ps1, const Duration(minutes: 1));

    final s = await a.stats();
    expect((s.gamesPlayed, s.sessions, s.systemsPlayed, s.librarySize), (3, 3, 3, 3));
    expect(s.playSeconds, 71 * 60);
    final fresh = await a.evaluate();
    expect(fresh.map((x) => x.id), containsAll(['first_game', 'three_systems', 'hour_1']));
    expect(fresh.map((x) => x.id), isNot(contains('five_games')));
    expect(a.justUnlocked.value, fresh);
    expect(await a.evaluate(), isEmpty, reason: 'not unlocked twice');
    expect((await a.unlocked()).keys, containsAll(['first_game', 'hour_1']));

    // Another player starts from zero.
    final ana = await profiles.create('Ana');
    await profiles.select(ana.id);
    expect(await a.unlocked(), isEmpty);
    expect((await a.stats()).gamesPlayed, 0);
    expect((await a.stats()).librarySize, 3, reason: 'the library is shared');
  });

  test('goals: add, tick off, remove; per player', () async {
    await a.addGoal('Finish Alpha');
    var goals = await a.watchGoals().first;
    expect(goals.single.title, 'Finish Alpha');
    await a.setGoalDone(goals.single.id, true);
    goals = await a.watchGoals().first;
    expect(goals.single.doneAt, isNotNull);
    final ana = await profiles.create('Ana');
    await profiles.select(ana.id);
    expect(await a.watchGoals().first, isEmpty);
    await profiles.select(defaultProfileId);
    await a.deleteGoal(goals.single.id);
    expect(await a.watchGoals().first, isEmpty);
  });
}
