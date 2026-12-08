import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../providers/player_provider.dart';
import '../utils/formatters.dart';

/// 재생목록/파일목록 공용 행 (높이는 TrackListView.itemExtent 로 고정)
///
/// 현재 재생 곡은 한눈에 구분되도록:
///  - 진한 강조색 배경 + 테두리 + 왼쪽 굵은 막대
///  - 제목 굵게 + '재생 중 / 일시정지' 배지 + 큰 재생 아이콘
/// 체크박스로 선택한 곡은 옅은 다른 색 배경으로 따로 구분
class TrackTile extends StatelessWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.selected,
    required this.isCurrent,
    required this.onTap,
    required this.onSelectChanged,
    this.onLongPress,
    this.playCount,
    this.trailingBadge,
  });

  final Track track;
  final bool selected;
  final bool isCurrent;
  final VoidCallback onTap;
  final ValueChanged<bool> onSelectChanged;
  final VoidCallback? onLongPress;

  /// null 이면 재생 횟수를 표시하지 않음 (파일 목록)
  final int? playCount;

  /// 추가 배지 (예: 재생목록에 이미 있음)
  final Widget? trailingBadge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final Color background;
    final Color titleColor;
    final Color subColor;
    if (isCurrent) {
      background = cs.primaryContainer;
      titleColor = cs.onPrimaryContainer;
      subColor = cs.onPrimaryContainer.withValues(alpha: 0.85);
    } else if (selected) {
      background = cs.secondaryContainer.withValues(alpha: 0.45);
      titleColor = cs.onSurface;
      subColor = cs.onSurfaceVariant;
    } else {
      background = Colors.transparent;
      titleColor = cs.onSurface;
      subColor = cs.onSurfaceVariant;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Material(
        color: background,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: isCurrent ? BorderSide(color: cs.primary, width: 2) : BorderSide.none,
        ),
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Row(
            children: [
              // 왼쪽 강조 막대
              Container(width: 6, color: isCurrent ? cs.primary : Colors.transparent),
              Checkbox(
                value: selected,
                onChanged: (v) => onSelectChanged(v ?? false),
                visualDensity: VisualDensity.compact,
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (isCurrent) const _NowPlayingBadge(),
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: isCurrent ? 15 : 14,
                        fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w500,
                        color: titleColor,
                      ),
                    ),
                    Text(
                      track.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: subColor),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (isCurrent)
                    Icon(Icons.graphic_eq_rounded, size: 22, color: cs.primary)
                  else
                    Text(
                      formatDuration(track.duration),
                      style: theme.textTheme.labelSmall?.copyWith(color: subColor),
                    ),
                  if (playCount != null && playCount! > 0) ...[
                    const SizedBox(height: 3),
                    _CountBadge(count: playCount!),
                  ] else if (trailingBadge != null) ...[
                    const SizedBox(height: 3),
                    trailingBadge!,
                  ],
                ],
              ),
              const SizedBox(width: 14),
            ],
          ),
        ),
      ),
    );
  }
}

/// '▶ 재생 중' / '❚❚ 일시정지' 배지 (현재 곡에만 표시)
class _NowPlayingBadge extends StatefulWidget {
  const _NowPlayingBadge();

  @override
  State<_NowPlayingBadge> createState() => _NowPlayingBadgeState();
}

class _NowPlayingBadgeState extends State<_NowPlayingBadge> {
  late final Stream<PlayerState> _stream;

  @override
  void initState() {
    super.initState();
    _stream = context.read<PlayerProvider>().playerStateStream;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return StreamBuilder<PlayerState>(
      stream: _stream,
      builder: (context, snap) {
        final st = snap.data;
        final playing = (st?.playing ?? false) && st?.processingState != ProcessingState.completed;
        return Container(
          margin: const EdgeInsets.only(bottom: 3),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
          decoration: BoxDecoration(
            color: cs.primary,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                playing ? Icons.play_arrow_rounded : Icons.pause_rounded,
                size: 12,
                color: cs.onPrimary,
              ),
              const SizedBox(width: 2),
              Text(
                playing ? '재생 중' : '일시정지',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: cs.onPrimary,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: cs.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '▶ $count회',
        style: TextStyle(fontSize: 10, color: cs.onSecondaryContainer),
      ),
    );
  }
}
