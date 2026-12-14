/// SESAME Web API（REST）クライアント。
///
/// 1操作=1リクエスト。リトライ・ポーリング・自動取得はここにも置かない。
/// secret は署名にだけ使い、ログにも例外文にも出さない。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';

import 'models.dart';

const String apiBaseUrl = 'https://app.candyhouse.co';
const Duration apiTimeout = Duration(seconds: 10);

/// AES-128-CMAC。
Uint8List cmac(List<int> key, List<int> data) {
  final mac = CMac.fromCipher(AESEngine())
    ..init(KeyParameter(Uint8List.fromList(key)));
  final input = Uint8List.fromList(data);
  mac.update(input, 0, input.length);
  final out = Uint8List(16);
  mac.doFinal(out, 0);
  return out;
}

/// epoch 秒 uint32 LE の [1:4] 3バイトに対する AES-CMAC を 32桁 hex で返す。
String sesameSign(String secretHex, int timestampSeconds) {
  final secret = _hexToBytes(secretHex);
  final le = ByteData(4)..setUint32(0, timestampSeconds, Endian.little);
  final message = le.buffer.asUint8List().sublist(1, 4);
  return _toHex(cmac(secret, message));
}

Uint8List _hexToBytes(String hex) {
  if (hex.length.isOdd) throw const FormatException('odd hex');
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String _toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// 1回の呼び出し結果。code == null は通信断/タイムアウト。
class ApiResult {
  final int? code;
  final DeviceStatus? status;
  const ApiResult(this.code, [this.status]);

  bool get ok => code != null && code! >= 200 && code! < 300;
  bool get offline => code == null;
}

String? _asString(Object? v) => v is String ? v : null;
num? _asNum(Object? v) => v is num ? v : null;

/// デバイス側 timestamp。千億以上はミリ秒、未満は秒とみなし、
/// 2000〜2100 年の範囲だけ採用する。欠落・型違い・単位不明は null（表示は「—」）。
DateTime? _parseTimestamp(Object? v) {
  final n = _asNum(v)?.toDouble();
  if (n == null || !n.isFinite || n <= 0) return null;
  final ms = n >= 1e11 ? n : n * 1000;
  if (ms < 946684800000 || ms >= 4102444800000) return null;
  return DateTime.fromMillisecondsSinceEpoch(ms.round());
}

class SesameApi {
  final http.Client client;
  final String baseUrl;

  SesameApi({http.Client? client, this.baseUrl = apiBaseUrl})
    : client = client ?? http.Client();

  /// 解錠 / Bot スクリプト。呼び出し1回につき POST 1回だけ。
  Future<ApiResult> sendCmd({
    required String apiKey,
    required String uuid,
    required String secret,
    required int cmd,
    required String historyTag,
  }) async {
    final body = jsonEncode({
      'cmd': cmd,
      'history': base64.encode(utf8.encode(historyTag)),
      'sign': sesameSign(secret, DateTime.now().millisecondsSinceEpoch ~/ 1000),
    });
    try {
      final res = await client
          .post(
            Uri.parse('$baseUrl/api/sesame2/$uuid/cmd'),
            headers: {'x-api-key': apiKey, 'Content-Type': 'application/json'},
            body: body,
          )
          .timeout(apiTimeout);
      return ApiResult(res.statusCode);
    } catch (_) {
      return const ApiResult(null);
    }
  }

  /// 手動「状態を確認」/ 設定の接続確認。呼び出し1回につき GET 1回だけ。
  Future<ApiResult> fetchStatus({
    required String apiKey,
    required String uuid,
  }) async {
    try {
      final res = await client
          .get(
            Uri.parse('$baseUrl/api/sesame2/$uuid'),
            headers: {'x-api-key': apiKey},
          )
          .timeout(apiTimeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return ApiResult(res.statusCode);
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) {
        return ApiResult(res.statusCode);
      }
      return ApiResult(
        res.statusCode,
        DeviceStatus(
          state: _asString(decoded['CHSesame2Status']),
          battery: _asNum(decoded['batteryPercentage'])?.toInt(),
          batteryVoltage: _asNum(decoded['batteryVoltage'])?.toDouble(),
          position: _asNum(decoded['position']),
          timestamp: _parseTimestamp(decoded['timestamp']),
          fetchedAt: DateTime.now(),
        ),
      );
    } catch (_) {
      return const ApiResult(null);
    }
  }
}
