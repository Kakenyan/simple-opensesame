import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/gestures.dart' show DragStartBehavior;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'models.dart';
import 'sesame_api.dart';
import 'settings_page.dart';
import 'storage.dart';

/// デバイスごとの実行状態（null = idle）。cmd と check は同一デバイスで排他、
/// デバイス間は独立。
enum _Run { cmd, check }

class HomePage extends StatefulWidget {
  final AppConfig config;
  final Storage storage;
  final SesameApi api;

  /// ウィジェット/ショートカット起動時に1回だけ実行するアクション。
  final String? initialAction;

  /// 起動中に再タップされたアクション（消費後 null に戻す）。
  final ValueNotifier<String?>? liveAction;

  const HomePage({
    super.key,
    required this.config,
    required this.storage,
    required this.api,
    this.initialAction,
    this.liveAction,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late AppConfig _config = widget.config;
  DeviceStatus _lockStatus = const DeviceStatus();
  DeviceStatus _botStatus = const DeviceStatus();
  int _usage = 0;

  _Run? _lockRun;
  _Run? _botRun;
  bool _lockCooling = false;
  bool _botCooling = false;
  Timer? _lockTimer;
  Timer? _botTimer;

  String? _message;
  bool _messageIsError = false;

  @override
  void initState() {
    super.initState();
    _loadUsage();
    widget.liveAction?.addListener(_onLiveAction);
    final action = widget.initialAction;
    if (action != null) _runAction(action);
    _onLiveAction();
  }

  @override
  void dispose() {
    widget.liveAction?.removeListener(_onLiveAction);
    _lockTimer?.cancel();
    _botTimer?.cancel();
    super.dispose();
  }

  void _onLiveAction() {
    final trigger = widget.liveAction;
    final action = trigger?.value;
    if (action == null) return;
    trigger!.value = null;
    _runAction(action);
  }

  /// ウィジェット/ショートカットからのアクション。既存の送信ロジックを1回だけ再利用する。
  void _runAction(String action) {
    if (action == launchActionBot) {
      _runBot();
    } else if (action == launchActionLock) {
      _unlock();
    }
  }

  Future<void> _loadUsage() async {
    final n = await widget.storage.usageCount();
    if (mounted) setState(() => _usage = n);
  }

  void _note(String text, {bool error = false}) {
    setState(() {
      _message = text;
      _messageIsError = error;
    });
  }

  void _wait() => _note('少し待ってください');

  void _startCooldown({required bool bot}) {
    final seconds = bot ? 5 : 3;
    final timer = Timer(Duration(seconds: seconds), () {
      if (!mounted) return;
      setState(() => bot ? _botCooling = false : _lockCooling = false);
    });
    setState(() => bot ? _botCooling = true : _lockCooling = true);
    if (bot) {
      _botTimer?.cancel();
      _botTimer = timer;
    } else {
      _lockTimer?.cancel();
      _lockTimer = timer;
    }
  }

  Future<ApiResult> _sendLockCmd() async {
    // 送信直前に +1（ローカルで弾いたタップはここに来ない）。
    await widget.storage.recordUsage();
    return widget.api.sendCmd(
      apiKey: _config.apiKey,
      uuid: _config.lock.uuid,
      secret: _config.lock.secret,
      cmd: 83,
      historyTag: 'app-unlock',
    );
  }

  Future<ApiResult> _sendBotCmd(BotConfig bot) async {
    await widget.storage.recordUsage();
    return widget.api.sendCmd(
      apiKey: _config.apiKey,
      uuid: bot.uuid,
      secret: bot.secret,
      cmd: 170 + bot.script,
      historyTag: 'app-bot${bot.script}',
    );
  }

  Future<void> _unlock() async {
    if (_lockRun != null || _lockCooling) {
      _wait();
      return;
    }
    setState(() {
      _lockRun = _Run.cmd;
      _message = null;
    });
    final result = await _sendLockCmd();
    if (!mounted) return;
    setState(() => _lockRun = null);
    _note(
      result.ok ? '家の鍵を解錠しました（ドアの前でご確認ください）' : sendErrorText(result.code),
      error: !result.ok,
    );
    _startCooldown(bot: false);
    _loadUsage();
  }

  Future<void> _runBot() async {
    final bot = _config.bot;
    if (bot == null) return;
    if (_botRun != null || _botCooling) {
      _wait();
      return;
    }
    setState(() {
      _botRun = _Run.cmd;
      _message = null;
    });
    final result = await _sendBotCmd(bot);
    if (!mounted) return;
    setState(() => _botRun = null);
    _note(
      result.ok
          ? 'オートロックを解錠しました（動作はクラウドから確認できません）'
          : sendErrorText(result.code),
      error: !result.ok,
    );
    _startCooldown(bot: true);
    _loadUsage();
  }

  /// スライダー確定: Bot 3 → セサミ5 の順に逐次1回ずつ送信する。
  /// 片方が失敗してももう片方は実行し、結果を区別して表示する（自動リトライなし）。
  Future<void> _runBoth() async {
    final bot = _config.bot;
    if (bot == null) return;
    if (_botRun != null || _lockRun != null || _botCooling || _lockCooling) {
      _wait();
      return;
    }
    setState(() {
      _botRun = _Run.cmd;
      _lockRun = _Run.cmd;
      _message = null;
    });
    final botResult = await _sendBotCmd(bot);
    final lockResult = await _sendLockCmd();
    if (!mounted) return;
    setState(() {
      _botRun = null;
      _lockRun = null;
    });
    _note(
      [
        botResult.ok
            ? 'オートロックを解錠しました（動作はクラウドから確認できません）'
            : 'オートロックを解錠できませんでした：${sendErrorText(botResult.code)}',
        lockResult.ok
            ? '家の鍵を解錠しました（ドアの前でご確認ください）'
            : '家の鍵を解錠できませんでした：${sendErrorText(lockResult.code)}',
      ].join('\n'),
      error: !botResult.ok || !lockResult.ok,
    );
    _startCooldown(bot: true);
    _startCooldown(bot: false);
    _loadUsage();
  }

  /// カードタップ: そのデバイスのみ GET 1回（カウンタ +1）。失敗時は前回値保持。
  Future<void> _check({required bool bot}) async {
    final device = bot ? _config.bot : _config.lock;
    if (device == null) return;
    final title = bot ? 'Bot 3' : 'セサミ5';
    if ((bot ? _botRun : _lockRun) != null) {
      _wait();
      return;
    }
    final current = bot ? _botStatus : _lockStatus;
    setState(() {
      if (bot) {
        _botRun = _Run.check;
      } else {
        _lockRun = _Run.check;
      }
      _message = null;
    });
    await widget.storage.recordUsage();
    final result = await widget.api.fetchStatus(
      apiKey: _config.apiKey,
      uuid: device.uuid,
    );
    if (!mounted) return;

    final ok = result.ok && result.status != null;
    setState(() {
      if (bot) {
        _botRun = null;
      } else {
        _lockRun = null;
      }
      if (ok) {
        if (bot) {
          _botStatus = result.status!;
        } else {
          _lockStatus = result.status!;
        }
      }
    });
    _note(
      ok
          ? '$titleの状態を取得しました'
          : result.code == 429
          ? '$titleの状態を取得できませんでした（今月のAPI上限）'
          : current.fetchedAt != null
          ? '$titleの状態を取得できませんでした（前回値を表示）'
          : '$titleの状態を取得できませんでした',
      error: !ok,
    );
    _loadUsage();
  }

  Future<void> _checkLock() => _check(bot: false);

  Future<void> _checkBot() => _check(bot: true);

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SettingsPage(
          storage: widget.storage,
          api: widget.api,
          config: _config,
        ),
      ),
    );
    final config = await widget.storage.load();
    if (config != null && mounted) setState(() => _config = config);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bot = _config.bot;
    return Scaffold(
      appBar: AppBar(
        title: const Text('セサミ解錠'),
        actions: [
          IconButton(
            tooltip: '設定',
            onPressed: _openSettings,
            icon: const Icon(Icons.settings),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, c) {
            // 1枚 < 150dp か文字拡大 1.5倍以上なら縦積み（読みやすさ優先）。
            final perCard = (c.maxWidth - 40) / 2;
            final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
            final stack = perCard < 150 || scale >= 1.5;

            final lockCard = _StatusCard(
              key: const Key('cardLock'),
              title: 'セサミ5',
              status: _lockStatus,
              checking: _lockRun == _Run.check,
              onTap: _lockRun == null ? _checkLock : null,
            );
            final botCard = bot == null
                ? null
                : _StatusCard(
                    key: const Key('cardBot'),
                    title: 'Bot 3',
                    status: _botStatus,
                    showRawState: true,
                    checking: _botRun == _Run.check,
                    onTap: _botRun == null ? _checkBot : null,
                  );

            final lockButton = _BigButton(
              label: '家の鍵',
              icon: Icons.lock_open,
              busy: _lockRun == _Run.cmd,
              color: theme.colorScheme.primary,
              onPressed: _lockRun == null ? _unlock : null,
            );
            final buttons = bot == null
                ? lockButton
                : IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _BigButton(
                                label: 'オートロック',
                                icon: Icons.smart_toy,
                                busy: _botRun == _Run.cmd,
                                color: Colors.orange.shade800,
                                onPressed: _botRun == null ? _runBot : null,
                              ),
                              const SizedBox(height: 12),
                              lockButton,
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 95.2,
                          child: _SwipeToConfirm(
                            key: const Key('bothSwipe'),
                            enabled: _botRun == null && _lockRun == null,
                            onConfirmed: _runBoth,
                          ),
                        ),
                      ],
                    ),
                  );

            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (c.maxHeight - 32).clamp(0.0, double.infinity),
                ),
                child: Column(
                  key: const Key('homeContent'),
                  // 収まるとき中央、溢れるときは 0 になり上寄せスクロール。
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    buttons,
                    if (_message != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        _message!,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: _messageIsError
                              ? theme.colorScheme.error
                              : theme.colorScheme.primary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    if (stack)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          lockCard,
                          if (botCard != null) ...[
                            const SizedBox(height: 8),
                            botCard,
                          ],
                        ],
                      )
                    else
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: lockCard),
                            if (botCard != null) ...[
                              const SizedBox(width: 8),
                              Expanded(child: botCard),
                            ],
                          ],
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      'カードをタップで状態を取得（1台1回・送信 +1）',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      '今月の送信 $_usage / 1,000（目安）',
                      style: theme.textTheme.bodyMedium,
                    ),
                    if (_usage >= 900)
                      Text(
                        '残りわずか',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  final String title;
  final DeviceStatus status;

  /// Bot は状態の生値（CHSesame2Status）も併記する。
  final bool showRawState;

  /// 取得中は null（連打・リップルなし）。
  final VoidCallback? onTap;

  /// GET 実行中は右上をスピナーにする。
  final bool checking;

  const _StatusCard({
    super.key,
    required this.title,
    required this.status,
    this.showRawState = false,
    this.onTap,
    this.checking = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Text('$label: $value', style: theme.textTheme.bodySmall),
    );
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        container: true,
        label: '$title の状態を確認',
        onTap: onTap,
        child: InkWell(
          excludeFromSemantics: true,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(title, style: theme.textTheme.titleMedium),
                    ),
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: checking
                          ? const CircularProgressIndicator(strokeWidth: 2)
                          : const Icon(Icons.refresh, size: 16),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1),
                  child: Text(
                    '状態: ${status.stateLabel}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (showRawState && status.state != null)
                  row('状態の生値', status.state!),
                row('電池', status.batteryLabel),
                row('電圧', status.voltageLabel),
                row('位置', status.positionLabel),
                row('デバイス時刻', status.timestampLabel),
                row(
                  '取得',
                  status.fetchedAt == null
                      ? '—'
                      : fetchedLabel(status.fetchedAt!),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BigButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool busy;
  final Color color;
  final VoidCallback? onPressed;

  const _BigButton({
    required this.label,
    required this.icon,
    required this.busy,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 76,
      child: FilledButton.icon(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: color,
          textStyle: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            fontFamily: 'NotoSansJP',
            fontFamilyFallback: ['NotoSansJP'],
          ),
        ),
        icon: busy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  color: Colors.white,
                ),
              )
            : Icon(icon, size: 28),
        label: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label, maxLines: 1),
        ),
      ),
    );
  }
}

