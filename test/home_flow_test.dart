import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sesame_unlock/home_page.dart';
import 'package:sesame_unlock/main.dart';
import 'package:sesame_unlock/models.dart';
import 'package:sesame_unlock/sesame_api.dart';
import 'package:sesame_unlock/settings_page.dart';
import 'package:sesame_unlock/storage.dart';

const String testSecret = '0123456789abcdef0123456789abcdef';
const String lockUuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
const String botUuid = '11111111-2222-3333-4444-555555555555';
const String testApiKey = 'api-key-for-test';
const String statusBody = '{"batteryPercentage":94,"CHSesame2Status":"locked"}';
const String detailedLockBody =
    '{"CHSesame2Status":"locked","batteryPercentage":94,'
    '"batteryVoltage":3.01,"position":0,"timestamp":1700000000}';
const String detailedBotBody =
    '{"CHSesame2Status":"moved","batteryPercentage":80,'
    '"batteryVoltage":2.9,"position":42,"timestamp":1700000000000}';

/// 実装と同じくローカル時刻で表示する（秒/ミリ秒どちらも同じ時刻になる）。
String localTimestampText(int epochMs) {
  final t = DateTime.fromMillisecondsSinceEpoch(epochMs);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}/${two(t.month)}/${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

AppConfig buildConfig({int? botScript}) => AppConfig(
  apiKey: testApiKey,
  lock: const DeviceConfig(uuid: lockUuid, secret: testSecret),
  bot: botScript == null
      ? null
      : BotConfig(uuid: botUuid, secret: testSecret, script: botScript),
);

class MemoryStore implements KeyValueStore {
  final Map<String, String> data;
  MemoryStore([Map<String, String>? initial]) : data = {...?initial};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async => data[key] = value;
}

MockClient mockClient(
  List<http.Request> log, {
  int status = 200,
  String body = '{}',
  Object? error,
}) {
  return MockClient((request) async {
    log.add(request);
    if (error != null) throw error;
    return http.Response(
      body,
      status,
      headers: {'content-type': 'application/json'},
    );
  });
}

/// デバイス別の詳細ステータスを返すクライアント（GET のみ想定）。
MockClient statusClient(List<http.Request> log) {
  return MockClient((request) async {
    log.add(request);
    return http.Response(
      request.url.path.endsWith(botUuid) ? detailedBotBody : detailedLockBody,
      200,
      headers: {'content-type': 'application/json'},
    );
  });
}

void setDisplay(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// 最上部の大ボタン本体（ラベル Text はボタン内で縦中央なので位置測定に使わない）。
Finder topButton() => find.byType(FilledButton).first;

Future<Storage> pumpHome(
  WidgetTester tester, {
  required AppConfig config,
  required http.Client client,
  MemoryStore? store,
  double textScale = 1.0,
  String? initialAction,
  ValueNotifier<String?>? liveAction,
}) async {
  final storage = Storage(store ?? MemoryStore());
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: HomePage(
        config: config,
        storage: storage,
        api: SesameApi(client: client),
        initialAction: initialAction,
        liveAction: liveAction,
      ),
    ),
  );
  await tester.pump();
  return storage;
}

