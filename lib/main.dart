// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'home_page.dart';
import 'models.dart';
import 'sesame_api.dart';
import 'settings_page.dart';
import 'storage.dart';

/// MainActivity とだけやり取りする起動アクション用チャンネル。
const MethodChannel launchActionChannel = MethodChannel(
  'sesame_unlock/launch_action',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  String? initialAction;
  try {
    initialAction = await launchActionChannel.invokeMethod<String>(
      'getInitialAction',
    );
  } catch (_) {
    // ネイティブ側が無い環境ではアクションなしで起動する。
  }
  runApp(
    SesameUnlockApp(storage: Storage.secure(), initialAction: initialAction),
  );
}

class SesameUnlockApp extends StatefulWidget {
  final Storage storage;
  final SesameApi? api;
  final String? initialAction;

  const SesameUnlockApp({
    super.key,
    required this.storage,
    this.api,
    this.initialAction,
  });

  @override
  State<SesameUnlockApp> createState() => _SesameUnlockAppState();
}

class _SesameUnlockAppState extends State<SesameUnlockApp> {
  late final SesameApi _api = widget.api ?? SesameApi();

  /// 起動中にウィジェット/ショートカットが再タップされたときのアクション。
  final ValueNotifier<String?> _liveAction = ValueNotifier<String?>(null);

  @override
  void initState() {
    super.initState();
    launchActionChannel.setMethodCallHandler((call) {
      if (call.method == 'onAction' && call.arguments is String) {
        _liveAction.value = call.arguments as String;
      }
      return Future<dynamic>.value();
    });
  }

  @override
  void dispose() {
    launchActionChannel.setMethodCallHandler(null);
    _liveAction.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'セサミ解錠',
      // 日本語字形で描画させる（中華字形フォールバック防止）。
      locale: const Locale('ja', 'JP'),
      supportedLocales: const [Locale('ja', 'JP'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        colorSchemeSeed: Colors.green,
        useMaterial3: true,
        fontFamily: 'NotoSansJP',
        fontFamilyFallback: const ['NotoSansJP'],
      ),
      home: _Root(
        storage: widget.storage,
        api: _api,
        initialAction: widget.initialAction,
        liveAction: _liveAction,
      ),
    );
  }
}

/// 起動分岐。設定の読込はローカルのみ（API 0コール）。
class _Root extends StatefulWidget {
  final Storage storage;
  final SesameApi api;
  final String? initialAction;
  final ValueNotifier<String?> liveAction;

  const _Root({
    required this.storage,
    required this.api,
    required this.initialAction,
    required this.liveAction,
  });

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  AppConfig? _config;
  bool _loading = true;
  String? _initialAction;

  @override
  void initState() {
    super.initState();
    _initialAction = widget.initialAction;
    widget.liveAction.addListener(_onLiveAction);
    _load();
  }

  @override
  void dispose() {
    widget.liveAction.removeListener(_onLiveAction);
    super.dispose();
  }

  void _onLiveAction() {
    if (widget.liveAction.value == null) return;
    // 設定未完了なら実行せず破棄して設定画面へ。設定済みなら HomePage が消費する。
    if (_config == null) widget.liveAction.value = null;
  }

  Future<void> _load() async {
    final config = await widget.storage.load();
    if (!mounted) return;
    setState(() {
      _config = config;
      // 設定未完了時はアクションを実行しない（設定完了後も自動実行しない）。
      if (config == null) _initialAction = null;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final config = _config;
    if (config == null) {
      return SettingsPage(
        storage: widget.storage,
        api: widget.api,
        onSaved: _load,
      );
    }
    return HomePage(
      config: config,
      storage: widget.storage,
      api: widget.api,
      initialAction: _initialAction,
      liveAction: widget.liveAction,
    );
  }
}
