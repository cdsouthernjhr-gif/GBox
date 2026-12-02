import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/constants/console_catalog.dart';
import '../../core/database/app_database.dart';
import '../../core/rom/scan_planner.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utilities/formatters.dart';
import '../../data/repositories/settings_repository.dart';
import '../../shared/widgets/tv_widgets.dart';
import '../rom_manager/rom_library_service.dart';
import 'library_screens.dart';

/// GAMES: every game in the offline library, with search, console filter,
/// favourites/missing filters, sorting (title, recently played, recently
/// added), folder scan and manual import.
class MyGamesScreen extends StatefulWidget {
  const MyGamesScreen({super.key, this.initialConsole});

  /// Console filter to start with (a system chosen on HOME).
  final String? initialConsole;

  @override
  State<MyGamesScreen> createState() => _MyGamesScreenState();
}

class _MyGamesScreenState extends State<MyGamesScreen> {
  final _search = TextEditingController();
  String _query = '';
  late String? _console = widget.initialConsole;
  bool _favoritesOnly = false;
  bool _missingOnly = false;
  GameSort? _sort;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _sortKey(GameSort s) => switch (s) {
    GameSort.title => 'title',
    GameSort.recentlyPlayed => 'recentlyPlayed',
    GameSort.recentlyAdded => 'recentlyAdded',
  };

  String _sortLabel(GameSort s) => switch (s) {
    GameSort.title => 'Sort: Title',
    GameSort.recentlyPlayed => 'Sort: Recently played',
    GameSort.recentlyAdded => 'Sort: Recently added',
  };

  void _setSort(GameSort next) {
    setState(() => _sort = next);
    servicesOf(context).settings.set(SettingsKeys.gameSort, next.name);
  }

  @override
  Widget build(BuildContext context) {
    final s = servicesOf(context);
    final sort = _sort ?? s.settings.state.value.gameSort;
    final short = isShortScreen(context);
    final actions = <Widget>[
      TvButton(label: 'Import files', icon: Icons.file_open_rounded, onPressed: () => importFiles(context)),
      ValueListenableBuilder<ScanProgress>(
        valueListenable: s.library.progress,
        builder: (_, p, _) => TvButton(
          label: p.running ? 'Scanning…' : 'Scan folders',
          icon: Icons.manage_search_rounded,
          onPressed: p.running ? null : () => s.library.scanAll(),
        ),
      ),
    ];
    final search = TextField(
      controller: _search,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        isDense: true,
        prefixIcon: const Icon(Icons.search_rounded),
        hintText: 'Search games',
        filled: true,
        fillColor: GameboxPalette.of(context).card,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
      ),
      onChanged: (v) => setState(() => _query = v),
    );
    final consoles = StreamBuilder<Map<String, int>>(
      stream: s.db.watchGameCountsByConsole(),
      builder: (context, snap) {
        final counts = snap.data ?? const {};
        if (counts.isEmpty) return const SizedBox.shrink();
        return SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _Chip(
                label: 'All (${counts.values.fold(0, (a, b) => a + b)})',
                selected: _console == null,
                onSelect: () => setState(() => _console = null),
              ),
              for (final c in allConsoles)
                if (counts[c.id] != null)
                  _Chip(
                    label: '${c.name} (${counts[c.id]})',
                    selected: _console == c.id,
                    onSelect: () => setState(() => _console = c.id),
                  ),
            ],
          ),
        );
      },
    );
    final empty = EmptyState(
      icon: Icons.sports_esports_outlined,
      title: _query.isNotEmpty || _favoritesOnly || _missingOnly || _console != null
          ? 'No games match'
          : 'No games in your library yet',
      message:
          'Open "Set up GAMEBOX" on HOME: find the games already on this device, or copy games into '
          'Internal storage/ROMs/<system> (nes, snes, gba, psx, …). You can also use "Import files".',
    );
    final library = s.db.watchLibrary(
      query: _query,
      consoleId: _console,
      favoritesOnly: _favoritesOnly,
      missingOnly: _missingOnly,
      sort: _sortKey(sort),
    );

    if (short) {
      // Phones held sideways: one filter button, a small scan note, and the
      // whole header scrolls away with the games.
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
        child: GameGrid(
          stream: library,
          empty: empty,
          header: [
            PageHeader(title: 'Games', actions: actions),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: search),
              const SizedBox(width: 6),
              _FilterButton(
                sort: sort,
                favoritesOnly: _favoritesOnly,
                missingOnly: _missingOnly,
                onSort: _setSort,
                onFavorites: () => setState(() => _favoritesOnly = !_favoritesOnly),
                onMissing: () => setState(() => _missingOnly = !_missingOnly),
              ),
            ]),
            const SizedBox(height: 6),
            consoles,
            const ScanStatusBanner(compact: true),
          ],
        ),
      );
    }

    return PageFrame(
      title: 'Games',
      subtitle: 'Your local library — available offline',
      actions: actions,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              // The filters go under the search box on narrow screens (phones).
              final filters = <Widget>[
                _Chip(
                  label: _sortLabel(sort),
                  onSelect: () => _setSort(GameSort.values[(sort.index + 1) % GameSort.values.length]),
                ),
                _Chip(
                  label: 'Favourites',
                  selected: _favoritesOnly,
                  onSelect: () => setState(() => _favoritesOnly = !_favoritesOnly),
                ),
                _Chip(
                  label: 'Missing',
                  selected: _missingOnly,
                  onSelect: () => setState(() => _missingOnly = !_missingOnly),
                ),
              ];
              if (box.maxWidth < 600) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    search,
                    const SizedBox(height: 6),
                    Wrap(children: filters),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: search),
                  const SizedBox(width: 10),
                  ...filters,
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          consoles,
          const ScanStatusBanner(),
          Expanded(child: GameGrid(stream: library, empty: empty)),
        ],
      ),
    );
  }
}

