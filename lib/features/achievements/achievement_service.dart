/// Local achievements (GAMEBOX 1.0 Phase 5): milestones computed from the
/// player's own play history and library, plus goals players set
/// themselves. Nothing is sent anywhere; no external service is used.
library;

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../core/database/app_database.dart';

/// What the milestones are measured on, for the active player.
class PlayerStats {
  const PlayerStats({
    this.gamesPlayed = 0,
    this.sessions = 0,
    this.playSeconds = 0,
    this.librarySize = 0,
    this.favourites = 0,
    this.systemsPlayed = 0,
  });
  final int gamesPlayed;
  final int sessions;

  /// Time GAMEBOX was in the background during sessions (an upper bound).
  final int playSeconds;
  final int librarySize;
  final int favourites;
  final int systemsPlayed;
}

enum AchievementKind { playing, playtime, collection }

class Achievement {
  const Achievement(this.id, this.title, this.description, this.kind, this.target, this.measure);
  final String id;
  final String title;
  final String description;
  final AchievementKind kind;
  final int target;
  final int Function(PlayerStats) measure;

  double progress(PlayerStats s) => (measure(s) / target).clamp(0.0, 1.0);
  bool reached(PlayerStats s) => measure(s) >= target;
}

/// The built-in milestones. Ids are stored: never change them.
final achievements = <Achievement>[
  Achievement('first_game', 'Press Start', 'Play your first game', AchievementKind.playing, 1, (s) => s.gamesPlayed),
  Achievement('five_games', 'Explorer', 'Play 5 different games', AchievementKind.playing, 5, (s) => s.gamesPlayed),
  Achievement('25_games', 'Globetrotter', 'Play 25 different games', AchievementKind.playing, 25, (s) => s.gamesPlayed),
  Achievement(
    'three_systems',
    'Multi-system',
    'Play games of 3 different systems',
    AchievementKind.playing,
    3,
    (s) => s.systemsPlayed,
  ),
  Achievement('hour_1', 'Warming up', 'Play for 1 hour in total', AchievementKind.playtime, 3600, (s) => s.playSeconds),
  Achievement(
    'hours_10',
    'Dedicated',
    'Play for 10 hours in total',
    AchievementKind.playtime,
    36000,
    (s) => s.playSeconds,
  ),
  Achievement(
    'hours_50',
    'Marathon',
    'Play for 50 hours in total',
    AchievementKind.playtime,
    180000,
    (s) => s.playSeconds,
  ),
  Achievement(
    'library_10',
    'Collector',
    'Have 10 games in the library',
    AchievementKind.collection,
    10,
    (s) => s.librarySize,
  ),
  Achievement(
    'library_100',
    'Archivist',
    'Have 100 games in the library',
    AchievementKind.collection,
    100,
    (s) => s.librarySize,
  ),
  Achievement('favourites_5', 'Top picks', 'Mark 5 favourites', AchievementKind.collection, 5, (s) => s.favourites),
];

class AchievementService {
  AchievementService(this._db);
  final AppDatabase _db;

  /// Achievements unlocked by the last [evaluate] (the UI announces them).
  final ValueNotifier<List<Achievement>> justUnlocked = ValueNotifier(const []);

  Future<PlayerStats> stats() async {
    final p = _db.activeProfileId;
    Future<int> count(String sql, [List<Object?> args = const []]) async {
      final r = await _db.customSelect(sql, variables: [for (final a in args) Variable(a)]).getSingle();
      return (r.data.values.first as int?) ?? 0;
    }

    return PlayerStats(
      gamesPlayed: await count('SELECT COUNT(DISTINCT game_id) FROM game_history WHERE profile_id = ?', [p]),
      sessions: await count('SELECT COUNT(*) FROM game_history WHERE profile_id = ?', [p]),
      playSeconds: await count('SELECT COALESCE(SUM(duration_seconds), 0) FROM game_history WHERE profile_id = ?', [p]),
      librarySize: await count('SELECT COUNT(*) FROM games'),
      favourites: await count('SELECT COUNT(*) FROM favorites WHERE profile_id = ?', [p]),
      systemsPlayed: await count(
        'SELECT COUNT(DISTINCT g.console_id) FROM game_history h JOIN games g ON g.id = h.game_id WHERE h.profile_id = ?',
        [p],
      ),
    );
  }

  /// Unlock dates of the active player (achievement id → when).
  Future<Map<String, DateTime>> unlocked() async => {
    for (final r in await (_db.select(
      _db.userAchievements,
    )..where((a) => a.profileId.equals(_db.activeProfileId))).get())
      r.achievementId: r.unlockedAt,
  };

  /// Unlocks every reached milestone; returns the new ones.
  Future<List<Achievement>> evaluate() async {
    final s = await stats();
    final have = await unlocked();
    final fresh = [
      for (final a in achievements)
        if (a.reached(s) && !have.containsKey(a.id)) a,
    ];
    for (final a in fresh) {
      await _db
          .into(_db.userAchievements)
          .insert(
            UserAchievementsCompanion.insert(
              profileId: _db.activeProfileId,
              achievementId: a.id,
              unlockedAt: DateTime.now(),
            ),
            mode: InsertMode.insertOrIgnore,
          );
    }
    if (fresh.isNotEmpty) justUnlocked.value = fresh;
    return fresh;
  }

  // ---- goals set by the player ----

  Stream<List<CustomAchievementRow>> watchGoals() =>
      (_db.select(_db.customAchievements)
            ..where((g) => g.profileId.equals(_db.activeProfileId))
            ..orderBy([(g) => OrderingTerm.asc(g.createdAt)]))
          .watch();

  Future<void> addGoal(String title, {int? gameId}) => _db
      .into(_db.customAchievements)
      .insert(
        CustomAchievementsCompanion.insert(
          profileId: _db.activeProfileId,
          title: title.trim(),
          gameId: Value(gameId),
          createdAt: DateTime.now(),
        ),
      );

  Future<void> setGoalDone(String id, bool done) => (_db.update(
    _db.customAchievements,
  )..where((g) => g.id.equals(id))).write(CustomAchievementsCompanion(doneAt: Value(done ? DateTime.now() : null)));

  Future<void> deleteGoal(String id) => (_db.delete(_db.customAchievements)..where((g) => g.id.equals(id))).go();
}