/// 縦型 Swipe to confirm。つまみを下端から上端（100%）までドラッグで確定し、
/// 途中で離すとアニメーションで下に戻る。縦スクロール画面では子の縦ドラッグを
/// 優先させてスクロールと競合しないようにする。
class _SwipeToConfirm extends StatefulWidget {
  final bool enabled;
  final VoidCallback? onConfirmed;

  const _SwipeToConfirm({
    super.key,
    required this.enabled,
    required this.onConfirmed,
  });

  @override
  State<_SwipeToConfirm> createState() => _SwipeToConfirmState();
}

class _SwipeToConfirmState extends State<_SwipeToConfirm>
    with SingleTickerProviderStateMixin {
  static const double _thumbHeight = 44;
  static const String _label = 'スライドで両方解錠';

  double _progress = 0;
  double _backFrom = 0;
  bool _fired = false;
  late final AnimationController _back = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  )..addListener(_onBackTick);

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _SwipeToConfirm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _back.stop();
      _progress = 0;
      _fired = false;
    }
  }

  void _onBackTick() {
    if (!mounted) return;
    setState(() => _progress = _backFrom * (1 - _back.value));
  }

  void _startBack() {
    if (_progress <= 0) return;
    _backFrom = _progress;
    _back.forward(from: 0);
  }

  void _fire({required bool fromDrag}) {
    if (!widget.enabled) return;
    if (fromDrag && _fired) return;
    if (fromDrag) _fired = true;
    _back.stop();
    setState(() => _progress = 0);
    widget.onConfirmed?.call();
  }

  void _onDragStart(DragStartDetails _) {
    _back.stop();
    _fired = false;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled || _fired) return;
    final height = context.size?.height ?? 0;
    final travel = height - _thumbHeight;
    if (travel <= 0) return;
    final next = (_progress - (details.primaryDelta ?? 0) / travel).clamp(
      0.0,
      1.0,
    );
    if (next >= 1.0) {
      _fire(fromDrag: true);
    } else {
      setState(() => _progress = next);
    }
  }

  void _onDragEnd(DragEndDetails _) {
    _fired = false;
    _startBack();
  }

  void _onDragCancel() {
    _fired = false;
    _startBack();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = widget.enabled;
    return Semantics(
      button: true,
      container: true,
      enabled: enabled,
      label: _label,
      hint: 'タップでも両方解錠できます',
      onTap: enabled ? () => _fire(fromDrag: false) : null,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onVerticalDragStart: enabled ? _onDragStart : null,
          onVerticalDragUpdate: enabled ? _onDragUpdate : null,
          onVerticalDragEnd: enabled ? _onDragEnd : null,
          onVerticalDragCancel: enabled ? _onDragCancel : null,
          child: Opacity(
            opacity: enabled ? 1 : 0.4,
            child: Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                // つまみ（初期位置=下端）の上だけを使う。ドラッグ中の重なりは許容。
                Positioned.fill(
                  top: 22,
                  bottom: _thumbHeight + 2,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: RotatedBox(
                          key: const Key('swipeLabel'),
                          quarterTurns: 3,
                          child: Text(
                            _label,
                            maxLines: 1,
                            softWrap: false,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                              fontFamily: 'NotoSansJP',
                              fontFamilyFallback: const ['NotoSansJP'],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 4,
                  child: Icon(
                    Icons.arrow_upward,
                    size: 18,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
                Align(
                  alignment: Alignment(0, 1 - 2 * _progress),
                  child: SizedBox(
                    key: const Key('swipeThumb'),
                    height: _thumbHeight,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Center(
                          child: Icon(
                            Icons.keyboard_double_arrow_up,
                            color: Colors.white,
                            size: 26,
                          ),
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
}