/// Sort, Favourites and Missing in one button (short screens). Highlighted
/// while anything other than the default is chosen.
class _FilterButton extends StatelessWidget {
  const _FilterButton({
    required this.sort,
    required this.favoritesOnly,
    required this.missingOnly,
    required this.onSort,
    required this.onFavorites,
    required this.onMissing,
  });
  final GameSort sort;
  final bool favoritesOnly;
  final bool missingOnly;
  final void Function(GameSort) onSort;
  final VoidCallback onFavorites;
  final VoidCallback onMissing;

  static const _sortNames = {
    GameSort.title: 'Sort by title',
    GameSort.recentlyPlayed: 'Recently played first',
    GameSort.recentlyAdded: 'Recently added first',
  };

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final at = box.localToGlobal(Offset(0, box.size.height), ancestor: overlay);
    final picked = await showMenu<Object>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, overlay.size.width - at.dx - box.size.width, 0),
      items: [
        for (final g in GameSort.values)
          CheckedPopupMenuItem<Object>(value: g, checked: g == sort, child: Text(_sortNames[g]!)),
        const PopupMenuDivider(),
        CheckedPopupMenuItem<Object>(value: 'favorites', checked: favoritesOnly, child: const Text('Favourites only')),
        CheckedPopupMenuItem<Object>(value: 'missing', checked: missingOnly, child: const Text('Missing only')),
      ],
    );
    switch (picked) {
      case GameSort g:
        onSort(g);
      case 'favorites':
        onFavorites();
      case 'missing':
        onMissing();
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = sort != GameSort.title || favoritesOnly || missingOnly;
    return Tooltip(
      message: 'Sort and filter',
      child: TvFocusable(
        key: const ValueKey('games-filter'),
        borderRadius: 24,
        scale: 1.05,
        semanticLabel: 'Sort and filter',
        color: active ? GameboxPalette.of(context).accent : GameboxPalette.of(context).card,
        padding: const EdgeInsets.all(10),
        onSelect: () => _open(context),
        child: const Icon(Icons.tune_rounded, size: 22),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.onSelect, this.selected = false});
  final String label;
  final VoidCallback onSelect;
  final bool selected;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 8, bottom: 6),
    child: TvFocusable(
      borderRadius: 24,
      scale: 1.05,
      color: selected ? GameboxPalette.of(context).accent : null,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      onSelect: onSelect,
      child: Text(label, style: Theme.of(context).textTheme.labelLarge),
    ),
  );
}

/// Progress of the running scan, or a summary of the last one.
class ScanStatusBanner extends StatelessWidget {
  const ScanStatusBanner({super.key, this.compact = false});

