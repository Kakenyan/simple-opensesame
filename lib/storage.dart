/// 端末内保存。flutter_secure_storage に設定6キーと月次カウンタ2キーを置く。
///
/// 保存・読込だけ。ネットワークには触らない。
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'models.dart';

const String kApiKey = 'sesame.apiKey';
const String kLockUuid = 'sesame.lockUuid';
const String kLockSecret = 'sesame.lockSecret';
const String kBotUuid = 'sesame.botUuid';
const String kBotSecret = 'sesame.botSecret';
const String kBotScript = 'sesame.botScript';
const String kUsageMonth = 'usage.month';
const String kUsageCount = 'usage.count';

/// テストで差し替えられる最小の保存先。
abstract class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class SecureKeyValueStore implements KeyValueStore {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

class Storage {
  final KeyValueStore store;
  Storage(this.store);

  factory Storage.secure() => Storage(SecureKeyValueStore());

  Future<AppConfig?> load() async {
    final apiKey = await store.read(kApiKey);
    final lockUuid = await store.read(kLockUuid);
    final lockSecret = await store.read(kLockSecret);
    if (apiKey == null || lockUuid == null || lockSecret == null) return null;
    if (apiKey.isEmpty || lockUuid.isEmpty || lockSecret.isEmpty) return null;

    final botUuid = await store.read(kBotUuid);
    final botSecret = await store.read(kBotSecret);
    BotConfig? bot;
    if (botUuid != null &&
        botUuid.isNotEmpty &&
        botSecret != null &&
        botSecret.isNotEmpty) {
      final script = int.tryParse(await store.read(kBotScript) ?? '') ?? 0;
      bot = BotConfig(uuid: botUuid, secret: botSecret, script: script);
    }

    return AppConfig(
      apiKey: apiKey,
      lock: DeviceConfig(uuid: lockUuid, secret: lockSecret),
      bot: bot,
    );
  }

  Future<void> save(AppConfig config) async {
    await store.write(kApiKey, config.apiKey);
    await store.write(kLockUuid, config.lock.uuid);
    await store.write(kLockSecret, config.lock.secret);
    final bot = config.bot;
    await store.write(kBotUuid, bot?.uuid ?? '');
    await store.write(kBotSecret, bot?.secret ?? '');
    await store.write(kBotScript, '${bot?.script ?? 0}');
  }

  /// 今月の送信回数。月が変わっていれば 0。
  Future<int> usageCount() async {
    final month = await store.read(kUsageMonth);
    if (month != monthKey(DateTime.now())) return 0;
    return int.tryParse(await store.read(kUsageCount) ?? '') ?? 0;
  }

  /// リクエスト送信直前に +1（ローカルで弾いたタップでは呼ばない）。
  Future<void> recordUsage() async {
    final count = await usageCount();
    await store.write(kUsageMonth, monthKey(DateTime.now()));
    await store.write(kUsageCount, '${count + 1}');
  }
}
