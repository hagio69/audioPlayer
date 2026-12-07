import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/player_settings.dart';
import '../models/playlist.dart';
import '../models/track.dart';
import '../utils/sort_option.dart';

/// shared_preferences 기반 로컬 상태 저장소.
///
/// iOS는 앱 업데이트/재설치 시 앱 컨테이너 경로(UUID)가 바뀌므로
/// 앱 Documents 폴더 아래 경로는 '@docs/상대경로' 형태로 저장했다가 복원한다.
class StorageService {
  StorageService._(this._prefs, this._docsDir);

  static Future<StorageService> create() async {
    final prefs = await SharedPreferences.getInstance();
    final docs = await getApplicationDocumentsDirectory();
    return StorageService._(prefs, docs.path);
  }

  final SharedPreferences _prefs;
  final String _docsDir;

  static const _docsToken = '@docs';

  static const _kPlaylists = 'playlists_v2';
  static const _kLegacyPlaylist = 'playlist_v1';
  static const _kLegacyPlaylistSort = 'playlist_sort';
  static const _kPlayCounts = 'play_counts_v1';
  static const _kRepeat = 'repeat_mode';
  static const _kShuffle = 'shuffle';
  static const _kSpeed = 'speed';
  static const _kVolume = 'volume';
  static const _kLastFolder = 'last_folder';
  static const _kFolderSort = 'folder_sort';
  static const _kLastTrack = 'last_track_path';
  static const _kLastPosition = 'last_position_ms';
  static const _kLastSource = 'last_source';
  static const _kBatteryPrompted = 'battery_prompted';
  static const _kResumePoints = 'resume_points_v1';
  static const _kSwitchOnTab = 'switch_on_tab';

  /// 앱 Documents 폴더 (iOS: 파일 앱에서 보이는 앱 폴더)
  String get documentsDir => _docsDir;

  // ───────────────────────── 경로 인코딩 ─────────────────────────

  String _normalize(String path) {
    // iOS에서 '/private/var/...' 와 '/var/...' 가 섞여 나오는 경우 통일
    if (path.startsWith('/private/var/')) return path.substring('/private'.length);
    return path;
  }

  String encodePath(String path) {
    final norm = _normalize(path);
    final docs = _normalize(_docsDir);
    if (p.equals(norm, docs)) return _docsToken;
    if (p.isWithin(docs, norm)) {
      return '$_docsToken/${p.relative(norm, from: docs)}';
    }
    return path;
  }

  String decodePath(String stored) {
    if (stored == _docsToken) return _docsDir;
    if (stored.startsWith('$_docsToken/')) {
      return p.join(_docsDir, stored.substring(_docsToken.length + 1));
    }
    return stored;
  }

  List<Track> _decodeTracks(List<dynamic> list) => list.map((e) {
        final map = Map<String, dynamic>.from(e as Map);
        map['path'] = decodePath(map['path'] as String);
        return Track.fromJson(map);
      }).toList();

  List<Map<String, dynamic>> _encodeTracks(List<Track> tracks) => tracks.map((t) {
        final m = t.toJson();
        m['path'] = encodePath(t.path);
        return m;
      }).toList();

  // ───────────────────────── 재생목록 (여러 개) ─────────────────────────