  /// One short line, and only while scanning or when something needs
  /// attention (missing or unrecognised files, unavailable folders).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final s = servicesOf(context);
    final palette = GameboxPalette.of(context);
    return ValueListenableBuilder<ScanProgress>(
      valueListenable: s.library.progress,
      builder: (context, p, _) {
        if (!p.running && p.finishedAt == null) return const SizedBox.shrink();
        final unavailable = p.results.where((r) => !r.available).toList();
        if (compact) {
          final notes = [
            if (p.totalMissing > 0) '${p.totalMissing} missing',
            if (p.totalUnresolved > 0) '${p.totalUnresolved} not recognised',
            if (unavailable.isNotEmpty) '${unavailable.length} folder(s) unavailable',
          ];
          if (!p.running && notes.isEmpty) return const SizedBox.shrink();
          return Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 8, bottom: 6),
              child: TvFocusable(
                key: const ValueKey('scan-note'),
                scale: 1.03,
                borderRadius: 20,
                color: palette.surface,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                onSelect: p.running ? null : () => showScanDetails(context, p),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (p.running)
                    const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2))
                  else
                    Icon(Icons.warning_amber_rounded, size: 16, color: palette.warning),
                  const SizedBox(width: 6),
                  Text(p.running ? 'Scanning…' : notes.join(' · '), style: const TextStyle(fontSize: 12)),
                ]),
              ),
            ),
          );
        }
        final text = p.running
            ? '${p.stage}${p.current != null ? ': ${p.current}' : ''}…'
            : 'Last scan ${formatRelative(p.finishedAt)}: ${p.totalImported} added, '
                  '${p.totalMissing} missing, ${p.totalUnresolved} not recognised'
                  '${unavailable.isEmpty ? '' : ', ${unavailable.length} folder(s) unavailable'}';
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TvFocusable(
            scale: 1.0,
            color: palette.surface,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            onSelect: p.running ? null : () => showScanDetails(context, p),
            child: Row(
              children: [
                if (p.running)
                  const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  Icon(Icons.info_outline_rounded, size: 18, color: palette.focus),
                const SizedBox(width: 10),
                Expanded(child: Text(text, style: const TextStyle(fontSize: 12.5))),
                if (!p.running) const Text('Details', style: TextStyle(fontSize: 12, color: Colors.white54)),
              ],
            ),
          ),
        );
      },
    );
  }
}

void showScanDetails(BuildContext context, ScanProgress p) {
  showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Library scan'),
      content: SizedBox(
        width: 560,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final r in p.results) ...[
              Text(r.root.label, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(
                r.available
                    ? '${r.filesSeen} files · ${r.imported} added · ${r.alreadyKnown} already in library · '
                          '${r.missing} missing${r.truncated ? ' · stopped at file limit' : ''}'
                    : 'Unavailable: ${r.error ?? 'unknown reason'} (files were not marked missing)',
                style: const TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
              if (r.unresolved.isNotEmpty)
                Text(
                  'Not recognised (put them in a console folder, or use Import files and choose '
                  'the console): ${r.unresolved.take(8).map((u) => u.displayPath).join(', ')}'
                  '${r.unresolved.length > 8 ? ' … (+${r.unresolved.length - 8})' : ''}',
                  style: const TextStyle(color: Colors.orangeAccent, fontSize: 12),
                ),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ),
      actions: [TextButton(autofocus: true, onPressed: () => Navigator.pop(c), child: const Text('Close'))],
    ),
  );
}

/// Manual ROM import via the system file picker.
Future<void> importFiles(BuildContext context) async {
  final s = servicesOf(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    final uris = await s.gateway.pickFiles();
    if (uris.isEmpty) return;
    final r = await s.library.importPicked(uris);
    var imported = r.imported;
    if (r.needsConsole.isNotEmpty && context.mounted) {
      final consoleId = await chooseConsole(context, r.needsConsole);
      if (consoleId != null) imported += await s.library.importWithConsole(r.needsConsole, consoleId);
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '$imported game(s) added'
          '${r.alreadyKnown > 0 ? ', ${r.alreadyKnown} already in library' : ''}.',
        ),
      ),
    );
  } on PlatformException catch (e) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          e.code == 'saf_unavailable'
              ? 'This device has no system file picker. Copy games into the ROMs/<system> folders instead (see SETTINGS → Storage).'
              : 'Import failed: ${e.message}',
        ),
      ),
    );
  }
}

Future<String?> chooseConsole(BuildContext context, List<ScannedEntry> files) {
  final ext = files.map((f) => f.extension).toSet();
  final candidates = allConsoles.where((c) => c.extensions.any(ext.contains)).toList();
  final list = candidates.isEmpty ? allConsoles : candidates;
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Which console are these for?'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              files.take(4).map((f) => f.name).join('\n') + (files.length > 4 ? '\n…' : ''),
              style: const TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (i, con) in list.indexed)
                  TvButton(label: con.name, autofocus: i == 0, onPressed: () => Navigator.pop(c, con.id)),
              ],
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Skip'))],
    ),
  );
}

/// Used by tests and the game detail page.
String headerLabel(GameFileRow f) => switch (f.headerStatus) {
  'valid' => 'Header OK',
  'invalid' => 'Header INVALID',
  'notChecked' => 'Header not checkable',
  _ => 'Not verified yet',
};
