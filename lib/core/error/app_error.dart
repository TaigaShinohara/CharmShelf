enum ErrorSeverity { critical, warning, info }

enum ErrorCategory {
  network,
  database,
  auth,
  validation,
  file,
  permission,
  system,
  ui,
  unknown,
}

class AppError {
  final String message;
  final ErrorCategory category;
  final ErrorSeverity severity;
  final Object? originalError;
  final StackTrace? stackTrace;
  final String? context;
  final Map<String, dynamic>? additionalData;

  const AppError({
    required this.message,
    required this.category,
    required this.severity,
    this.originalError,
    this.stackTrace,
    this.context,
    this.additionalData,
  });

  factory AppError.network(
    String message, {
    ErrorSeverity severity = ErrorSeverity.warning,
    Object? original,
    StackTrace? stackTrace,
    String? context,
  }) {
    return AppError(
      message: message,
      category: ErrorCategory.network,
      severity: severity,
      originalError: original,
      stackTrace: stackTrace,
      context: context,
    );
  }

  factory AppError.database(
    String message, {
    ErrorSeverity severity = ErrorSeverity.warning,
    Object? original,
    StackTrace? stackTrace,
    String? context,
  }) {
    return AppError(
      message: message,
      category: ErrorCategory.database,
      severity: severity,
      originalError: original,
      stackTrace: stackTrace,
      context: context,
    );
  }

  factory AppError.file(
    String message, {
    ErrorSeverity severity = ErrorSeverity.warning,
    Object? original,
    StackTrace? stackTrace,
    String? context,
  }) {
    return AppError(
      message: message,
      category: ErrorCategory.file,
      severity: severity,
      originalError: original,
      stackTrace: stackTrace,
      context: context,
    );
  }

  factory AppError.permission(
    String message, {
    ErrorSeverity severity = ErrorSeverity.warning,
    Object? original,
    StackTrace? stackTrace,
    String? context,
  }) {
    return AppError(
      message: message,
      category: ErrorCategory.permission,
      severity: severity,
      originalError: original,
      stackTrace: stackTrace,
      context: context,
    );
  }

  factory AppError.system(
    String message, {
    ErrorSeverity severity = ErrorSeverity.critical,
    Object? original,
    StackTrace? stackTrace,
    String? context,
  }) {
    return AppError(
      message: message,
      category: ErrorCategory.system,
      severity: severity,
      originalError: original,
      stackTrace: stackTrace,
      context: context,
    );
  }

  factory AppError.ui(
    String message, {
    ErrorSeverity severity = ErrorSeverity.info,
    Object? original,
    StackTrace? stackTrace,
    String? context,
  }) {
    return AppError(
      message: message,
      category: ErrorCategory.ui,
      severity: severity,
      originalError: original,
      stackTrace: stackTrace,
      context: context,
    );
  }

  factory AppError.auth(
    String message, {
    ErrorSeverity severity = ErrorSeverity.warning,
    Object? original,
    StackTrace? stackTrace,
    String? context,
  }) {
    return AppError(
      message: message,
      category: ErrorCategory.auth,
      severity: severity,
      originalError: original,
      stackTrace: stackTrace,
      context: context,
    );
  }

  factory AppError.validation(String message, {String? context}) {
    return AppError(
      message: message,
      category: ErrorCategory.validation,
      severity: ErrorSeverity.info,
      context: context,
    );
  }

  /// ごみ箱のカタログと同じ場所へカタログを書き込もうとして、書き込む前に止めたことを
  /// 示す [additionalData] のキー。競合した場所は `conflictingPaths` に入る。
  static const trashedCatalogConflictKey = 'trashedCatalogConflict';

  /// ごみ箱のカタログが使っている場所へ、別のカタログを書き込もうとした。
  ///
  /// カタログの path は一意索引なので、そのまま保存するとごみ箱の記録が置き換わり、
  /// 復元してもカタログ情報が戻らない。利用者が場所を変えるか、ごみ箱から完全に
  /// 削除すれば解消できるため、入力の問題として扱う。
  factory AppError.trashedCatalogConflict(
    List<String> paths, {
    String? context,
  }) {
    return AppError.validation(
      'A catalog in Trash uses the destination path',
      context: context,
    ).withAdditionalData({
      trashedCatalogConflictKey: true,
      'conflictingPaths': paths,
    });
  }

  bool get isTrashedCatalogConflict =>
      additionalData?[trashedCatalogConflictKey] == true;

  /// 非表示の項目を、非表示にしていないフォルダの表紙にしようとして止めた
  /// ことを示す [additionalData] のキー。
  static const hiddenCoverOnShownFolderKey = 'hiddenCoverOnShownFolder';

  /// 非表示の項目を、非表示にしていないフォルダの表紙にしようとした。
  ///
  /// そのフォルダの表紙は通常モードでも見えるため、そのまま保存すると
  /// 隠した内容が見えてしまう。フォルダも非表示にするか、項目の非表示を
  /// 解除すれば設定できるので、入力の問題として扱う。
  factory AppError.hiddenCoverOnShownFolder({String? context}) {
    return AppError.validation(
      'A hidden item cannot be the cover of a shown folder',
      context: context,
    ).withAdditionalData({hiddenCoverOnShownFolderKey: true});
  }

  bool get isHiddenCoverOnShownFolder =>
      additionalData?[hiddenCoverOnShownFolderKey] == true;

  factory AppError.unknown(
    String message, {
    ErrorSeverity severity = ErrorSeverity.critical,
    Object? original,
    StackTrace? stackTrace,
    String? context,
  }) {
    return AppError(
      message: message,
      category: ErrorCategory.unknown,
      severity: severity,
      originalError: original,
      stackTrace: stackTrace,
      context: context,
    );
  }

  /// コンテキスト情報を追加した新しいAppErrorを返す
  AppError withContext(String context) {
    return AppError(
      message: message,
      category: category,
      severity: severity,
      originalError: originalError,
      stackTrace: stackTrace,
      context: context,
      additionalData: additionalData,
    );
  }

  /// 追加データを付与した新しいAppErrorを返す
  AppError withAdditionalData(Map<String, dynamic> data) {
    return AppError(
      message: message,
      category: category,
      severity: severity,
      originalError: originalError,
      stackTrace: stackTrace,
      context: context,
      additionalData: {...?additionalData, ...data},
    );
  }

  @override
  String toString() {
    return 'AppError: $message';
  }
}
