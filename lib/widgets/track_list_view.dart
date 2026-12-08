import 'package:flutter/material.dart';

import '../models/track.dart';

/// 재생목록·파일 목록 공용 목록.
/// - 현재 재생 중인 곡이 화면 밖에 있으면 자동으로 그 곡이 가운데 오도록 스크롤
///   (목록을 처음 열 때, 곡이 바뀔 때)
/// - 사용자가 직접 스크롤하는 중(최근 4초)에는 자동 스크롤하지 않음
/// - 오른쪽 아래 '현재 곡으로' 버튼으로 언제든 이동
class TrackListView extends StatefulWidget {
  const TrackListView({
    super.key,
    required this.tracks,
    required this.currentPath,
    required this.itemBuilder,
  });

  final List<Track> tracks;
  final String? currentPath;
  final Widget Function(BuildContext context, int index) itemBuilder;

  /// 모든 행의 높이를 같게 해서 현재 곡 위치를 정확히 계산
  static const double itemExtent = 72;

  @override
  State<TrackListView> createState() => _TrackListViewState();
}

class _TrackListViewState extends State<TrackListView> {
  final ScrollController _controller = ScrollController();
  DateTime _lastUserScroll = DateTime.fromMillisecondsSinceEpoch(0);

  int get _currentIndex =>
      widget.currentPath == null ? -1 : widget.tracks.indexWhere((t) => t.path == widget.currentPath);

  @override
  void initState() {
    super.initState();
    // 목록을 처음 열면 현재 곡으로 바로 이동
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent(jump: true));
  }

  @override
  void didUpdateWidget(TrackListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentPath != widget.currentPath ||
        oldWidget.tracks.length != widget.tracks.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _scrollToCurrent({bool jump = false, bool force = false}) {
    if (!mounted || !_controller.hasClients) return;
    final index = _currentIndex;
    if (index < 0) return;
    if (!force && DateTime.now().difference(_lastUserScroll) < const Duration(seconds: 4)) return;

    final position = _controller.position;
    const extent = TrackListView.itemExtent;
    final itemTop = index * extent;
    final itemBottom = itemTop + extent;
    final viewTop = position.pixels;
    final viewBottom = viewTop + position.viewportDimension;

    // 이미 화면에 다 보이면 그대로 둠 (버튼으로 누른 경우는 가운데로)
    if (!force && itemTop >= viewTop && itemBottom <= viewBottom) return;

    final target = (itemTop - (position.viewportDimension - extent) / 2)
        .clamp(0.0, position.maxScrollExtent);
    if (jump) {
      _controller.jumpTo(target);
    } else {
      _controller.animateTo(
        target,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasCurrent = _currentIndex >= 0;
    return Stack(
      children: [
        NotificationListener<UserScrollNotification>(
          onNotification: (_) {
            _lastUserScroll = DateTime.now();
            return false;
          },
          child: Scrollbar(
            controller: _controller,
            child: ListView.builder(
              controller: _controller,
              padding: const EdgeInsets.only(top: 4, bottom: 80),
              itemExtent: TrackListView.itemExtent,
              itemCount: widget.tracks.length,
              itemBuilder: widget.itemBuilder,
            ),
          ),
        ),
        if (hasCurrent)
          Positioned(
            right: 14,
            bottom: 14,
            child: FloatingActionButton.small(
              heroTag: null,
              tooltip: '현재 재생 곡으로 이동',
              onPressed: () => _scrollToCurrent(force: true),
              child: const Icon(Icons.my_location_rounded),
            ),
          ),
      ],
    );
  }
}
