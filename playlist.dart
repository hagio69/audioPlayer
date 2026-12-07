import '../utils/sort_option.dart';
import 'track.dart';

/// 이름을 바꿀 수 있는 재생목록 1개.
/// [id] 는 추가/삭제/순서와 무관하게 재생목록을 구분하는 고유값.
class Playlist {
  Playlist({
    required this.id,
    required this.name,
    List<Track>? tracks,
    this.sort = const SortOption(),
  }) : tracks = tracks ?? [];

  final String id;
  String name;
  final List<Track> tracks;
  SortOption sort;

  static String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);
}

/// 목록(재생목록 또는 파일 목록)마다 마지막으로 재생한 곡과 위치
class ResumePoint {
  const ResumePoint({required this.path, required this.position});

  final String path;
  final Duration position;
}
