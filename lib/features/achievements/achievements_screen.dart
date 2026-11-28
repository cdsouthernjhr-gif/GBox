import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utilities/formatters.dart';
import '../../shared/widgets/tv_widgets.dart';
import 'achievement_service.dart';

/// The active player's achievements: milestones with progress, and goals
/// they set themselves.
class AchievementsScreen extends StatefulWidget {
  const AchievementsScreen({super.key});

  @override
  State<AchievementsScreen> createState() => _AchievementsScreenState();
}

class _AchievementsScreenState extends State<AchievementsScreen> {
  Future<(PlayerStats, Map<String, DateTime>)>? _data;
  final _goal = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _data ??= _load();
  }

  @override
  void dispose() {
    _goal.dispose();
    super.dispose();
  }

  Future<(PlayerStats, Map<String, DateTime>)> _load() async {
    final a = servicesOf(context).achievements;
    await a.evaluate();
    return (await a.stats(), await a.unlocked());
  }

  Future<void> _addGoal() async {
    final t = _goal.text.trim();
    if (t.isEmpty) return;
    await servicesOf(context).achievements.addGoal(t);
    _goal.clear();
  }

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
            title: 'Achievements · ${s.profiles.active.value?.name ?? ''}',
            subtitle: 'Kept on this device only. Play time is the time GAMEBOX was in the background while playing.',
            actions: [TvButton(label: 'Back', icon: Icons.arrow_back_rounded, onPressed: () => Navigator.pop(context))],
            child: FutureBuilder<(PlayerStats, Map<String, DateTime>)>(
              future: _data,
              builder: (context, snap) {
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final (stats, unlocked) = snap.data!;
                return ListView(
                  children: [
                    SectionHeader(
                      'Milestones',
                      subtitle:
                          '${unlocked.length} of ${achievements.length} unlocked · '
                          '${stats.gamesPlayed} games played · ${(stats.playSeconds / 3600).toStringAsFixed(1)} h',
                    ),
                    for (final a in achievements)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: TvFocusable(
                          key: ValueKey('achievement-${a.id}'),
                          scale: 1.01,
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Icon(
                                unlocked.containsKey(a.id) ? Icons.emoji_events_rounded : Icons.lock_outline_rounded,
                                color: unlocked.containsKey(a.id) ? palette.play : Colors.white38,
                                size: 30,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(a.title, style: const TextStyle(fontWeight: FontWeight.w800)),
                                    Text(
                                      unlocked.containsKey(a.id)
                                          ? '${a.description} · unlocked ${formatDateTime(unlocked[a.id]!)}'
                                          : a.description,
                                      style: const TextStyle(fontSize: 12, color: Colors.white60),
                                    ),
                                    const SizedBox(height: 6),
                                    LinearProgressIndicator(value: a.progress(stats), color: palette.focus),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 14),
                    const SectionHeader(
                      'My goals',
                      subtitle: 'Set your own, e.g. "Finish Alpha Quest", and tick them off',
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('goal-text'),
                            controller: _goal,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _addGoal(),
                            decoration: const InputDecoration(hintText: 'A new goal'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        TvButton(label: 'Add goal', icon: Icons.add_rounded, onPressed: _addGoal),
                      ],
                    ),
                    const SizedBox(height: 8),
                    StreamBuilder<List<CustomAchievementRow>>(
                      stream: s.achievements.watchGoals(),
                      builder: (context, snap) => Column(
                        children: [
                          for (final g in snap.data ?? const <CustomAchievementRow>[])
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: TvFocusable(
                                scale: 1.01,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                onSelect: () => s.achievements.setGoalDone(g.id, g.doneAt == null),
                                onLongPress: () => s.achievements.deleteGoal(g.id),
                                child: Row(
                                  children: [
                                    Icon(
                                      g.doneAt != null
                                          ? Icons.check_circle_rounded
                                          : Icons.radio_button_unchecked_rounded,
                                      color: g.doneAt != null ? palette.success : Colors.white54,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(child: Text(g.title)),
                                    if (g.doneAt != null)
                                      Text(
                                        formatDateTime(g.doneAt!),
                                        style: const TextStyle(fontSize: 12, color: Colors.white54),
                                      ),
                                    IconButton(
                                      tooltip: 'Remove goal',
                                      icon: const Icon(Icons.close_rounded, size: 18),
                                      onPressed: () => s.achievements.deleteGoal(g.id),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
