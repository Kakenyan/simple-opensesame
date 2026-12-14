// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'models.dart';
import 'sesame_api.dart';
import 'storage.dart';

class SettingsPage extends StatefulWidget {
  final Storage storage;
  final SesameApi api;
  final AppConfig? config;
  final VoidCallback? onSaved;

  const SettingsPage({
    super.key,
    required this.storage,
    required this.api,
    this.config,
    this.onSaved,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _apiKey;
  late final TextEditingController _lockUuid;
  late final TextEditingController _lockSecret;
  late final TextEditingController _botUuid;
  late final TextEditingController _botSecret;

  late int _botScript;
  bool _showApiKey = false;
  bool _showLockSecret = false;
  bool _showBotSecret = false;
  bool _testing = false;
  int _usage = 0;

  String? _message;
  String? _error;

  @override
  void initState() {
    super.initState();
    final config = widget.config;
    _apiKey = TextEditingController(text: config?.apiKey ?? '');
    _lockUuid = TextEditingController(text: config?.lock.uuid ?? '');
    _lockSecret = TextEditingController(text: config?.lock.secret ?? '');
    _botUuid = TextEditingController(text: config?.bot?.uuid ?? '');
    _botSecret = TextEditingController(text: config?.bot?.secret ?? '');
    _botScript = config?.bot?.script ?? 0;
    _loadUsage();
  }

  @override
  void dispose() {
    _apiKey.dispose();
    _lockUuid.dispose();
    _lockSecret.dispose();
    _botUuid.dispose();
    _botSecret.dispose();
    super.dispose();
  }

  Future<void> _loadUsage() async {
    final n = await widget.storage.usageCount();
    if (mounted) setState(() => _usage = n);
  }

  Future<void> _save() async {
    final apiKey = _apiKey.text.trim();
    final lockUuid = _lockUuid.text.trim().toLowerCase();
    final lockSecret = _lockSecret.text.trim().toLowerCase();
    final botUuid = _botUuid.text.trim().toLowerCase();
    final botSecret = _botSecret.text.trim().toLowerCase();

    String? error;
    if (apiKey.isEmpty) {
      error = 'APIキーを入力してください';
    } else if (!isValidUuid(lockUuid)) {
      error = 'セサミ5のUUIDの形式が違います（8-4-4-4-12 の16進数）';
    } else if (!isValidSecret(lockSecret)) {
      error = 'セサミ5のシークレットは32桁の16進数です';
    } else if (botUuid.isEmpty != botSecret.isEmpty) {
      error = 'BotのUUIDとシークレットは、両方入力するか両方空にしてください';
    } else if (botUuid.isNotEmpty && !isValidUuid(botUuid)) {
      error = 'Bot 3のUUIDの形式が違います';
    } else if (botUuid.isNotEmpty && !isValidSecret(botSecret)) {
      error = 'Bot 3のシークレットは32桁の16進数です';
    }
    if (error != null) {
      setState(() {
        _error = error;
        _message = null;
      });
      return;
    }

    final config = AppConfig(
      apiKey: apiKey,
      lock: DeviceConfig(uuid: lockUuid, secret: lockSecret),
      bot: botUuid.isEmpty
          ? null
          : BotConfig(uuid: botUuid, secret: botSecret, script: _botScript),
    );
    await widget.storage.save(config);
    if (!mounted) return;
    setState(() {
      _error = null;
      _message = '保存しました';
    });
    widget.onSaved?.call();
    if (Navigator.of(context).canPop()) Navigator.of(context).pop(true);
  }

  Future<void> _testConnection() async {
    if (_testing) return;
    final apiKey = _apiKey.text.trim();
    final uuid = _lockUuid.text.trim().toLowerCase();
    if (apiKey.isEmpty || !isValidUuid(uuid)) {
      setState(() {
        _error = '接続確認にはAPIキーとセサミ5のUUIDが必要です';
        _message = null;
      });
      return;
    }
    setState(() {
      _testing = true;
      _error = null;
      _message = null;
    });
    await widget.storage.recordUsage();
    final result = await widget.api.fetchStatus(apiKey: apiKey, uuid: uuid);
    if (!mounted) return;
    final status = result.status;
    final String text;
    if (result.ok && status != null) {
      text = 'キーとUUIDは有効／状態: ${status.stateLabel}・電池 ${status.batteryLabel}'
          '（secretは未検証）';
    } else if (result.offline) {
      text = '接続できませんでした（通信断）（secretは未検証）';
    } else {
      text = '${sendErrorText(result.code)}（secretは未検証）';
    }
    setState(() {
      _testing = false;
      _message = text;
    });
    _loadUsage();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _secretField(
              key: const Key('apiKey'),
              controller: _apiKey,
              label: 'APIキー（セサミ5/Bot共通）',
              show: _showApiKey,
              onToggle: () => setState(() => _showApiKey = !_showApiKey),
            ),
            const SizedBox(height: 20),
            const _SectionTitle('セサミ5'),
            _plainField(
              key: const Key('lockUuid'),
              controller: _lockUuid,
              label: 'デバイスUUID',
            ),
            _secretField(
              key: const Key('lockSecret'),
              controller: _lockSecret,
              label: 'シークレット',
              show: _showLockSecret,
              onToggle: () => setState(() => _showLockSecret = !_showLockSecret),
            ),
            const SizedBox(height: 20),
            const _SectionTitle('Bot 3（任意）'),
            _plainField(
              key: const Key('botUuid'),
              controller: _botUuid,
              label: 'デバイスUUID',
            ),
            _secretField(
              key: const Key('botSecret'),
              controller: _botSecret,
              label: 'シークレット',
              show: _showBotSecret,
              onToggle: () => setState(() => _showBotSecret = !_showBotSecret),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              key: const Key('botScript'),
              initialValue: _botScript,
              decoration: const InputDecoration(labelText: 'スクリプト番号'),
              items: [
                for (var i = 0; i <= 9; i++)
                  DropdownMenuItem(value: i, child: Text('$i')),
              ],
              onChanged: (value) =>
                  setState(() => _botScript = value ?? _botScript),
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              key: const Key('testConnection'),
              onPressed: _testing ? null : _testConnection,
              icon: _testing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.wifi_tethering),
              label: const Text('接続確認（キーとUUIDのみ）'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 12),
              Text(_message!),
            ],
            const SizedBox(height: 20),
            Text('今月の送信 $_usage / 1,000（目安）'),
            if (_usage >= 900)
              Text(
                '残りわずか',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('save'),
              onPressed: _save,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              child: const Text('保存'),
            ),
            const SizedBox(height: 8),
            Text(
              'secretは接続確認では検証できません（署名を伴う実行時のみ）',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _plainField({
    required Key key,
    required TextEditingController controller,
    required String label,
  }) {
    return TextField(
      key: key,
      controller: controller,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(labelText: label),
    );
  }

  Widget _secretField({
    required Key key,
    required TextEditingController controller,
    required String label,
    required bool show,
    required VoidCallback onToggle,
  }) {
    return TextField(
      key: key,
      controller: controller,
      obscureText: !show,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: label,
        suffixIcon: IconButton(
          tooltip: show ? '隠す' : '表示',
          onPressed: onToggle,
          icon: Icon(show ? Icons.visibility_off : Icons.visibility),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
  }
}
