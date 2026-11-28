import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories/settings_repository.dart';
import '../../shared/widgets/tv_widgets.dart';
import 'profile_service.dart';
import '../achievements/achievements_screen.dart';

/// Players: choose who is playing, add, edit or remove profiles.
class ProfilesScreen extends StatelessWidget {
  const ProfilesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = servicesOf(context);
    final palette = GameboxPalette.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: DecoratedBox(
        decoration: palette.decoration,
        child: SafeArea(
          child: PageFrame(
            title: 'Players',
            subtitle: 'Each player has their own favourites, play history and controller setup. Games are shared.',
            actions: [
              TvButton(label: 'Back', icon: Icons.arrow_back_rounded, onPressed: () => Navigator.pop(context)),
              TvButton(
                label: 'Achievements',
                icon: Icons.emoji_events_rounded,
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AchievementsScreen())),
              ),
              TvButton(
                label: 'Add player',
                icon: Icons.person_add_alt_1_rounded,
                primary: true,
                onPressed: () => showProfileDialog(context),
              ),
            ],
            child: StreamBuilder<List<ProfileRow>>(
              stream: s.profiles.watchAll(),
              builder: (context, snap) {
                final list = snap.data ?? const [];
                return ValueListenableBuilder<ProfileRow?>(
                  valueListenable: s.profiles.active,
                  builder: (context, active, _) => ListView(
                    children: [
                      for (final (i, p) in list.indexed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: TvFocusable(
                            key: ValueKey('profile-${p.name}'),
                            autofocus: i == 0,
                            scale: 1.01,
                            color: p.id == active?.id ? palette.accent.withValues(alpha: 0.25) : null,
                            padding: const EdgeInsets.all(12),
                            onSelect: () => s.profiles.select(p.id),
                            onLongPress: () => showProfileDialog(context, existing: p),
                            child: Row(
                              children: [
                                ProfileAvatar(profile: p, size: 40),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(p.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                                      Text(
                                        p.id == active?.id ? 'Playing now' : 'Select to switch to this player',
                                        style: const TextStyle(fontSize: 12, color: Colors.white60),
                                      ),
                                    ],
                                  ),
                                ),
                                TvButton(
                                  label: 'Edit',
                                  icon: Icons.edit_rounded,
                                  onPressed: () => showProfileDialog(context, existing: p),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, required this.profile, this.size = 32});
  final ProfileRow? profile;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = avatarOf(profile);
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: color.withValues(alpha: 0.25),
      child: Icon(icon, color: color, size: size * 0.6),
    );
  }
}

/// Add a player, or edit / remove [existing].
Future<void> showProfileDialog(BuildContext context, {ProfileRow? existing}) => showDialog<void>(
  context: context,
  builder: (_) => _ProfileDialog(existing: existing),
);

class _ProfileDialog extends StatefulWidget {
  const _ProfileDialog({this.existing});
  final ProfileRow? existing;

  @override
  State<_ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<_ProfileDialog> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late String _avatar = widget.existing?.avatar ?? 'gamepad';
  late String? _theme = widget.existing?.themeId;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final s = servicesOf(context);
    final problem = await s.profiles.nameProblem(_name.text, exceptId: widget.existing?.id);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    if (widget.existing == null) {
      await s.profiles.create(_name.text, avatar: _avatar, themeId: _theme);
    } else {
      await s.profiles.update(widget.existing!.id, name: _name.text, avatar: _avatar, themeId: _theme);
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final s = servicesOf(context);
    final p = widget.existing!;
    final sure = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Remove ${p.name}?'),
        content: const Text(
          'Their favourites and controller setup are removed. Their play history is kept without '
          'a name. Save files on your storage are not touched, and other players are not affected.',
        ),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
        ],
      ),
    );
    if (sure != true) return;
    final problem = await s.profiles.delete(p.id);
    if (!mounted) return;
    if (problem != null) {
      setState(() => _error = problem);
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = GameboxPalette.of(context);
    final editing = widget.existing != null;
    return AlertDialog(
      title: Text(editing ? 'Edit player' : 'Add a player'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _error!,
                    key: const ValueKey('profile-error'),
                    style: const TextStyle(color: Colors.orangeAccent),
                  ),
                ),
              TextField(
                key: const ValueKey('profile-name'),
                controller: _name,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: 12),
              const Text('Avatar', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in profileAvatars.entries)
                    TvFocusable(
                      borderRadius: 24,
                      color: _avatar == e.key ? palette.accent.withValues(alpha: 0.4) : null,
                      padding: const EdgeInsets.all(6),
                      onSelect: () => setState(() => _avatar = e.key),
                      child: Icon(e.value.$1, color: e.value.$2, size: 26),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              const Text('Theme', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in [null, ...AppThemeId.values])
                    TvFocusable(
                      borderRadius: 20,
                      color: _theme == t?.name ? palette.accent : null,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      onSelect: () => setState(() => _theme = t?.name),
                      child: Text(t?.label ?? 'Keep the current theme', style: const TextStyle(fontSize: 13)),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        if (editing && widget.existing!.id != defaultProfileId)
          TextButton(onPressed: _delete, child: const Text('Remove')),
        TextButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