  /// 저장된 재생목록을 모두 불러온다. 하나도 없으면 빈 재생목록 1개를 만든다.
  /// 이전 버전(재생목록 1개, playlist_v1)의 데이터가 있으면 첫 재생목록으로 옮긴다.
  /// id 가 없던 예전 데이터는 순서 번호('0', '1', ...)를 id 로 쓴다.
  List<Playlist> loadPlaylists() {
    final result = <Playlist>[];
    final raw = _prefs.getString(_kPlaylists);

    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        for (final e in list) {
          final map = Map<String, dynamic>.from(e as Map);
          final index = result.length;
          final name = (map['name'] as String?)?.trim() ?? '';
          result.add(Playlist(
            id: (map['id'] as String?) ?? '$index',
            name: name.isEmpty ? '재생목록${index + 1}' : name,
            tracks: _decodeTracks(map['tracks'] as List<dynamic>? ?? const []),
            sort: SortOption.decode(map['sort'] as String?),
          ));
        }
      } catch (e) {
        debugPrint('playlists decode error: $e');
        result.clear();
      }
    } else {
      // v1 → v2 마이그레이션
      final legacyRaw = _prefs.getString(_kLegacyPlaylist);
      if (legacyRaw != null) {
        try {
          result.add(Playlist(
            id: '0',
            name: '재생목록1',
            tracks: _decodeTracks(jsonDecode(legacyRaw) as List<dynamic>),
            sort: SortOption.decode(_prefs.getString(_kLegacyPlaylistSort)),
          ));
        } catch (_) {}
      }
    }

    if (result.isEmpty) result.add(Playlist(id: '0', name: '재생목록1'));
    return result;
  }

  Future<void> savePlaylists(List<Playlist> playlists) {
    final data = playlists
        .map((pl) => {
              'id': pl.id,
              'name': pl.name,
              'sort': pl.sort.encode(),
              'tracks': _encodeTracks(pl.tracks),
            })
        .toList();
    return _prefs.setString(_kPlaylists, jsonEncode(data));
  }

  // ───────────────────────── 재생 횟수 ─────────────────────────

  Map<String, int> loadPlayCounts() {
    final raw = _prefs.getString(_kPlayCounts);
    if (raw == null) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map((k, v) => MapEntry(decodePath(k), (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  Future<void> savePlayCounts(Map<String, int> counts) {
    final encoded = counts.map((k, v) => MapEntry(encodePath(k), v));
    return _prefs.setString(_kPlayCounts, jsonEncode(encoded));
  }

  // ───────────────────────── 재생 설정 ─────────────────────────

  RepeatModeSetting loadRepeat() =>
      RepeatModeSetting.fromName(_prefs.getString(_kRepeat));

  Future<void> saveRepeat(RepeatModeSetting mode) =>
      _prefs.setString(_kRepeat, mode.name);

  bool loadShuffle() => _prefs.getBool(_kShuffle) ?? false;

  Future<void> saveShuffle(bool value) => _prefs.setBool(_kShuffle, value);

  double loadSpeed() {
    final v = _prefs.getDouble(_kSpeed) ?? 1.0;
    return kSpeedOptions.contains(v) ? v : 1.0;
  }

  Future<void> saveSpeed(double speed) => _prefs.setDouble(_kSpeed, speed);

  double loadVolume() => (_prefs.getDouble(_kVolume) ?? 1.0).clamp(0.0, 1.0);

  Future<void> saveVolume(double volume) => _prefs.setDouble(_kVolume, volume);

  // ───────────────────────── 폴더 ─────────────────────────

  SortOption loadFolderSort() =>
      SortOption.decode(_prefs.getString(_kFolderSort));

  Future<void> saveFolderSort(SortOption o) =>
      _prefs.setString(_kFolderSort, o.encode());

  String? loadLastFolder() {
    final raw = _prefs.getString(_kLastFolder);
    return raw == null ? null : decodePath(raw);
  }

  Future<void> saveLastFolder(String? path) => path == null
      ? _prefs.remove(_kLastFolder)
      : _prefs.setString(_kLastFolder, encodePath(path));

  // ───────────────────────── 마지막 재생 곡 / 위치 / 출처 ─────────────────────────

  String? loadLastTrackPath() {
    final raw = _prefs.getString(_kLastTrack);
    return raw == null ? null : decodePath(raw);
  }

  Duration loadLastPosition() =>
      Duration(milliseconds: _prefs.getInt(_kLastPosition) ?? 0);

  /// 'playlist:0', 'playlist:1', 'folder'
  String? loadLastSource() => _prefs.getString(_kLastSource);

  Future<void> saveLastPlayback({
    required String trackPath,
    required Duration position,
    required String source,
  }) async {
    await _prefs.setString(_kLastTrack, encodePath(trackPath));
    await _prefs.setInt(_kLastPosition, position.inMilliseconds);
    await _prefs.setString(_kLastSource, source);
  }

  // ───────────────────────── 목록별 이어 듣기 ─────────────────────────
  // key: 'playlist:<id>' 또는 'folder'

  Map<String, ResumePoint> _resumeCache = {};
  bool _resumeLoaded = false;

  Map<String, ResumePoint> _loadResumeMap() {
    if (_resumeLoaded) return _resumeCache;
    _resumeLoaded = true;
    final raw = _prefs.getString(_kResumePoints);
    if (raw == null) return _resumeCache;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      _resumeCache = map.map((k, v) {
        final m = Map<String, dynamic>.from(v as Map);
        return MapEntry(
          k,
          ResumePoint(
            path: decodePath(m['path'] as String),
            position: Duration(milliseconds: (m['ms'] as num?)?.toInt() ?? 0),
          ),
        );
      });
    } catch (_) {
      _resumeCache = {};
    }
    return _resumeCache;
  }

  Future<void> _saveResumeMap() {
    final data = _resumeCache.map((k, v) => MapEntry(k, {
          'path': encodePath(v.path),
          'ms': v.position.inMilliseconds,
        }));
    return _prefs.setString(_kResumePoints, jsonEncode(data));
  }

  ResumePoint? loadResumePoint(String key) => _loadResumeMap()[key];

  Future<void> saveResumePoint(String key, String path, Duration position) {
    _loadResumeMap()[key] = ResumePoint(path: path, position: position);
    return _saveResumeMap();
  }

  Future<void> removeResumePoint(String key) {
    _loadResumeMap().remove(key);
    return _saveResumeMap();
  }

  /// 탭(목록)을 바꾸면 그 목록의 마지막 곡·위치로 재생을 전환할지
  bool get switchOnTab => _prefs.getBool(_kSwitchOnTab) ?? true;

  Future<void> setSwitchOnTab(bool value) => _prefs.setBool(_kSwitchOnTab, value);

  // ───────────────────────── 기타 ─────────────────────────

  bool get batteryPrompted => _prefs.getBool(_kBatteryPrompted) ?? false;

  Future<void> setBatteryPrompted() => _prefs.setBool(_kBatteryPrompted, true);
}