Future<void> pumpSettings(
  WidgetTester tester, {
  required Storage storage,
  required http.Client client,
  AppConfig? config,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: SettingsPage(
        storage: storage,
        api: SesameApi(client: client),
        config: config,
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('1操作=1リクエスト', () {
    testWidgets('解錠タップ → POST 1回・GET 0回', (tester) async {
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(log),
      );

      await tester.tap(find.text('家の鍵'));
      await tester.pump();
      // 解錠に確認ダイアログは出さない。
      expect(find.byType(AlertDialog), findsNothing);

      await tester.pumpAndSettle();
      expect(log.length, 1);
      final req = log.single;
      expect(req.method, 'POST');
      expect(
        req.url.toString(),
        'https://app.candyhouse.co/api/sesame2/$lockUuid/cmd',
      );
      expect(req.headers['x-api-key'], testApiKey);
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      expect(body['cmd'], 83);
      expect(body['sign'], matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(
        utf8.decode(base64.decode(body['history'] as String)),
        'app-unlock',
      );
      expect(find.text('家の鍵を解錠しました（ドアの前でご確認ください）'), findsOneWidget);
      expect(await storage.usageCount(), 1);
    });

    testWidgets('起動（設定あり）→ 0リクエスト、ポーリングなし', (tester) async {
      final log = <http.Request>[];
      final store = MemoryStore({
        kApiKey: testApiKey,
        kLockUuid: lockUuid,
        kLockSecret: testSecret,
      });
      await tester.pumpWidget(
        SesameUnlockApp(
          storage: Storage(store),
          api: SesameApi(client: mockClient(log)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('家の鍵'), findsOneWidget);
      expect(find.text('オートロック'), findsNothing);
      expect(log, isEmpty);

      await tester.pump(const Duration(seconds: 30));
      expect(log, isEmpty);
    });

    testWidgets('初回起動（設定なし）→ 設定画面→保存→ホーム、0リクエスト', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final log = <http.Request>[];
      final store = MemoryStore();
      await tester.pumpWidget(
        SesameUnlockApp(
          storage: Storage(store),
          api: SesameApi(client: mockClient(log)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('設定'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('apiKey')), testApiKey);
      await tester.enterText(find.byKey(const Key('lockUuid')), lockUuid);
      await tester.enterText(find.byKey(const Key('lockSecret')), testSecret);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();

      expect(log, isEmpty);
      expect(store.data[kLockUuid], lockUuid);
      expect(find.text('家の鍵'), findsOneWidget);
    });

    testWidgets('ロックカードタップ → GET 1回・POST 0回、状態・電池・取得時刻', (tester) async {
      final log = <http.Request>[];
      await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(log, body: statusBody),
      );

      expect(find.text('状態: 未確認'), findsOneWidget);
      expect(find.text('電池: —'), findsOneWidget);
      expect(find.text('取得: —'), findsOneWidget);

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();

      expect(log.length, 1);
      expect(log.single.method, 'GET');
      expect(
        log.single.url.toString(),
        'https://app.candyhouse.co/api/sesame2/$lockUuid',
      );
      expect(find.text('状態: 施錠'), findsOneWidget);
      expect(find.text('電池: 94%'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^取得: \d{2}:\d{2}$')), findsOneWidget);
    });

    testWidgets('状態確認の失敗は前回値と取得時刻を保持する', (tester) async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        if (calls == 1) return http.Response(statusBody, 200);
        throw http.ClientException('offline');
      });
      await pumpHome(tester, config: buildConfig(), client: client);

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();
      expect(find.text('状態: 施錠'), findsOneWidget);

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('状態: 施錠'), findsOneWidget);
      expect(find.text('セサミ5の状態を取得できませんでした（前回値を表示）'), findsOneWidget);
    });

    testWidgets('連打5回 → POST 1回、クールダウン中は0回、3秒後に再送可', (tester) async {
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(log),
      );

      for (var i = 0; i < 5; i++) {
        await tester.tap(find.text('家の鍵'));
      }
      await tester.pumpAndSettle();
      expect(log.length, 1);

      await tester.tap(find.text('家の鍵'));
      await tester.pump();
      expect(find.text('少し待ってください'), findsOneWidget);
      expect(log.length, 1);
      expect(await storage.usageCount(), 1);

      await tester.pump(const Duration(seconds: 4));
      await tester.tap(find.text('家の鍵'));
      await tester.pumpAndSettle();
      expect(log.length, 2);
    });

    testWidgets('403 で自動リトライしない', (tester) async {
      final log = <http.Request>[];
      await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(log, status: 403),
      );

      await tester.tap(find.text('家の鍵'));
      await tester.pumpAndSettle();

      expect(log.length, 1);
      expect(find.text('キーまたはシークレットが違う可能性があります（設定を確認）'), findsOneWidget);
      await tester.pump(const Duration(seconds: 30));
      expect(log.length, 1);
    });

    for (final failure in <Object>[
      http.ClientException('offline'),
      TimeoutException('timeout'),
    ]) {
      testWidgets('${failure.runtimeType} → 1回だけで終わる（再送なし）、カウンタは+1', (
        tester,
      ) async {
        final log = <http.Request>[];
        final storage = await pumpHome(
          tester,
          config: buildConfig(),
          client: mockClient(log, error: failure),
        );

        await tester.tap(find.text('家の鍵'));
        await tester.pumpAndSettle();

        expect(log.length, 1);
        expect(find.text('送信できませんでした（自動では再送しません）'), findsOneWidget);
        expect(await storage.usageCount(), 1);
      });
    }

    for (final entry in {
      401: 'APIキーが未設定か無効です（設定を確認）',
      403: 'キーまたはシークレットが違う可能性があります（設定を確認）',
      404: 'デバイスが見つかりません（UUIDと登録状況を確認）',
      429: '今月のAPI上限に達しました（来月1日にリセット）',
      500: '送信できませんでした（HTTP 500）',
    }.entries) {
      testWidgets('HTTP ${entry.key} の文言', (tester) async {
        await pumpHome(
          tester,
          config: buildConfig(),
          client: mockClient(<http.Request>[], status: entry.key),
        );
        await tester.tap(find.text('家の鍵'));
        await tester.pumpAndSettle();
        expect(find.text(entry.value), findsOneWidget);
      });
    }
  });

  group('起動アクション（ウィジェット/ショートカット）', () {
    testWidgets('HomePage lock 初期アクション → POST 1回・GET 0回', (tester) async {
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(log),
        initialAction: launchActionLock,
      );
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(log.length, 1);
      final req = log.single;
      expect(req.method, 'POST');
      expect(req.url.path, '/api/sesame2/$lockUuid/cmd');
      expect(req.headers['x-api-key'], testApiKey);
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      expect(body['cmd'], 83);
      expect(
        utf8.decode(base64.decode(body['history'] as String)),
        'app-unlock',
      );
      expect(await storage.usageCount(), 1);

      // 再ビルド・ポーリング・リトライで追加実行されない。
      await tester.pump(const Duration(seconds: 10));
      expect(log.length, 1);
    });

    testWidgets('HomePage bot 初期アクション → Botに POST 1回・GET 0回', (tester) async {
      final log = <http.Request>[];
      await pumpHome(
        tester,
        config: buildConfig(botScript: 3),
        client: mockClient(log),
        initialAction: launchActionBot,
      );
      await tester.pumpAndSettle();

      expect(log.length, 1);
      expect(log.single.method, 'POST');
      expect(log.single.url.path, '/api/sesame2/$botUuid/cmd');
      final body = jsonDecode(log.single.body) as Map<String, dynamic>;
      expect(body['cmd'], 173);
      expect(utf8.decode(base64.decode(body['history'] as String)), 'app-bot3');
    });

    testWidgets('HomePage bot 初期アクション（Bot未設定）→ 0回', (tester) async {
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(log),
        initialAction: launchActionBot,
      );
      await tester.pumpAndSettle();

      expect(log, isEmpty);
      expect(await storage.usageCount(), 0);
    });

    testWidgets('HomePage アクションなし → 0回', (tester) async {
      final log = <http.Request>[];
      await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(log),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 10));

      expect(log, isEmpty);
    });

    testWidgets('SesameUnlockApp lock 初期アクション → POST 1回・GET 0回', (
      tester,
    ) async {
      final log = <http.Request>[];
      await tester.pumpWidget(
        SesameUnlockApp(
          storage: Storage(
            MemoryStore({
              kApiKey: testApiKey,
              kLockUuid: lockUuid,
              kLockSecret: testSecret,
            }),
          ),
          api: SesameApi(client: mockClient(log)),
          initialAction: launchActionLock,
        ),
      );
      await tester.pumpAndSettle();

      expect(log.length, 1);
      expect(log.single.method, 'POST');
      expect(log.single.url.path, '/api/sesame2/$lockUuid/cmd');
    });

    testWidgets('SesameUnlockApp bot 初期アクション → POST 1回・GET 0回', (tester) async {
      final log = <http.Request>[];
      await tester.pumpWidget(
        SesameUnlockApp(
          storage: Storage(
            MemoryStore({
              kApiKey: testApiKey,
              kLockUuid: lockUuid,
              kLockSecret: testSecret,
              kBotUuid: botUuid,
              kBotSecret: testSecret,
              kBotScript: '2',
            }),
          ),
          api: SesameApi(client: mockClient(log)),
          initialAction: launchActionBot,
        ),
      );
      await tester.pumpAndSettle();

      expect(log.length, 1);
      expect(log.single.method, 'POST');
      expect(log.single.url.path, '/api/sesame2/$botUuid/cmd');
      expect((jsonDecode(log.single.body) as Map<String, dynamic>)['cmd'], 172);
    });

    testWidgets('SesameUnlockApp 設定未完了＋lock 初期アクション → 設定画面・0回', (tester) async {
      final log = <http.Request>[];
      await tester.pumpWidget(
        SesameUnlockApp(
          storage: Storage(MemoryStore()),
          api: SesameApi(client: mockClient(log)),
          initialAction: launchActionLock,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('設定'), findsOneWidget);
      expect(log, isEmpty);
    });

    testWidgets('実行中の onAction は1回だけ実行し、再送しても二重POSTしない', (tester) async {
      final log = <http.Request>[];
      await tester.pumpWidget(
        SesameUnlockApp(
          storage: Storage(
            MemoryStore({
              kApiKey: testApiKey,
              kLockUuid: lockUuid,
              kLockSecret: testSecret,
            }),
          ),
          api: SesameApi(client: mockClient(log)),
        ),
      );
      await tester.pumpAndSettle();
      expect(log, isEmpty);

      void send(String action) {
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          launchActionChannel.name,
          launchActionChannel.codec.encodeMethodCall(
            MethodCall('onAction', action),
          ),
          (_) {},
        );
      }

      send(launchActionLock);
      await tester.pumpAndSettle();
      expect(log.length, 1);
      expect(log.single.method, 'POST');
      expect(log.single.url.path, '/api/sesame2/$lockUuid/cmd');

      send(launchActionLock);
      await tester.pump();
      expect(log.length, 1);
      expect(find.text('少し待ってください'), findsOneWidget);
    });
  });

  group('Bot 3', () {
    testWidgets('未設定ならボタンを表示しない', (tester) async {
      await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(<http.Request>[]),
      );
      expect(find.text('オートロック'), findsNothing);
    });

    testWidgets('ボタンは上=オートロック、下=家の鍵', (tester) async {
      await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(<http.Request>[]),
      );
      expect(
        tester.getTopLeft(find.text('オートロック')).dy,
        lessThan(tester.getTopLeft(find.text('家の鍵')).dy),
      );
      expect(find.text('セサミ5 を解錠'), findsNothing);
      expect(find.text('Bot 3 を起動'), findsNothing);
    });

    testWidgets('ダイアログなしでタップ即POST 1回・カウンタ+1', (tester) async {
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(log),
      );

      await tester.tap(find.text('オートロック'));
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);

      await tester.pumpAndSettle();
      expect(log.length, 1);
      expect(log.single.method, 'POST');
      expect(await storage.usageCount(), 1);
    });

    for (final n in [0, 3, 9]) {
      testWidgets('スクリプト$n → cmd ${170 + n} を POST 1回', (tester) async {
        final log = <http.Request>[];
        await pumpHome(
          tester,
          config: buildConfig(botScript: n),
          client: mockClient(log),
        );

        await tester.tap(find.text('オートロック'));
        await tester.pumpAndSettle();

        expect(log.length, 1);
        final req = log.single;
        expect(req.method, 'POST');
        expect(req.url.path, '/api/sesame2/$botUuid/cmd');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['cmd'], 170 + n);
        expect(
          utf8.decode(base64.decode(body['history'] as String)),
          'app-bot$n',
        );
        expect(find.text('オートロックを解錠しました（動作はクラウドから確認できません）'), findsOneWidget);
      });
    }

    testWidgets('連打・クールダウン5秒で2回目を出さない', (tester) async {
      final log = <http.Request>[];
      await pumpHome(
        tester,
        config: buildConfig(botScript: 2),
        client: mockClient(log),
      );

      await tester.tap(find.text('オートロック'));
      await tester.pumpAndSettle();
      expect(log.length, 1);

      await tester.pump(const Duration(seconds: 4));
      await tester.tap(find.text('オートロック'));
      await tester.pump();
      expect(find.text('少し待ってください'), findsOneWidget);
      expect(log.length, 1);

      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.text('オートロック'));
      await tester.pumpAndSettle();
      expect(log.length, 2);
    });
  });

  group('縦スライドで両方解錠', () {
    Future<void> dragToTop(WidgetTester tester) async {
      await tester.drag(
        find.byKey(const Key('bothSwipe')),
        const Offset(0, -220),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('上端までスライド → Bot3→セサミ5の順に各POST 1回・カウンタ+2', (tester) async {
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(botScript: 3),
        client: mockClient(log),
      );

      expect(find.text('スライドで両方解錠'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
      await dragToTop(tester);

      expect(find.byType(AlertDialog), findsNothing);
      expect(log.length, 2);
      expect(log[0].method, 'POST');
      expect(log[0].url.path, '/api/sesame2/$botUuid/cmd');
      final botBody = jsonDecode(log[0].body) as Map<String, dynamic>;
      expect(botBody['cmd'], 173);
      expect(
        utf8.decode(base64.decode(botBody['history'] as String)),
        'app-bot3',
      );
      expect(log[1].method, 'POST');
      expect(log[1].url.path, '/api/sesame2/$lockUuid/cmd');
      final lockBody = jsonDecode(log[1].body) as Map<String, dynamic>;
      expect(lockBody['cmd'], 83);
      expect(
        utf8.decode(base64.decode(lockBody['history'] as String)),
        'app-unlock',
      );
      expect(await storage.usageCount(), 2);
      expect(find.text('今月の送信 2 / 1,000（目安）'), findsOneWidget);
      expect(
        find.text(
          'オートロックを解錠しました（動作はクラウドから確認できません）\n'
          '家の鍵を解錠しました（ドアの前でご確認ください）',
        ),
        findsOneWidget,
      );
    });

    testWidgets('初期表示でラベル全文がつまみより上に出る（隠れない）', (tester) async {
      setDisplay(tester, const Size(360, 800));
      await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(<http.Request>[]),
      );

      final swipeRect = tester.getRect(find.byKey(const Key('bothSwipe')));
      final labelRect = tester.getRect(find.byKey(const Key('swipeLabel')));
      final thumbRect = tester.getRect(find.byKey(const Key('swipeThumb')));

      // つまみは初期表示で下端にある。
      expect(thumbRect.bottom, moreOrLessEquals(swipeRect.bottom));
      // ラベルは上端矢印とつまみの間の空き領域に収まる。
      expect(labelRect.top, greaterThanOrEqualTo(swipeRect.top));
      expect(labelRect.bottom, lessThanOrEqualTo(thumbRect.top));
      expect(labelRect.overlaps(thumbRect), isFalse);
    });

    testWidgets('途中で離す → 0回のまま、つまみがアニメーションで下に戻る', (tester) async {
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(log),
      );
      final thumb = find.byIcon(Icons.keyboard_double_arrow_up);
      final bottom = tester.getTopLeft(thumb).dy;

      // travel は 164 - 44 = 120。半分だけ上げて離す。
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('bothSwipe'))),
      );
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump();
      expect(tester.getTopLeft(thumb).dy, lessThan(bottom));
      expect(log, isEmpty);

      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.getTopLeft(thumb).dy, lessThan(bottom));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(thumb).dy, moreOrLessEquals(bottom));
      expect(log, isEmpty);
      expect(await storage.usageCount(), 0);
      expect(find.text('少し待ってください'), findsNothing);
    });

    for (final failBot in [true, false]) {
      testWidgets(
        failBot
            ? 'Bot失敗でも家の鍵は実行し、結果を区別表示（再送なし）'
            : '家の鍵失敗でもBotは実行し、結果を区別表示（再送なし）',
        (tester) async {
          final log = <http.Request>[];
          final client = MockClient((request) async {
            log.add(request);
            final isBot = request.url.path.contains(botUuid);
            if (isBot == failBot) return http.Response('', 500);
            return http.Response('{}', 200);
          });
          final storage = await pumpHome(
            tester,
            config: buildConfig(botScript: 1),
            client: client,
          );

          await dragToTop(tester);

          expect(log.length, 2);
          expect(log[0].url.path, '/api/sesame2/$botUuid/cmd');
          expect(log[1].url.path, '/api/sesame2/$lockUuid/cmd');
          expect(await storage.usageCount(), 2);
          final botLine = failBot
              ? 'オートロックを解錠できませんでした：送信できませんでした（HTTP 500）'
              : 'オートロックを解錠しました（動作はクラウドから確認できません）';
          final lockLine = failBot
              ? '家の鍵を解錠しました（ドアの前でご確認ください）'
              : '家の鍵を解錠できませんでした：送信できませんでした（HTTP 500）';
          expect(find.text('$botLine\n$lockLine'), findsOneWidget);

          await tester.pump(const Duration(seconds: 30));
          expect(log.length, 2);
        },
      );
    }

    testWidgets('Bot未設定 → スライダーなし、ボタンは従来幅', (tester) async {
      setDisplay(tester, const Size(360, 640));
      await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(<http.Request>[]),
      );

      expect(find.byKey(const Key('bothSwipe')), findsNothing);
      expect(find.text('スライドで両方解錠'), findsNothing);
      expect(find.text('オートロック'), findsNothing);
      expect(find.text('家の鍵'), findsOneWidget);
      expect(
        tester.getSize(find.byType(FilledButton)).width,
        moreOrLessEquals(360 - 32),
      );
    });

    testWidgets('スライダー高さ = 2ボタン分（上端〜下端）', (tester) async {
      setDisplay(tester, const Size(360, 800));
      await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(<http.Request>[]),
      );

      final buttons = find.byType(FilledButton);
      expect(buttons, findsNWidgets(2));
      final botRect = tester.getRect(buttons.at(0));
      final lockRect = tester.getRect(buttons.at(1));
      final swipeRect = tester.getRect(find.byKey(const Key('bothSwipe')));
      expect(swipeRect.top, moreOrLessEquals(botRect.top));
      expect(swipeRect.bottom, moreOrLessEquals(lockRect.bottom));
      expect(swipeRect.height, moreOrLessEquals(lockRect.bottom - botRect.top));
      expect(swipeRect.width, moreOrLessEquals(95.2));
      // ボタンはスライダー分狭くなる（カードの横には伸びない）。
      expect(lockRect.right, lessThan(swipeRect.left));
      expect(botRect.width, lessThan(360 - 32));
    });

    testWidgets('実行中はスライダーと両ボタンを無効化、完了後に再有効化', (tester) async {
      final log = <http.Request>[];
      final gate = Completer<http.Response>();
      await pumpHome(
        tester,
        config: buildConfig(botScript: 2),
        client: MockClient((request) {
          log.add(request);
          if (request.url.path.contains(botUuid)) return gate.future;
          return Future.value(http.Response('{}', 200));
        }),
      );

      await tester.drag(
        find.byKey(const Key('bothSwipe')),
        const Offset(0, -220),
      );
      await tester.pump();
      expect(log.length, 1);
      final busy = tester.widgetList<FilledButton>(find.byType(FilledButton));
      expect(busy.every((b) => b.onPressed == null), isTrue);

      // 実行中の再ドラッグでは送信されない。
      await tester.drag(
        find.byKey(const Key('bothSwipe')),
        const Offset(0, -220),
      );
      await tester.pump();
      expect(log.length, 1);

      gate.complete(http.Response('{}', 200));
      await tester.pumpAndSettle();
      expect(log.length, 2);
      final after = tester.widgetList<FilledButton>(find.byType(FilledButton));
      expect(after.every((b) => b.onPressed != null), isTrue);
    });

    testWidgets('クールダウン中は送信せず「少し待ってください」', (tester) async {
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(log),
      );

      await dragToTop(tester);
      expect(log.length, 2);

      await tester.drag(
        find.byKey(const Key('bothSwipe')),
        const Offset(0, -220),
      );
      await tester.pump();
      expect(find.text('少し待ってください'), findsOneWidget);
      expect(log.length, 2);
      expect(await storage.usageCount(), 2);
    });

    testWidgets('スクロール可能でも縦ドラッグでページがスクロールしない', (tester) async {
      setDisplay(tester, const Size(320, 480));
      final log = <http.Request>[];
      await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(log),
      );
      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
      expect(scrollable.position.maxScrollExtent, greaterThan(0));
      final before = scrollable.position.pixels;

      await dragToTop(tester);

      expect(log.length, 2);
      expect(scrollable.position.pixels, before);
    });

    testWidgets('スライダーはSemanticsでボタン操作できる', (tester) async {
      final handle = tester.ensureSemantics();
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(botScript: 4),
        client: mockClient(log),
      );

      final swipe = find.bySemanticsLabel('スライドで両方解錠');
      expect(swipe, findsOneWidget);
      final node = tester.getSemantics(swipe);
      expect(
        node,
        isSemantics(
          label: 'スライドで両方解錠',
          isButton: true,
          hasTapAction: true,
          isEnabled: true,
        ),
      );
      expect(node.hint, contains('両方解錠'));

      tester.semantics.tap(find.semantics.byLabel('スライドで両方解錠'));
      await tester.pumpAndSettle();
      expect(log.length, 2);
      expect(log[0].url.path, '/api/sesame2/$botUuid/cmd');
      expect(log[1].url.path, '/api/sesame2/$lockUuid/cmd');
      expect(await storage.usageCount(), 2);
      handle.dispose();
    });
  });

  group('カードタップで1台ずつ取得', () {
    testWidgets('ロックカードタップ → GET 1回・カウンタ+1、Botは未確認のまま', (tester) async {
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(botScript: 3),
        client: statusClient(log),
      );

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();

      expect(log.length, 1);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/sesame2/$lockUuid');
      expect(log.single.headers['x-api-key'], testApiKey);
      expect(await storage.usageCount(), 1);

      // セサミ5 だけ更新
      expect(find.text('状態: 施錠'), findsOneWidget);
      expect(find.text('電池: 94%'), findsOneWidget);
      expect(find.text('電圧: 3.01 V'), findsOneWidget);
      expect(find.text('位置: 0'), findsOneWidget);
      // Bot 3 は前回値（未取得）のまま
      expect(find.text('状態: 未確認'), findsOneWidget);
      expect(find.text('電池: —'), findsOneWidget);
      expect(find.text('セサミ5の状態を取得しました'), findsOneWidget);
      expect(find.text('今月の送信 1 / 1,000（目安）'), findsOneWidget);
    });

    testWidgets('Botカードタップ → GET 1回・カウンタ+1、ロックは未確認のまま', (tester) async {
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(botScript: 3),
        client: statusClient(log),
      );

      await tester.tap(find.byKey(const Key('cardBot')));
      await tester.pumpAndSettle();

      expect(log.length, 1);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/sesame2/$botUuid');
      expect(await storage.usageCount(), 1);

      // Bot 3 だけ更新（状態はラベル＋生値）
      expect(find.text('状態: 移動中（状態不明）'), findsOneWidget);
      expect(find.text('状態の生値: moved'), findsOneWidget);
      expect(find.text('電池: 80%'), findsOneWidget);
      expect(find.text('電圧: 2.9 V'), findsOneWidget);
      expect(find.text('位置: 42'), findsOneWidget);
      expect(
        find.text('デバイス時刻: ${localTimestampText(1700000000000)}'),
        findsOneWidget,
      );
      // セサミ5 は未確認のまま
      expect(find.text('状態: 未確認'), findsOneWidget);
      expect(find.text('Bot 3の状態を取得しました'), findsOneWidget);
      expect(find.text('今月の送信 1 / 1,000（目安）'), findsOneWidget);

      // 横並び・等高（Bot の方が項目が多いが同じ高さ）
      final lock = tester.getTopLeft(find.byKey(const Key('cardLock')));
      final botCard = tester.getTopLeft(find.byKey(const Key('cardBot')));
      expect(botCard.dy, moreOrLessEquals(lock.dy));
      expect(botCard.dx, greaterThan(lock.dx));
      expect(
        tester.getSize(find.byKey(const Key('cardBot'))).height,
        tester.getSize(find.byKey(const Key('cardLock'))).height,
      );
    });

    testWidgets('Bot未設定 → GET 1回・カウンタ+1、状態を確認ボタンは無い', (tester) async {
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(log, body: detailedLockBody),
      );

      expect(find.textContaining('状態を確認'), findsNothing);
      expect(find.textContaining('2台分'), findsNothing);
      expect(find.byKey(const Key('cardBot')), findsNothing);

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();

      expect(log.length, 1);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/sesame2/$lockUuid');
      expect(await storage.usageCount(), 1);
      expect(find.text('電圧: 3.01 V'), findsOneWidget);
      expect(find.text('位置: 0'), findsOneWidget);
      expect(
        find.text('デバイス時刻: ${localTimestampText(1700000000000)}'),
        findsOneWidget,
      );
    });

    testWidgets('片方失敗 → 成功した側は更新、失敗側は前回値', (tester) async {
      final log = <http.Request>[];
      var lockCalls = 0;
      final client = MockClient((request) async {
        log.add(request);
        if (request.url.path.endsWith(lockUuid)) {
          lockCalls++;
          return lockCalls == 1
              ? http.Response(detailedLockBody, 200)
              : http.Response('', 500);
        }
        return http.Response(detailedBotBody, 200);
      });
      final storage = await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: client,
      );

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cardBot')));
      await tester.pumpAndSettle();
      expect(find.text('電池: 94%'), findsOneWidget);
      expect(find.text('電池: 80%'), findsOneWidget);

      // ロックだけ失敗 → 成功済みのそのカードは前回値のまま
      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();

      expect(log.length, 3);
      expect(find.text('状態: 施錠'), findsOneWidget);
      expect(find.text('電池: 94%'), findsOneWidget);
      expect(find.text('電圧: 3.01 V'), findsOneWidget);
      expect(find.text('位置: 0'), findsOneWidget);
      expect(find.text('セサミ5の状態を取得できませんでした（前回値を表示）'), findsOneWidget);
      // Bot 3 は前回の取得成功のまま
      expect(find.text('電池: 80%'), findsOneWidget);
      expect(await storage.usageCount(), 3);
    });

    testWidgets('両方失敗 → 前回値のままエラー表示（2回タップ=2GET）', (tester) async {
      final log = <http.Request>[];
      var calls = 0;
      final client = MockClient((request) async {
        log.add(request);
        calls++;
        if (calls <= 2) {
          return http.Response(
            request.url.path.endsWith(lockUuid)
                ? detailedLockBody
                : detailedBotBody,
            200,
          );
        }
        throw http.ClientException('offline');
      });
      final storage = await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: client,
      );

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cardBot')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();
      expect(find.text('セサミ5の状態を取得できませんでした（前回値を表示）'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cardBot')));
      await tester.pumpAndSettle();

      expect(log.length, 4);
      expect(find.text('状態: 施錠'), findsOneWidget);
      expect(find.text('電池: 94%'), findsOneWidget);
      expect(find.text('電池: 80%'), findsOneWidget);
      expect(find.text('Bot 3の状態を取得できませんでした（前回値を表示）'), findsOneWidget);
      expect(await storage.usageCount(), 4);
    });

    testWidgets('型違い・欠落フィールドは「—」表示で落ちない', (tester) async {
      final log = <http.Request>[];
      await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(
          log,
          body:
              '{"CHSesame2Status":123,"batteryPercentage":"94",'
              '"batteryVoltage":{},"position":[1],"timestamp":"2023-11-15"}',
        ),
      );

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();

      expect(log.length, 1);
      expect(find.text('状態: —'), findsOneWidget);
      expect(find.text('電池: —'), findsOneWidget);
      expect(find.text('電圧: —'), findsOneWidget);
      expect(find.text('位置: —'), findsOneWidget);
      expect(find.text('デバイス時刻: —'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^取得: \d{2}:\d{2}$')), findsOneWidget);
      expect(find.text('セサミ5の状態を取得しました'), findsOneWidget);
    });
  });

  group('実行中・レイアウト', () {
    testWidgets('GET実行中の再タップは追加リクエストなし', (tester) async {
      final log = <http.Request>[];
      final gate = Completer<http.Response>();
      await pumpHome(
        tester,
        config: buildConfig(),
        client: MockClient((request) {
          log.add(request);
          return gate.future;
        }),
      );

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pump();
      expect(log.length, 1);
      // 実行中は右上がスピナー
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pump();
      expect(log.length, 1);

      gate.complete(
        http.Response(
          statusBody,
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      await tester.pumpAndSettle();

      expect(log.length, 1);
      expect(find.text('状態: 施錠'), findsOneWidget);
    });

    testWidgets('取得実行中も他方のカードは叩ける（各1回）', (tester) async {
      final log = <http.Request>[];
      final gate = Completer<http.Response>();
      await pumpHome(
        tester,
        config: buildConfig(botScript: 3),
        client: MockClient((request) {
          log.add(request);
          if (request.url.path.endsWith(lockUuid)) return gate.future;
          return Future.value(http.Response(detailedBotBody, 200));
        }),
      );

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('cardBot')));
      await tester.pump();
      await tester.pump();

      expect(log.length, 2);
      expect(log[0].url.path, '/api/sesame2/$lockUuid');
      expect(log[1].url.path, '/api/sesame2/$botUuid');
      expect(find.text('状態: 移動中（状態不明）'), findsOneWidget);

      gate.complete(http.Response(detailedLockBody, 200));
      await tester.pumpAndSettle();
      expect(log.length, 2);
      expect(find.text('状態: 施錠'), findsOneWidget);
    });

    testWidgets('解錠中はロックカード無効（GET 0回）', (tester) async {
      final log = <http.Request>[];
      final gate = Completer<http.Response>();
      await pumpHome(
        tester,
        config: buildConfig(),
        client: MockClient((request) {
          log.add(request);
          return gate.future;
        }),
      );

      await tester.tap(find.text('家の鍵'));
      await tester.pump();
      expect(log.length, 1);

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pump();
      expect(log.length, 1);

      gate.complete(http.Response('{}', 200));
      await tester.pumpAndSettle();
      expect(log.length, 1);
      expect(log.single.method, 'POST');
    });

    testWidgets('GET失敗でもカウンタ+1、前回値を保持', (tester) async {
      var calls = 0;
      final storage = await pumpHome(
        tester,
        config: buildConfig(),
        client: MockClient((request) async {
          calls++;
          if (calls == 1) return http.Response(detailedLockBody, 200);
          throw http.ClientException('offline');
        }),
      );

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();

      expect(calls, 2);
      // 失敗しても送信分は +1（成功1 + 失敗1）
      expect(await storage.usageCount(), 2);
      expect(find.text('電池: 94%'), findsOneWidget);
      expect(find.text('セサミ5の状態を取得できませんでした（前回値を表示）'), findsOneWidget);
    });

    testWidgets('初回失敗 → 前回値の注記なし、状態は未確認', (tester) async {
      final storage = await pumpHome(
        tester,
        config: buildConfig(),
        client: MockClient((request) async {
          throw http.ClientException('offline');
        }),
      );

      await tester.tap(find.byKey(const Key('cardLock')));
      await tester.pumpAndSettle();

      expect(await storage.usageCount(), 1);
      expect(find.text('セサミ5の状態を取得できませんでした'), findsOneWidget);
      expect(find.textContaining('前回値を表示'), findsNothing);
      expect(find.text('状態: 未確認'), findsOneWidget);
      expect(find.text('取得: —'), findsOneWidget);
    });

    testWidgets('Bot未設定 → カード1枚が全幅', (tester) async {
      setDisplay(tester, const Size(360, 640));
      await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(<http.Request>[]),
      );

      expect(find.byKey(const Key('cardBot')), findsNothing);
      expect(find.text('オートロック'), findsNothing);
      expect(
        tester.getSize(find.byKey(const Key('cardLock'))).width,
        moreOrLessEquals(360 - 32),
      );
    });

    testWidgets('状態を確認ボタンは廃止され、ヒントで発見性を担保', (tester) async {
      await pumpHome(
        tester,
        config: buildConfig(botScript: 1),
        client: mockClient(<http.Request>[]),
      );

      expect(find.textContaining('状態を確認'), findsNothing);
      expect(find.textContaining('2台分'), findsNothing);
      expect(find.text('カードをタップで状態を取得（1台1回・送信 +1）'), findsOneWidget);
    });

    testWidgets('360x800 で内容が縦中央', (tester) async {
      setDisplay(tester, const Size(360, 800));
      await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(<http.Request>[]),
      );

      final bodyTop = tester.getRect(find.byType(AppBar)).bottom;
      final contentTop = tester.getTopLeft(topButton()).dy;
      final contentBottom = tester
          .getBottomLeft(find.text('今月の送信 0 / 1,000（目安）'))
          .dy;
      final topGap = contentTop - (bodyTop + 16);
      final bottomGap = (800 - 16) - contentBottom;

      expect(topGap, greaterThan(0));
      expect((topGap - bottomGap).abs(), lessThanOrEqualTo(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('狭幅320では縦積み・スクロール', (tester) async {
      setDisplay(tester, const Size(320, 640));
      await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(<http.Request>[]),
      );

      final lock = tester.getTopLeft(find.byKey(const Key('cardLock')));
      final bot = tester.getTopLeft(find.byKey(const Key('cardBot')));
      expect(lock.dx, moreOrLessEquals(bot.dx));
      expect(bot.dy, greaterThan(lock.dy));
      expect(tester.takeException(), isNull);
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable))
            .position
            .maxScrollExtent,
        greaterThan(0),
      );
    });

    testWidgets('文字拡大1.5倍では縦積み・スクロール', (tester) async {
      setDisplay(tester, const Size(360, 640));
      await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(<http.Request>[]),
        textScale: 1.5,
      );

      final lock = tester.getTopLeft(find.byKey(const Key('cardLock')));
      final bot = tester.getTopLeft(find.byKey(const Key('cardBot')));
      expect(lock.dx, moreOrLessEquals(bot.dx));
      expect(bot.dy, greaterThan(lock.dy));
      expect(tester.takeException(), isNull);
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable))
            .position
            .maxScrollExtent,
        greaterThan(0),
      );
    });

    testWidgets('320x480 で溢れても先頭ボタンはclipされない', (tester) async {
      setDisplay(tester, const Size(320, 480));
      await pumpHome(
        tester,
        config: buildConfig(botScript: 0),
        client: mockClient(<http.Request>[]),
      );

      final bodyTop = tester.getRect(find.byType(AppBar)).bottom;
      expect(tester.getTopLeft(topButton()).dy, moreOrLessEquals(bodyTop + 16));
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable))
            .position
            .maxScrollExtent,
        greaterThan(0),
      );
    });

    testWidgets('カードはボタンとしてセマンティクスを持つ', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(<http.Request>[]),
      );

      final card = find.bySemanticsLabel(RegExp('セサミ5 の状態を確認'));
      expect(card, findsOneWidget);
      final node = tester.getSemantics(card);
      expect(node, isSemantics(isButton: true, hasTapAction: true));
      expect(node.label, contains('セサミ5 の状態を確認'));
      handle.dispose();
    });
  });

  group('GETレスポンスのパース', () {
    Future<DeviceStatus> parse(String body) async {
      final api = SesameApi(
        client: MockClient((_) async => http.Response(body, 200)),
      );
      final result = await api.fetchStatus(apiKey: testApiKey, uuid: lockUuid);
      expect(result.ok, isTrue);
      return result.status!;
    }

    test('詳細フィールド（電圧・位置・秒timestamp）', () async {
      final s = await parse(detailedLockBody);
      expect(s.state, 'locked');
      expect(s.battery, 94);
      expect(s.batteryVoltage, 3.01);
      expect(s.position, 0);
      expect(s.timestamp, DateTime.fromMillisecondsSinceEpoch(1700000000000));
      expect(s.fetchedAt, isNotNull);
    });

    test('ミリ秒timestampも秒と同じローカル時刻になる', () async {
      final s = await parse(detailedBotBody);
      expect(s.timestamp, DateTime.fromMillisecondsSinceEpoch(1700000000000));
    });

    test('欠落・型違いはnull（表示は「—」）', () async {
      final s = await parse(
        '{"CHSesame2Status":123,"batteryPercentage":"94",'
        '"batteryVoltage":{},"position":[1],"timestamp":"2023-11-15"}',
      );
      expect(s.state, isNull);
      expect(s.battery, isNull);
      expect(s.batteryVoltage, isNull);
      expect(s.position, isNull);
      expect(s.timestamp, isNull);
    });

    test('取得済みで状態が無ければ「—」、未取得は「未確認」', () {
      expect(const DeviceStatus().stateLabel, '未確認');
      expect(DeviceStatus(fetchedAt: DateTime(2026)).stateLabel, '—');
      expect(const DeviceStatus(state: 'locked').stateLabel, '施錠');
    });

    test('妥当でないtimestampはnull', () async {
      expect((await parse('{"timestamp":123}')).timestamp, isNull);
      expect((await parse('{"timestamp":0}')).timestamp, isNull);
      expect((await parse('{"timestamp":1e300}')).timestamp, isNull);
    });
  });

  group('設定', () {
    testWidgets('保存はAPIコールなし、シークレットはマスク表示', (tester) async {
      final log = <http.Request>[];
      final store = MemoryStore();
      await pumpSettings(
        tester,
        storage: Storage(store),
        client: mockClient(log),
      );

      expect(
        tester.widget<TextField>(find.byKey(const Key('apiKey'))).obscureText,
        isTrue,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('lockSecret')))
            .obscureText,
        isTrue,
      );

      await tester.enterText(find.byKey(const Key('apiKey')), testApiKey);
      await tester.enterText(find.byKey(const Key('lockUuid')), lockUuid);
      await tester.enterText(find.byKey(const Key('lockSecret')), testSecret);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();

      expect(log, isEmpty);
      expect(store.data[kApiKey], testApiKey);
      expect(store.data[kLockUuid], lockUuid);
      expect(store.data[kLockSecret], testSecret);
      expect(store.data[kBotUuid], '');
      expect(store.data[kBotSecret], '');
      expect(find.text('保存しました'), findsOneWidget);
    });

    testWidgets('Botは片方だけなら保存できない', (tester) async {
      final store = MemoryStore();
      await pumpSettings(
        tester,
        storage: Storage(store),
        client: mockClient(<http.Request>[]),
      );

      await tester.enterText(find.byKey(const Key('apiKey')), testApiKey);
      await tester.enterText(find.byKey(const Key('lockUuid')), lockUuid);
      await tester.enterText(find.byKey(const Key('lockSecret')), testSecret);
      await tester.enterText(find.byKey(const Key('botUuid')), botUuid);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();

      expect(find.textContaining('両方入力するか両方空'), findsOneWidget);
      expect(store.data[kApiKey], isNull);
    });

    testWidgets('Bot 2項目とスクリプト番号を保存できる', (tester) async {
      final store = MemoryStore();
      await pumpSettings(
        tester,
        storage: Storage(store),
        client: mockClient(<http.Request>[]),
      );

      await tester.enterText(find.byKey(const Key('apiKey')), testApiKey);
      await tester.enterText(find.byKey(const Key('lockUuid')), lockUuid);
      await tester.enterText(find.byKey(const Key('lockSecret')), testSecret);
      await tester.enterText(find.byKey(const Key('botUuid')), botUuid);
      await tester.enterText(find.byKey(const Key('botSecret')), testSecret);

      await tester.tap(find.byKey(const Key('botScript')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('7').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();

      expect(store.data[kBotUuid], botUuid);
      expect(store.data[kBotSecret], testSecret);
      expect(store.data[kBotScript], '7');
      final loaded = await Storage(store).load();
      expect(loaded!.bot!.script, 7);
    });

    testWidgets('接続確認は押した時だけ GET 1回、secretは未検証と明記', (tester) async {
      final log = <http.Request>[];
      final store = MemoryStore();
      final storage = Storage(store);
      await pumpSettings(
        tester,
        storage: storage,
        client: mockClient(log, body: statusBody),
      );

      await tester.enterText(find.byKey(const Key('apiKey')), testApiKey);
      await tester.enterText(find.byKey(const Key('lockUuid')), lockUuid);
      expect(log, isEmpty);

      await tester.tap(find.byKey(const Key('testConnection')));
      await tester.pumpAndSettle();

      expect(log.length, 1);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/sesame2/$lockUuid');
      expect(find.textContaining('キーとUUIDは有効'), findsOneWidget);
      expect(find.textContaining('状態: 施錠・電池 94%'), findsOneWidget);
      expect(find.textContaining('secretは未検証'), findsWidgets);
      expect(await storage.usageCount(), 1);
    });

    testWidgets('接続確認が401でも保存はできる（APIコール増なし）', (tester) async {
      final log = <http.Request>[];
      final store = MemoryStore();
      await pumpSettings(
        tester,
        storage: Storage(store),
        client: mockClient(log, status: 401),
      );

      await tester.enterText(find.byKey(const Key('apiKey')), testApiKey);
      await tester.enterText(find.byKey(const Key('lockUuid')), lockUuid);
      await tester.enterText(find.byKey(const Key('lockSecret')), testSecret);

      await tester.tap(find.byKey(const Key('testConnection')));
      await tester.pumpAndSettle();
      expect(log.length, 1);
      expect(find.textContaining('APIキーが未設定か無効です'), findsOneWidget);
      expect(find.textContaining('secretは未検証'), findsWidgets);

      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(log.length, 1);
      expect(store.data[kApiKey], testApiKey);
      expect(find.text('保存しました'), findsOneWidget);
    });
  });

  group('月次カウンタ', () {
    test('月が変わると0にリセットされる', () async {
      final store = MemoryStore({kUsageMonth: '2000-01', kUsageCount: '7'});
      final storage = Storage(store);
      expect(await storage.usageCount(), 0);

      await storage.recordUsage();
      expect(await storage.usageCount(), 1);
      expect(store.data[kUsageMonth], monthKey(DateTime.now()));
      expect(store.data[kUsageCount], '1');
    });

    testWidgets('前月の値は0として表示する', (tester) async {
      final store = MemoryStore({kUsageMonth: '2000-01', kUsageCount: '7'});
      await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(<http.Request>[]),
        store: store,
      );
      expect(find.text('今月の送信 0 / 1,000（目安）'), findsOneWidget);
    });

    testWidgets('900以上で残りわずか', (tester) async {
      final store = MemoryStore({
        kUsageMonth: monthKey(DateTime.now()),
        kUsageCount: '950',
      });
      await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(<http.Request>[]),
        store: store,
      );
      expect(find.text('今月の送信 950 / 1,000（目安）'), findsOneWidget);
      expect(find.text('残りわずか'), findsOneWidget);
    });

    testWidgets('失敗でも+1、成功後に表示が更新される', (tester) async {
      final log = <http.Request>[];
      final storage = await pumpHome(
        tester,
        config: buildConfig(),
        client: mockClient(log, status: 500),
      );
      await tester.tap(find.text('家の鍵'));
      await tester.pumpAndSettle();
      expect(await storage.usageCount(), 1);
      expect(find.text('今月の送信 1 / 1,000（目安）'), findsOneWidget);
    });
  });
}
