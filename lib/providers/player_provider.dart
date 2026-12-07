import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';

import '../models/player_settings.dart';
import '../models/playlist.dart';
import '../models/track.dart';
import '../services/audio_handler.dart';
import '../services/storage_service.dart';
import 'library_provider.dart';

/// 현재 재생 큐가 어디에서 왔는지
enum QueueSource { none, playlist, folder }

/// 재생 제어, 재생 설정(반복/셔플/배속/음량), 취침 타이머,
/// 재생목록 선택 상태에 따른 큐 동기화, 마지막 재생 위치 저장/복원,
/// 목록(재생목록/파일 목록)별 이어 듣기를 담당.
class PlayerProvider extends ChangeNotifier with WidgetsBindingObserver {
  PlayerProvider({
    required this.handler,
    required this.library,
    required this.storage,
  }) {
    _subs.add(handler.currentTrackStream.listen((t) {
      _current = t;
      // 곡이 바뀐 순간에는 플레이어가 아직 이전 곡의 위치를 갖고 있으므로 0으로 저장
      _savePlayback(force: true, position: Duration.zero);
      notifyListeners();
    }));
    _subs.add(handler.completedStream
        .listen((t) => library.incrementPlayCount(t.path)));
    _subs.add(handler.errorStream.listen(_messageCtrl.add));
    _subs.add(handler.pausedAtEndStream.listen((t) {
      _messageCtrl.add(
          '반복 끄기 상태라 다음 곡${t == null ? '' : '(${t.title})'}에서 일시정지했습니다. '
          '계속 재생하려면 반복을 "전체"로 바꾸세요.');
    }));
    _subs.add(handler.settingsChangedStream.listen((_) {
      _repeat = handler.repeatSetting;
      _shuffle = handler.shuffleEnabled;
      storage.saveRepeat(_repeat);
      storage.saveShuffle(_shuffle);
      notifyListeners();
    }));
    _subs.add(handler.player.playingStream.listen((playing) {
      if (!playing) _savePlayback(force: true);
    }));
    _subs.add(handler.player.positionStream.listen((_) => _savePlayback()));

    library.addListener(_onLibraryChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  final HagioAudioHandler handler;
  final LibraryProvider library;
  final StorageService storage;

  final List<StreamSubscription<dynamic>> _subs = [];
  final _messageCtrl = StreamController<String>.broadcast();

  QueueSource _source = QueueSource.none;
  /// 재생 중인 재생목록의 고유 id (재생목록이 추가/삭제돼도 유지)
  String? _playlistId;

  /// 목록 전환·복원으로 곡을 불러오는 동안에는 위치를 저장하지 않는다
  /// (불러오는 순간의 0초가 저장된 위치를 덮어쓰지 않도록)
  bool _loadingResume = false;
  bool _switchOnTab = true;
  Track? _current;
  RepeatModeSetting _repeat = RepeatModeSetting.off;
  bool _shuffle = false;
  double _speed = 1.0;
  double _volume = 1.0;

  DateTime? _sleepEndsAt;
  Duration? _sleepRemaining;
  Timer? _sleepTimer;

  int _queueSignature = 0;
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);

  /// 이번 실행에서 알림 권한을 이미 확인했는지
  bool _notificationChecked = false;

  /// 복원이 끝나기 전에는 저장하지 않는다.
  /// (앱 시작 직후 '재생 안 함' 상태가 저장된 위치를 덮어쓰는 문제 방지)
  bool _restored = false;

  // ───────────────────────── getter ─────────────────────────

  Track? get currentTrack => _current;
  QueueSource get source => _source;
  /// 재생 중인 재생목록의 탭 번호. 재생목록이 아니거나 삭제됐으면 -1
  int get playlistIndex =>
      _source == QueueSource.playlist ? library.indexOfPlaylist(_playlistId) : -1;

  /// 현재 재생 중인 목록 이름 (재생목록 이름 / '파일 목록')
  String? get sourceName {
    switch (_source) {
      case QueueSource.playlist:
        final i = playlistIndex;
        return i < 0 ? null : library.playlistName(i);
      case QueueSource.folder:
        return '파일 목록';
      case QueueSource.none:
        return null;
    }
  }

  /// 탭을 바꾸면 그 목록의 마지막 곡·위치로 재생을 전환
  bool get switchOnTab => _switchOnTab;

  /// 앱 시작 시 마지막 재생 상태 복원이 끝났는지
  bool get restored => _restored;
  RepeatModeSetting get repeat => _repeat;
  bool get shuffle => _shuffle;
  double get speed => _speed;
  double get volume => _volume;
  Duration? get sleepRemaining => _sleepRemaining;
  bool get sleepTimerActive => _sleepEndsAt != null;
  int get queueLength => handler.queueTracks.length;

  /// 재생목록에서 다중 선택된 곡만으로 큐가 구성되어 있는가
  bool get isSelectionQueue {
    final i = playlistIndex;
    return i >= 0 && library.hasPlaylistSelection(i);
  }

  /// 현재 선택 곡 큐의 곡 수 (선택 큐가 아니면 0)
  int get selectionCount {
    final i = playlistIndex;
    return i < 0 ? 0 : library.playlistSelection(i).length;
  }

  Stream<Duration> get positionStream => handler.player.positionStream;
  Stream<Duration?> get durationStream => handler.player.durationStream;
  Stream<PlayerState> get playerStateStream => handler.player.playerStateStream;

  /// 사용자 안내 메시지 (SnackBar)
  Stream<String> get messageStream => _messageCtrl.stream;

  String get _sourceKey => switch (_source) {
        QueueSource.playlist => 'playlist:$_playlistId',
        QueueSource.folder => 'folder',
        QueueSource.none => 'none',
      };

  // ───────────────────────── 초기화 / 복원 ─────────────────────────

  Future<void> init() async {
    try {
      _repeat = storage.loadRepeat();
      _shuffle = storage.loadShuffle();
      _speed = storage.loadSpeed();
      _volume = storage.loadVolume();
      _switchOnTab = storage.switchOnTab;

      await handler.setRepeatSetting(_repeat);
      await handler.setShuffleEnabled(_shuffle);
      await handler.setSpeed(_speed);
      await handler.setVolume(_volume);
      notifyListeners();

      await _restoreLastPlayback();
    } catch (e) {
      debugPrint('restore failed: $e');
    } finally {
      _restored = true;
      notifyListeners();
    }
  }

  /// 마지막으로 듣던 목록의 곡을 마지막 위치에서 일시정지 상태로 불러온다.
  /// ▶ 를 누르면 그 위치부터 이어서 재생된다.
  Future<void> _restoreLastPlayback() async {
    final lastPath = storage.loadLastTrackPath();
    if (lastPath == null) return;

    // 1) 저장된 출처(재생목록 id / 파일 목록)에서 먼저 찾기
    final sourceKey = storage.loadLastSource() ?? '';
    int? tab; // 재생목록 탭 번호, 파일 목록이면 -1
    if (sourceKey.startsWith('playlist:')) {
      final i = library.indexOfPlaylist(sourceKey.substring('playlist:'.length));
      if (i >= 0 && library.isInPlaylist(i, lastPath)) tab = i;
    } else if (sourceKey == 'folder' &&
        library.sortedFolderTracks.any((t) => t.path == lastPath)) {
      tab = -1;
    }

    // 2) 못 찾으면 다른 재생목록 → 파일 목록 순서로 찾기
    if (tab == null) {
      final inLists = library.playlistsContaining(lastPath);
      if (inLists.isNotEmpty) {
        tab = inLists.first;
      } else if (library.sortedFolderTracks.any((t) => t.path == lastPath)) {
        tab = -1;
      }
    }
    if (tab == null) return;

    await _loadListAt(
      tab,
      resume: ResumePoint(path: lastPath, position: storage.loadLastPosition()),
      autoplay: false,
    );
  }

  /// [tab] 번 목록(재생목록 탭 번호, 파일 목록은 -1)을 큐로 만들고
  /// [resume] 곡·위치(없으면 그 목록의 첫 곡 0초)부터 불러온다.
  /// 반환: 불러왔으면 true (목록이 비어 있으면 false)
  Future<bool> _loadListAt(int tab, {ResumePoint? resume, required bool autoplay}) async {
    final source = tab < 0 ? QueueSource.folder : QueueSource.playlist;
    final queue = _queueFor(source, tab);
    final all = tab < 0 ? library.sortedFolderTracks : library.sortedPlaylist(tab);
    if (all.isEmpty) return false;

    // 마지막 곡: 선택 큐에 없으면 전체 목록에서 찾음 (그 곡을 먼저 재생하고 다음 곡부터 큐)
    Track? start;
    var position = Duration.zero;
    if (resume != null) {
      start = all.where((t) => t.path == resume.path).firstOrNull;
      if (start != null) position = resume.position;
    }
    start ??= queue.isNotEmpty ? queue.first : all.first;

    _source = source;
    _playlistId = tab < 0 ? null : library.playlistIdAt(tab);
    _queueSignature = _signature(queue);

    _loadingResume = true;
    try {
      await handler.playQueue(queue, start: start, autoplay: autoplay, position: position);
    } finally {
      _loadingResume = false;
    }
    _savePlayback(force: true);
    notifyListeners();
    return true;
  }

  /// 탭(목록)이 바뀌었을 때 호출. [tab]: 재생목록 탭 번호, 파일 목록이면 -1.
  /// 그 목록에서 마지막으로 재생한 곡의 마지막 위치로 전환한다.
  /// 재생 중이었으면 이어서 재생하고, 일시정지 상태였으면 일시정지 상태로 준비만 한다.
  Future<void> activateList(int tab) async {
    if (!_switchOnTab || !_restored) return;
    final key = tab < 0 ? 'folder' : 'playlist:${library.playlistIdAt(tab)}';
    if (key == _sourceKey) return; // 이미 그 목록을 재생 중

    final p = handler.player;
    final wasPlaying = p.playing && p.processingState != ProcessingState.completed;

    _savePlayback(force: true); // 떠나는 목록의 현재 위치 저장
    final loaded = await _loadListAt(
      tab,
      resume: storage.loadResumePoint(key),
      autoplay: wasPlaying,
    );
    if (loaded && tab >= 0) await _checkNotificationPermission();
  }

  Future<void> setSwitchOnTab(bool value) async {
    _switchOnTab = value;
    notifyListeners();
    await storage.setSwitchOnTab(value);
  }

  // ───────────────────────── 큐 구성 ─────────────────────────

  List<Track> _queueFor(QueueSource source, int index) => switch (source) {
        QueueSource.playlist => index < 0 || index >= library.playlistCount
            ? const <Track>[]
            : library.hasPlaylistSelection(index)
                ? library.selectedPlaylistTracks(index)
                : library.sortedPlaylist(index),
        QueueSource.folder => library.sortedFolderTracks,
        QueueSource.none => const <Track>[],
      };

  int _signature(List<Track> queue) => Object.hashAll(queue.map((t) => t.path));

  /// 재생목록 정렬/선택/편집이 바뀌면 재생 중인 곡은 유지한 채 큐만 갱신.
  /// 선택이 모두 해제되면 자동으로 전체 재생목록 큐로 돌아간다.
  void _onLibraryChanged() {
    if (_source == QueueSource.none) return;
    if (_source == QueueSource.playlist && playlistIndex < 0) {
      // 재생 중이던 재생목록이 삭제됨: 지금 곡은 계속 재생하고 출처만 해제
      _source = QueueSource.none;
      _playlistId = null;
      notifyListeners();
      return;
    }
    final queue = _queueFor(_source, playlistIndex);
    final sig = _signature(queue);
    if (sig == _queueSignature) {
      notifyListeners(); // 재생목록 이름 변경 등 표시만 갱신
      return;
    }
    _queueSignature = sig;
    handler.syncQueue(queue);
    notifyListeners();
  }

  /// 재생을 시작하기 전에 한 번, 알림 권한을 확인/요청한다.
  /// (미디어 알림이 떠야 잠금화면 컨트롤·차량 연동·백그라운드 유지가 동작)
  Future<void> _checkNotificationPermission() async {
    if (_notificationChecked) return;
    _notificationChecked = true;
    try {
      final ok = await library.permissions.ensureNotificationPermission();
      if (!ok) {
        _messageCtrl.add('알림 권한이 꺼져 있어 잠금화면·알림창 컨트롤과 차량 연동이 '
            '동작하지 않을 수 있습니다. 환경 설정에서 허용해 주세요.');
      }
    } catch (e) {
      debugPrint('notification permission check failed: $e');
    }
  }

  Future<void> _startQueue(QueueSource source, {int index = 0, Track? start}) async {
    await _checkNotificationPermission();
    final queue = _queueFor(source, index);
    if (queue.isEmpty && start == null) {
      _messageCtrl.add('재생할 곡이 없습니다.');
      return;
    }
    _source = source;
    _playlistId = source == QueueSource.playlist ? library.playlistIdAt(index) : null;
    _queueSignature = _signature(queue);
    await handler.playQueue(queue, start: start);
    notifyListeners();
  }

  /// [index]번 재생목록의 곡 탭 → 그 재생목록(또는 선택 곡) 큐로 재생
  Future<void> playFromPlaylist(int index, Track track) =>
      _startQueue(QueueSource.playlist, index: index, start: track);

  /// [index]번 재생목록의 선택 곡(없으면 전체)을 처음부터 재생
  Future<void> playPlaylist(int index) =>
      _startQueue(QueueSource.playlist, index: index);

  /// 파일 목록의 곡 탭 → 폴더 전체를 큐로 재생
  Future<void> playFromFolder(Track track) =>
      _startQueue(QueueSource.folder, start: track);

  // ───────────────────────── 재생 제어 ─────────────────────────

  Future<void> togglePlayPause() async {
    if (handler.currentTrack == null) {
      for (var i = 0; i < library.playlistCount; i++) {
        if (library.playlistTracks(i).isNotEmpty) {
          await playPlaylist(i);
          return;
        }
      }
      if (library.sortedFolderTracks.isNotEmpty) {
        await _startQueue(QueueSource.folder);
      } else {
        _messageCtrl.add('재생할 곡이 없습니다. 파일 목록에서 폴더를 선택해 주세요.');
      }
      return;
    }
    final p = handler.player;
    if (p.playing && p.processingState != ProcessingState.completed) {
      await handler.pause();
    } else {
      await _checkNotificationPermission();
      await handler.play();
    }
  }

  Future<void> next() => handler.skipToNext();

  Future<void> previous() => handler.skipToPrevious();

  Future<void> seek(Duration position) async {
    await handler.seek(position);
    _savePlayback(force: true);
  }

  Future<void> seekRelative(int seconds) =>
      handler.seekRelative(Duration(seconds: seconds));

  // ───────────────────────── 배속 ─────────────────────────

  Future<void> setSpeed(double speed) async {
    _speed = speed;
    notifyListeners();
    await handler.setSpeed(speed);
    await storage.saveSpeed(speed);
  }

  /// 0.8 → 1.0 → 1.25 → 1.5 → 2.0 → 0.8 ...
  Future<void> cycleSpeed() {
    final idx = kSpeedOptions.indexOf(_speed);
    final next = kSpeedOptions[(idx + 1) % kSpeedOptions.length];
    return setSpeed(next);
  }

  // ───────────────────────── 반복 / 셔플 ─────────────────────────

  Future<void> setRepeat(RepeatModeSetting mode) async {
    _repeat = mode;
    notifyListeners();
    await handler.setRepeatSetting(mode);
    await storage.saveRepeat(mode);
  }

  Future<void> cycleRepeat() => setRepeat(_repeat.next);

  Future<void> setShuffle(bool enabled) async {
    _shuffle = enabled;
    notifyListeners();
    await handler.setShuffleEnabled(enabled);
    await storage.saveShuffle(enabled);
  }

  Future<void> toggleShuffle() => setShuffle(!_shuffle);

  // ───────────────────────── 음량 ─────────────────────────

  /// 드래그 중에는 persist=false, 손을 뗄 때 persist=true
  Future<void> setVolume(double volume, {bool persist = false}) async {
    _volume = volume.clamp(0.0, 1.0);
    notifyListeners();
    await handler.setVolume(_volume);
    if (persist) await storage.saveVolume(_volume);
  }

  // ───────────────────────── 취침 타이머 ─────────────────────────
  // 사용자가 15/30/60분을 직접 고를 때만 동작한다. (앱 재시작 시 저장/복원하지 않음)

  void startSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    _sleepEndsAt = DateTime.now().add(Duration(minutes: minutes));
    _sleepRemaining = Duration(minutes: minutes);
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (_) => _tickSleep());
    _messageCtrl.add('$minutes분 후 재생이 일시정지됩니다.');
    notifyListeners();
  }

  void cancelSleepTimer({bool notify = true}) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepEndsAt = null;
    _sleepRemaining = null;
    if (notify) notifyListeners();
  }

  void _tickSleep() {
    final end = _sleepEndsAt;
    if (end == null) return;
    final remaining = end.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      cancelSleepTimer();
      handler.pause();
      _messageCtrl.add('취침 타이머가 끝나 재생을 일시정지했습니다.');
      return;
    }
    _sleepRemaining = remaining;
    notifyListeners();
  }

  // ───────────────────────── 저장 ─────────────────────────

  void _savePlayback({bool force = false, Duration? position}) {
    if (!_restored || _loadingResume) return;
    final current = _current;
    if (current == null) return; // 재생 정보가 없으면 기존 저장값 유지
    final now = DateTime.now();
    if (!force && now.difference(_lastSave) < const Duration(seconds: 3)) return;
    _lastSave = now;
    final pos = position ?? handler.player.position;
    storage.saveLastPlayback(trackPath: current.path, position: pos, source: _sourceKey);
    // 목록별 이어 듣기 위치
    if (_source != QueueSource.none) {
      storage.saveResumePoint(_sourceKey, current.path, pos);
    }
  }

  /// 앱이 백그라운드로 가거나 종료될 때 즉시 저장
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _savePlayback(force: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    library.removeListener(_onLibraryChanged);
    for (final s in _subs) {
      s.cancel();
    }
    _sleepTimer?.cancel();
    _messageCtrl.close();
    super.dispose();
  }
}
