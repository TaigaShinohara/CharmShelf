import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../gen_l10n/app_localizations.dart';

enum StoreAgeStatus {
  notApplicable,
  allowed,
  verificationRequired,
  approvalRequired,
  approvalDenied,
  checkFailed,
}

class StoreAgeGate extends StatefulWidget {
  const StoreAgeGate({required this.child, this.check, super.key});

  final Widget child;

  @visibleForTesting
  final Future<StoreAgeStatus> Function()? check;

  @override
  State<StoreAgeGate> createState() => _StoreAgeGateState();
}

class _StoreAgeGateState extends State<StoreAgeGate>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('com.tsmusic.privateshelf/store_age');
  static const _timeout = Duration(seconds: 20);
  StoreAgeStatus? _status;
  bool _checking = false;
  bool _wasInBackground = false;
  Future<StoreAgeStatus>? _nativeRequest;
  bool _showStoreHelp = false;

  bool get _hasAccess =>
      _status == StoreAgeStatus.allowed ||
      _status == StoreAgeStatus.notApplicable;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_check()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _wasInBackground = true;
    if (state == AppLifecycleState.resumed && _wasInBackground) {
      _wasInBackground = false;
      unawaited(_check());
    }
  }

  Future<StoreAgeStatus> _checkNative() => _nativeRequest ??= _invokeCheck()
      .whenComplete(() => _nativeRequest = null);

  Future<StoreAgeStatus> _invokeCheck() async {
    final response = await _channel.invokeMethod<String>('check');
    return StoreAgeStatus.values.asNameMap()[response] ??
        StoreAgeStatus.checkFailed;
  }

  Future<void> _check() async {
    if (!mounted || _checking) return;
    setState(() {
      _checking = true;
      _showStoreHelp = false;
    });

    StoreAgeStatus status;
    try {
      status = await (widget.check ?? _checkNative)().timeout(_timeout);
    } on TimeoutException {
      status = StoreAgeStatus.checkFailed;
    } on PlatformException {
      status = StoreAgeStatus.checkFailed;
    } on MissingPluginException {
      status = StoreAgeStatus.checkFailed;
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      // A transient error does not turn an established non-mandatory session
      // into a mandatory one. Never carry a mandatory approval through errors.
      if (status != StoreAgeStatus.checkFailed ||
          _status != StoreAgeStatus.notApplicable) {
        _status = status;
      }
    });
  }

  Future<void> _openStore() async {
    bool opened;
    try {
      opened = await _channel.invokeMethod<bool>('openStore') ?? false;
    } on PlatformException {
      opened = false;
    } on MissingPluginException {
      opened = false;
    }
    if (!opened && mounted) setState(() => _showStoreHelp = true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final android = defaultTargetPlatform == TargetPlatform.android;
    final visible =
        _hasAccess && (!_checking || _status == StoreAgeStatus.notApplicable);
    final message = switch (_status) {
      StoreAgeStatus.verificationRequired =>
        android ? l10n.storeAgeVerifyAndroid : l10n.storeAgeVerifyApple,
      StoreAgeStatus.approvalRequired => l10n.storeAgeApprovalRequired,
      StoreAgeStatus.approvalDenied => l10n.storeAgeApprovalDenied,
      StoreAgeStatus.checkFailed => l10n.storeAgeCheckFailed,
      _ => l10n.storeAgeChecking,
    };

    return Stack(
      fit: StackFit.expand,
      children: [
        Visibility(visible: visible, maintainState: true, child: widget.child),
        if (!visible)
          Material(
            color: Theme.of(context).colorScheme.surface,
            child: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          l10n.storeAgeTitle,
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 12),
                        if (_checking || _status == null) ...[
                          Text(l10n.storeAgeChecking),
                          const SizedBox(height: 16),
                          const LinearProgressIndicator(),
                        ] else ...[
                          Text(message),
                          if (_showStoreHelp) ...[
                            const SizedBox(height: 12),
                            Text(l10n.storeAgeManualPlayStore),
                          ],
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: _check,
                            child: Text(l10n.storeAgeRetry),
                          ),
                          if (android &&
                              _status == StoreAgeStatus.verificationRequired)
                            TextButton(
                              onPressed: _openStore,
                              child: Text(l10n.storeAgeOpenPlayStore),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
