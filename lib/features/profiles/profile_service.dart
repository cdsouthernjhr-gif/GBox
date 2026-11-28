/// Local player profiles (GAMEBOX 1.0 Phase 4). The game library is shared;
/// favourites, play history and controller setups belong to the active
/// profile. Save files on storage are never touched by profile changes.
library;

import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../data/repositories/settings_repository.dart';

/// Avatars to choose from (no images: an icon on a colour).
const profileAvatars = <String, (IconData, Color)>{
  'gamepad': (Icons.sports_esports_rounded, Color(0xFF00B4FF)),
  'rocket': (Icons.rocket_launch_rounded, Color(0xFFFF7A00)),
  'star': (Icons.star_rounded, Color(0xFFFFC400)),
  'bolt': (Icons.bolt_rounded, Color(0xFF7B2FF7)),
  'heart': (Icons.favorite_rounded, Color(0xFFFF2E88)),
  'pet': (Icons.pets_rounded, Color(0xFF00C853)),
  'ghost': (Icons.emoji_emotions_rounded, Color(0xFF64FFDA)),
  'crown': (Icons.workspace_premium_rounded, Color(0xFFE53935)),
};

(IconData, Color) avatarOf(ProfileRow? p) => profileAvatars[p?.avatar] ?? profileAvatars['gamepad']!;

class ProfileService {
  ProfileService({required this._db, required this._settings, this.onSwitched});

  final AppDatabase _db;
  final SettingsRepository _settings;

  /// Called after the active profile changed (reload per-profile state).
  Future<void> Function()? onSwitched;

  /// The active profile (null only before [initialize]).
  final ValueNotifier<ProfileRow?> active = ValueNotifier(null);

  Stream<List<ProfileRow>> watchAll() => (_db.select(
    _db.profiles,
  )..orderBy([(p) => OrderingTerm.desc(p.isDefault), (p) => OrderingTerm.asc(p.createdAt)])).watch();

  Future<ProfileRow?> _byId(String id) => (_db.select(_db.profiles)..where((p) => p.id.equals(id))).getSingleOrNull();

  Future<void> initialize() async {
    final saved = _settings.state.value.activeProfileId;
    final p = (saved == null ? null : await _byId(saved)) ?? await _byId(defaultProfileId);
    _db.activeProfileId = p?.id ?? defaultProfileId;
    active.value = p;
  }

  /// Switches profile: favourites, history and controller setups follow;
  /// the profile's theme (if it has one) is applied.
  Future<void> select(String id) async {
    final p = await _byId(id);
    if (p == null) return;
    _db.activeProfileId = p.id;
    await _settings.set(SettingsKeys.activeProfile, p.id);
    if (p.themeId != null) await _settings.set(SettingsKeys.theme, p.themeId!);
    active.value = p;
    await onSwitched?.call();
  }

  /// Name problems (empty, too long, taken), or null.
  Future<String?> nameProblem(String name, {String? exceptId}) async {
    final n = name.trim();
    if (n.isEmpty) return 'Type a name.';
    if (n.length > 24) return 'Up to 24 characters.';
    final all = await _db.select(_db.profiles).get();
    if (all.any((p) => p.id != exceptId && p.name.toLowerCase() == n.toLowerCase())) return 'That name is taken.';
    return null;
  }

  Future<ProfileRow> create(String name, {String avatar = 'gamepad', String? themeId}) async {
    final row = await _db
        .into(_db.profiles)
        .insertReturning(
          ProfilesCompanion.insert(
            name: name.trim(),
            avatar: Value(avatar),
            themeId: Value(themeId),
            createdAt: DateTime.now(),
          ),
        );
    return row;
  }

  Future<void> update(String id, {required String name, required String avatar, String? themeId}) async {
    await (_db.update(_db.profiles)..where((p) => p.id.equals(id))).write(
      ProfilesCompanion(name: Value(name.trim()), avatar: Value(avatar), themeId: Value(themeId)),
    );
    if (active.value?.id == id) active.value = await _byId(id);
  }

  /// Deletes a profile: its favourites and controller setups go, its play
  /// history is kept without a profile, save files are never touched. The
  /// default profile can't be deleted; the active one switches to it first.
  Future<String?> delete(String id) async {
    if (id == defaultProfileId) return 'The first profile can\'t be deleted.';
    if (active.value?.id == id) await select(defaultProfileId);
    await (_db.delete(_db.profiles)..where((p) => p.id.equals(id))).go();
    return null;
  }
}
