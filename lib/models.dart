/// 設定・状態・月次カウンタのモデルと、小さなバリデーション/表示ヘルパ。
library;

/// Free プランの API リクエスト上限（目安表示用）。
const int monthlyLimit = 1000;

/// ウィジェット/ショートカット起動時のアクション（MainActivity の data URI と対応）。
const String launchActionBot = 'bot';
const String launchActionLock = 'lock';

final RegExp _uuidRe = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);
final RegExp _secretRe = RegExp(r'^[0-9a-fA-F]{32}$');

bool isValidUuid(String v) => _uuidRe.hasMatch(v);
bool isValidSecret(String v) => _secretRe.hasMatch(v);

class DeviceConfig {
  final String uuid;
  final String secret;
  const DeviceConfig({required this.uuid, required this.secret});
}

class BotConfig extends DeviceConfig {
  /// 0〜9。cmd = 170 + script。
  final int script;
  const BotConfig({
    required super.uuid,
    required super.secret,
    this.script = 0,
  });
}

class AppConfig {
  final String apiKey;
  final DeviceConfig lock;
  final BotConfig? bot;
  const AppConfig({required this.apiKey, required this.lock, this.bot});
}

/// GET /api/sesame2/{uuid} の結果を保持するローカル値（前回取得値）。
class DeviceStatus {
  /// locked / unlocked / moved / null（未取得・不明）。
  final String? state;
  final int? battery;

  /// 電池電圧（V）。
  final double? batteryVoltage;

  /// 位置の生値。
  final num? position;

  /// デバイス側時刻（epoch 秒/ミリ秒をローカル時刻に変換済み）。
  final DateTime? timestamp;
  final DateTime? fetchedAt;
  const DeviceStatus({
    this.state,
    this.battery,
    this.batteryVoltage,
    this.position,
    this.timestamp,
    this.fetchedAt,
  });

  /// 取得済みで値が無い/型違いなら「—」。未取得なら「未確認」。
  String get stateLabel => state == null && fetchedAt != null
      ? '—'
      : switch (state) {
          'unlocked' => '解錠',
          'locked' => '施錠',
          'moved' => '移動中（状態不明）',
          _ => '未確認',
        };

  String get batteryLabel => battery == null ? '—' : '$battery%';

  /// 小数 1〜2 桁（末尾 0 は落とす）。未取得・型違いは「—」。
  String get voltageLabel {
    final v = batteryVoltage;
    if (v == null) return '—';
    final s = v.toStringAsFixed(2);
    return '${s.endsWith('0') ? s.substring(0, s.length - 1) : s} V';
  }

  String get positionLabel => position == null ? '—' : '$position';

  String get timestampLabel {
    final t = timestamp;
    if (t == null) return '—';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}/${two(t.month)}/${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }
}

/// 取得時刻の併記。日付が変わったら日付も出す（古い値を現在と誤認させない）。
String fetchedLabel(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final hm =
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  if (t.year == n.year && t.month == n.month && t.day == n.day) return hm;
  return '${t.month}/${t.day} $hm';
}

/// 端末ローカルの月キー（サーバの毎月1日リセットに合わせる）。
String monthKey(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}';

/// API エラー共通の文言（D1 の表）。
String sendErrorText(int? code) => switch (code) {
  401 => 'APIキーが未設定か無効です（設定を確認）',
  403 => 'キーまたはシークレットが違う可能性があります（設定を確認）',
  404 => 'デバイスが見つかりません（UUIDと登録状況を確認）',
  429 => '今月のAPI上限に達しました（来月1日にリセット）',
  null => '送信できませんでした（自動では再送しません）',
  _ => '送信できませんでした（HTTP $code）',
};
