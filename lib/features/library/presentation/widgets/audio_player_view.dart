import 'work_artwork.dart';
import 'viewer/media_viewer_top_overlay.dart';

import 'package:private_shelf/core/theme/app_tokens.dart';

import 'dart:async';

import 'package:just_audio/just_audio.dart' as ja;

import 'viewer/content_ready.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:private_shelf/core/feedback/feedback_providers.dart';
import 'package:private_shelf/core/theme/app_theme.dart';
import 'package:private_shelf/shared/widgets/sheets/app_bottom_sheet.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/helpers/external_file_action_helper.dart';
import 'package:private_shelf/features/library/presentation/providers/player_notifier.dart';
import 'package:private_shelf/features/library/presentation/widgets/viewer_state_panel.dart';

/// YouTube Music風の音声プレイヤーUI
///
/// `PlayerNotifier` から提供されるコントローラーを使用して表示を行います。
/// 内部モード・外部参照モード共通で使用されます。
/// 映像の代わりに音声用アイコン等のプレースホルダーを表示します。
class AudioPlayerView extends ConsumerStatefulWidget {
  final MediaItem item;
  final VoidCallback? onContentReady;
  final VoidCallback? onClosePressed;

  const AudioPlayerView({
    super.key,
    required this.item,
    this.onContentReady,
    this.onClosePressed,
  });

  @override
  ConsumerState<AudioPlayerView> createState() => _AudioPlayerViewState();
}

class _AudioPlayerViewState extends ConsumerState<AudioPlayerView> {
  bool _showForwardRewindOverlay = false;
  bool _isForward = true;
  Timer? _overlayTimer;
  Timer? _longPressTimer;
  DateTime? _lastScreenHapticsAt;

  // 早送り・速戻し表示用
  String? _speedOverlayText;

  // 2倍速の長押し中だけ持つ。指を離す前に画面が消えても速度を戻すために使う。
  PlayerNotifier? _speedUpPlayer;

