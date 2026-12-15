import 'package:flutter/services.dart';
import 'package:private_shelf/core/logger/app_logger.dart';
import 'package:private_shelf/core/logger/log_tag.dart';

/// [IosSecurityScopedResource.resolveBookmarkDetailed] の結果。
class ResolvedBookmark {
  const ResolvedBookmark({
    required this.path,
    this.isStale = false,
    this.refreshedBookmark,
  });

  /// アクセスを開始した、解決後のパス。
  final String path;

  /// 保存されていたブックマークが期限切れだったか。
  final bool isStale;

  /// 期限切れのとき、ネイティブ側が作り直したBase64のブックマーク。
  final String? refreshedBookmark;

  /// 期限切れだったが、作り直せなかった。
  bool get refreshFailed => isStale && refreshedBookmark == null;
}

/// iOS Security-Scoped Bookmarks を操作するためのクラス。
///
/// Native 側の `AppDelegate.swift` に実装された MethodChannel を呼び出す。
class IosSecurityScopedResource {
  static const _channel = MethodChannel(
    'com.example.private_shelf/security_scoped_resource',
  );

  /// 指定されたパスの Security-Scoped Bookmark を作成する。
  ///
  /// 戻り値: Base64エンコードされた Bookmark データ。
  Future<String?> createBookmark(String path) async {
    try {
      final base64 = await _channel.invokeMethod<String>('createBookmark', {
        'path': path,
      });
      return base64;
    } catch (_) {
      AppLogger.e(LogTag.storage, 'Bookmark作成に失敗');
      return null;
    }
  }

  /// Bookmark データから URL を解決し、アクセス権を取得する。
  ///
  /// 戻り値: 解決されたパス（成功時）。
  Future<String?> resolveBookmark(String base64Data) async {
    try {
      final path = await _channel.invokeMethod<String>('resolveBookmark', {
        'bookmark': base64Data,
      });
      return path;
    } catch (_) {
      AppLogger.e(LogTag.storage, 'Bookmark解決に失敗');
      return null;
    }
  }

  /// [resolveBookmark] に加えて、期限切れかどうかと、作り直したブックマークを返す。
  ///
  /// 失敗時は例外を投げる。呼び出し側が失敗を利用者へ伝えられるようにするため。
  Future<ResolvedBookmark?> resolveBookmarkDetailed(String base64Data) async {
    final response = await _channel.invokeMethod<Object?>(
      'resolveBookmarkDetailed',
      {'bookmark': base64Data},
    );
    if (response == null) return null;
    // 旧実装との互換: パスだけが返る場合は期限切れではないものとして扱う。
    if (response is String) return ResolvedBookmark(path: response);
    if (response is! Map) {
      throw PlatformException(
        code: 'INVALID_RESPONSE',
        message: 'Unexpected bookmark resolution response',
      );
    }
    final path = response['path'];
    if (path is! String) {
      throw PlatformException(
        code: 'INVALID_RESPONSE',
        message: 'Resolved bookmark has no path',
      );
    }
    final refreshed = response['refreshedBookmark'];
    return ResolvedBookmark(
      path: path,
      isStale: response['stale'] == true,
      refreshedBookmark: refreshed is String && refreshed.isNotEmpty
          ? refreshed
          : null,
    );
  }

  /// 指定されたパスのアクセス権を解放する。
  Future<void> stopAccessing(String path) async {
    try {
      await stopAccessingStrict(path);
    } catch (_) {
      AppLogger.e(LogTag.storage, 'アクセス権解放に失敗');
    }
  }

  /// 呼び出し側が再試行状態を保持する必要がある解放処理。
  Future<void> stopAccessingStrict(String path) async {
    final stopped = await _channel.invokeMethod<bool>('stopAccessing', {
      'path': path,
    });
    if (stopped != true) {
      throw PlatformException(
        code: 'STOP_ACCESS_FAILED',
        message: 'Security-scoped access could not be released',
      );
    }
  }

  /// 現在のプロセスで開始したすべてのアクセス権を解放する。
  Future<void> stopAllAccessing() async {
    try {
      await stopAllAccessingStrict();
    } catch (_) {
      AppLogger.e(LogTag.storage, 'すべてのアクセス権解放に失敗');
    }
  }

  /// すべてのアクセス権を解放し、失敗を呼び出し側へ伝える。
  Future<void> stopAllAccessingStrict() async {
    final stopped = await _channel.invokeMethod<bool>('stopAllAccessing');
    if (stopped != true) {
      throw PlatformException(
        code: 'STOP_ALL_ACCESS_FAILED',
        message: 'Security-scoped access could not be fully released',
      );
    }
  }
}
