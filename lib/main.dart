// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'home_page.dart';
import 'models.dart';
import 'sesame_api.dart';
import 'settings_page.dart';
import 'storage.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(SesameUnlockApp(storage: Storage.secure()));
}

class SesameUnlockApp extends StatefulWidget {
  final Storage storage;
  final SesameApi? api;

  const SesameUnlockApp({super.key, required this.storage, this.api});

  @override
  State<SesameUnlockApp> createState() => _SesameUnlockAppState();
}

class _SesameUnlockAppState extends State<SesameUnlockApp> {
  late final SesameApi _api = widget.api ?? SesameApi();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'セサミ解錠',
      theme: ThemeData(
        colorSchemeSeed: Colors.green,
        useMaterial3: true,
        fontFamily: 'NotoSansJP',
      ),
      home: _Root(storage: widget.storage, api: _api),
    );
  }
}

/// 起動分岐。設定の読込はローカルのみ（API 0コール）。
class _Root extends StatefulWidget {
  final Storage storage;
  final SesameApi api;

  const _Root({required this.storage, required this.api});

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  AppConfig? _config;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final config = await widget.storage.load();
    if (!mounted) return;
    setState(() {
      _config = config;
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
    );
  }
}
