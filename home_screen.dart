import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../widgets/dialogs.dart';
import '../widgets/file_list_tab.dart';
import '../widgets/player_panel.dart';
import '../widgets/playlist_tab.dart';
import 'settings_sheet.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  final List<StreamSubscription<String>> _subs = [];

  /// 탭 개수(재생목록 수 + 파일 목록 1)가 바뀌면 컨트롤러를 새로 만든다
  TabController? _tabs;
  int _tabCount = 0;
  int _lastTab = 0;

  /// 다음 컨트롤러를 만들 때 선택할 탭 (재생목록 추가 직후 등)
  int? _pendingTab;

  /// 프로그램이 탭을 바꿀 때는 재생 전환을 하지 않음
  bool _suppressActivate = false;

  /// 앱 시작 후 마지막 재생 목록의 탭으로 한 번 이동했는지
  bool _initialTabSynced = false;

  @override
  void initState() {
    super.initState();
    final player = context.read<PlayerProvider>();
    final library = context.read<LibraryProvider>();
    _subs
      ..add(player.messageStream.listen(_showMessage))
      ..add(library.messageStream.listen(_showMessage));

    // Android: 처음 한 번 배터리 최적화 제외 안내 (재생 도중 멈춤 방지)
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!Platform.isAndroid || library.storage.batteryPrompted) return;
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted) return;
      await library.storage.setBatteryPrompted();
      if (!mounted) return;
      await showBatteryOptimizationDialog(context);
    });
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
      ));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _tabs?.removeListener(_onTabChanged);
    _tabs?.dispose();
    super.dispose();
  }

  // ───────────────────────── 탭 관리 ─────────────────────────

  TabController _controllerFor(int count) {
    final current = _tabs;
    if (current != null && _tabCount == count) return current;

    final wanted = _pendingTab ?? current?.index ?? 0;
    _pendingTab = null;
    final index = wanted.clamp(0, count - 1);

    final controller = TabController(length: count, vsync: this, initialIndex: index)
      ..addListener(_onTabChanged);
    _tabCount = count;
    _lastTab = index;
    _tabs = controller;

    // 이전 컨트롤러는 화면이 새 컨트롤러로 바뀐 다음 정리
    if (current != null) {
      current.removeListener(_onTabChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) => current.dispose());
    }
    return controller;
  }

  /// 사용자가 탭을 바꿨을 때: 그 목록의 마지막 곡·위치로 재생 전환
  void _onTabChanged() {
    final tabs = _tabs;
    if (tabs == null || tabs.indexIsChanging) return;
    if (tabs.index == _lastTab) return;
    _lastTab = tabs.index;
    if (_suppressActivate) return;

    final library = context.read<LibraryProvider>();
    final i = tabs.index;
    final listTab = i < library.playlistCount ? i : -1; // 마지막 탭 = 파일 목록
    context.read<PlayerProvider>().activateList(listTab);
  }

  /// 프로그램에서 탭 이동 (재생 전환 없이)
  void _selectTabSilently(int index) {
    final tabs = _tabs;
    if (tabs == null || index < 0 || index >= tabs.length || tabs.index == index) return;
    _suppressActivate = true;
    tabs.index = index;
    _lastTab = index;
    _suppressActivate = false;
  }

  /// 앱 시작 시 마지막으로 듣던 목록의 탭을 보여 준다
  void _syncInitialTab(PlayerProvider player, LibraryProvider library) {
    if (_initialTabSynced || !player.restored) return;
    _initialTabSynced = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tab = switch (player.source) {
        QueueSource.playlist => player.playlistIndex,
        QueueSource.folder => library.playlistCount,
        QueueSource.none => -1,
      };
      if (tab >= 0) _selectTabSilently(tab);
    });
  }

  Future<void> _addPlaylist() async {
    final library = context.read<LibraryProvider>();
    if (!library.canAddPlaylist) {
      _showMessage('재생목록은 최대 ${LibraryProvider.maxPlaylists}개까지 만들 수 있습니다.');
      return;
    }
    final name = await showNewPlaylistDialog(context);
    if (name == null || !mounted) return;
    final index = library.addPlaylist(name);
    if (index < 0) return;
    setState(() => _pendingTab = index); // 새 탭으로 이동 (빈 목록이라 재생은 바뀌지 않음)
  }

  @override
  Widget build(BuildContext context) {
    final initializing = context.select<LibraryProvider, bool>((l) => l.initializing);
    // 이름 목록을 문자열 하나로 비교해, 재생목록 이름/개수가 바뀔 때만 다시 그림
    final namesKey =
        context.select<LibraryProvider, String>((l) => l.playlistNames.join('\u0001'));
    final playlistNames = namesKey.split('\u0001');
    final player = context.watch<PlayerProvider>();
    final library = context.read<LibraryProvider>();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final count = playlistNames.length;
    final tabs = _controllerFor(count + 1);
    if (!initializing) _syncInitialTab(player, library);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Icon(Icons.graphic_eq_rounded, color: cs.primary),
            const SizedBox(width: 8),
            const Flexible(
              child: Text(
                'hagio Audio Player',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '앱 정보',
            icon: const Icon(Icons.info_outline_rounded),
            onPressed: () => showAppInfoDialog(context),
          ),
          IconButton(
            tooltip: '환경 설정',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => showSettingsSheet(context),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: initializing
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('재생목록을 불러오는 중...'),
                ],
              ),
            )
          : SafeArea(
              top: false,
              child: LayoutBuilder(
                builder: (context, constraints) => Column(
                  children: [
                    // 메인 플레이어: 화면이 작으면 내부 스크롤 (오버플로우 방지)
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: constraints.maxHeight * 0.6),
                      child: const SingleChildScrollView(child: PlayerPanel()),
                    ),
                    // 탭: 선택된 탭은 '채워진 색 배경'으로 표시 (재생 슬라이더와 구분)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 4, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: TabBar(
                              controller: tabs,
                              isScrollable: true,
                              tabAlignment: TabAlignment.start,
                              dividerColor: Colors.transparent,
                              indicatorSize: TabBarIndicatorSize.tab,
                              indicatorPadding: const EdgeInsets.symmetric(vertical: 6),
                              indicator: BoxDecoration(
                                color: cs.primary,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              labelColor: cs.onPrimary,
                              unselectedLabelColor: cs.onSurfaceVariant,
                              labelStyle: const TextStyle(fontWeight: FontWeight.w700),
                              labelPadding: const EdgeInsets.symmetric(horizontal: 14),
                              splashBorderRadius: BorderRadius.circular(12),
                              overlayColor: WidgetStateProperty.all(Colors.transparent),
                              tabs: [
                                for (var i = 0; i < count; i++)
                                  _PlaylistTabLabel(index: i, name: playlistNames[i]),
                                const Tab(
                                  height: 44,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.folder_rounded, size: 16),
                                      SizedBox(width: 4),
                                      Text('파일 목록'),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: '재생목록 추가',
                            icon: const Icon(Icons.playlist_add_rounded),
                            onPressed: _addPlaylist,
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: TabBarView(
                        controller: tabs,
                        children: [
                          for (var i = 0; i < count; i++)
                            PlaylistTab(
                              key: ValueKey(library.playlistIdAt(i)),
                              index: i,
                              onGoToFiles: () => tabs.animateTo(count),
                            ),
                          const FileListTab(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// 재생목록 탭 제목 (길게 누르면 이름 편집)
class _PlaylistTabLabel extends StatelessWidget {
  const _PlaylistTabLabel({required this.index, required this.name});

  final int index;
  final String name;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: () => showRenamePlaylistDialog(context, index),
      child: Tab(
        height: 44,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 140),
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}