  void _triggerScreenHaptics() {
    final now = DateTime.now();
    final last = _lastScreenHapticsAt;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 80)) {
      return;
    }
    _lastScreenHapticsAt = now;
    unawaited(ref.read(feedbackServiceProvider).lightImpact());
  }

  void _triggerMediumHaptics() {
    unawaited(ref.read(feedbackServiceProvider).mediumImpact());
  }

  @override
  void dispose() {
    _overlayTimer?.cancel();
    _longPressTimer?.cancel();
    final speedUpPlayer = _speedUpPlayer;
    if (speedUpPlayer != null) {
      // ツリーの解体中は再描画を通知できないため、解体の後で戻す。
      scheduleMicrotask(() => speedUpPlayer.setPlaybackSpeed(1.0));
    }
    super.dispose();
  }

  void _handleSkip({
    required bool forward,
    bool isContinuous = false,
    Duration? skipDuration,
  }) {
    final notifier = ref.read(playerNotifierProvider.notifier);
    final duration = skipDuration ?? const Duration(seconds: 10);
    notifier.skip(forward ? duration : -duration);

    if (!isContinuous) {
      setState(() {
        _showForwardRewindOverlay = true;
        _isForward = forward;
      });

      _overlayTimer?.cancel();
      _overlayTimer = Timer(const Duration(milliseconds: 600), () {
        if (mounted) {
          setState(() => _showForwardRewindOverlay = false);
        }
      });
    }
  }

  void _startLongPressSpeedUp() {
    _triggerMediumHaptics();
    setState(() {
      _speedOverlayText = '2.0x';
    });
    final player = ref.read(playerNotifierProvider.notifier);
    _speedUpPlayer = player;
    player.setPlaybackSpeed(2.0);
  }

  // 中断の通知は長押しになる前のタップでも届くため、長押し中だけ戻す。
  void _stopLongPressSpeedUp() {
    final speedUpPlayer = _speedUpPlayer;
    if (speedUpPlayer == null) return;
    _speedUpPlayer = null;
    setState(() {
      _speedOverlayText = null;
    });
    speedUpPlayer.setPlaybackSpeed(1.0);
  }

  void _startLongPressRewind() {
    _triggerMediumHaptics();
    setState(() {
      _speedOverlayText = '<<';
    });
    _longPressTimer?.cancel();
    _longPressTimer = Timer.periodic(const Duration(milliseconds: 100), (
      timer,
    ) {
      _handleSkip(
        forward: false,
        isContinuous: true,
        skipDuration: const Duration(seconds: 2),
      );
    });
  }

  void _stopLongPressRewind() {
    if (_longPressTimer == null) return;
    _longPressTimer?.cancel();
    _longPressTimer = null;
    setState(() {
      _speedOverlayText = null;
    });
  }

  // 別の項目へ切り替わると操作層ごと外れ、指を離した通知が届かない。
  // 再生は作り直されて等倍になるので、表示と繰り返しだけを片付ける。
  void _discardLongPress() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _speedUpPlayer = null;
    _speedOverlayText = null;
  }

  @override
  Widget build(BuildContext context) {
    // 必要な状態のみを個別に選択して監視し、リビルドを抑制
    final playerState = ref.watch(playerNotifierProvider);
    final isCurrent = playerState.currentItem?.id == widget.item.id;
    final audioPlayer = isCurrent ? playerState.audioPlayer : null;
    final error = isCurrent ? playerState.error : null;

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    // 現在のアイテムでない場合はプレースホルダーを表示
    if (!isCurrent || audioPlayer == null) {
      _discardLongPress();
      if (error != null) return _buildError(error);
      return Center(
        child: CircularProgressIndicator(color: colorScheme.primary),
      );
    }

    if (error == null &&
        !playerState.isInitializing &&
        (audioPlayer.processingState == ja.ProcessingState.ready ||
            audioPlayer.processingState == ja.ProcessingState.completed)) {
      reportViewerContentReady(context, widget.onContentReady);
    }

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _triggerScreenHaptics(),
      child: Container(
        color: theme.appColors.overlay,
        child: Center(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onVerticalDragEnd: (details) {
              if (details.primaryVelocity == null) return;
              // 下スワイプで閉じる。
              // コンテンツ操作（音量等）との誤判定を避けるため、
              // ある程度速いスワイプのみを受け付ける。
              if (details.primaryVelocity! > 800) {
                if (widget.onClosePressed != null) {
                  widget.onClosePressed!();
                } else {
                  ref.read(playerNotifierProvider.notifier).collapse();
                }
              }
              // 上スワイプで情報表示。閉じる操作（800）と同等の
              // 意識的なスワイプを求める。
              else if (details.primaryVelocity! < -800) {
                final item = playerState.currentItem;
                if (item != null) {
                  _showFileInfoSheet(context, ref, item);
                }
              }
            },
            child: Stack(
              children: [
                Center(
                  child: FractionallySizedBox(
                    widthFactor: .82,
                    heightFactor: .76,
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: WorkArtwork(item: widget.item, iconSize: 88),
                        ),
                      ),
                    ),
                  ),
                ),
                // ジェスチャーレイヤー
                Positioned.fill(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      return Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onDoubleTap: () => _handleSkip(forward: false),
                              onLongPressStart: (_) => _startLongPressRewind(),
                              onLongPressEnd: (_) => _stopLongPressRewind(),
                              onLongPressCancel: _stopLongPressRewind,
                            ),
                          ),
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onDoubleTap: () => _handleSkip(forward: true),
                              onLongPressStart: (_) => _startLongPressSpeedUp(),
                              onLongPressEnd: (_) => _stopLongPressSpeedUp(),
                              onLongPressCancel: _stopLongPressSpeedUp,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                // スキップフィードバック
                if (_showForwardRewindOverlay)
                  IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: Theme.of(context).appColors.overlay
                              .withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                        ),
                        child: Icon(
                          _isForward
                              ? Icons.forward_10_outlined
                              : Icons.replay_10_outlined,
                          color: colorScheme.onSurface,
                          size: 40,
                        ),
                      ),
                    ),
                  ),
                // 長押しフィードバック
                if (_speedOverlayText != null)
                  IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(context).appColors.overlay
                              .withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(AppRadius.xl),
                        ),
                        child: Text(
                          _speedOverlayText!,
                          style: TextStyle(
                            color: colorScheme.onSurface,
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// ファイル情報画面の表示（通常は FileActionSheet で表示されるものを流用）
  void _showFileInfoSheet(BuildContext context, WidgetRef ref, MediaItem item) {
    final l10n = AppLocalizations.of(context)!;

    showAppBottomSheet<void>(
      context,
      title: l10n.settingsFileFileInfo,
      child: MediaViewerTopOverlay(item: item),
    );
  }

  Widget _buildError(String _) {
    return ViewerStatePanel(
      kind: ViewerFailureKind.playbackFailed,
      message: AppLocalizations.of(context)!.viewerPlaybackFailed,
      onRetry: () {
        ref.read(playerNotifierProvider.notifier).retry(widget.item);
      },
      onOpenExternal: () => ExternalFileActionHelper.openWithExternalApp(
        context: context,
        ref: ref,
        item: widget.item,
      ),
      onShare: () => ExternalFileActionHelper.shareFile(
        context: context,
        ref: ref,
        item: widget.item,
      ),
    );
  }
}
