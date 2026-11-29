import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:finance_app/app/app.dart';
import 'package:finance_app/app/main_screen.dart';
import 'package:finance_app/core/network/api_client.dart';
import 'package:finance_app/features/ai/presentation/screens/assistant_screen.dart';
import 'package:finance_app/features/ai/presentation/screens/insights_screen.dart';
import 'package:finance_app/features/ai/presentation/screens/smart_search_screen.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';

import 'helpers/fake_backend.dart';
import 'helpers/memory_session_store.dart';

// Mạng chập chờn: app không được văng, dữ liệu không được mất
void main() {
  const modes = {
    'mất mạng': 'offline',
    'máy chủ lỗi 500': 'error',
    'máy chủ treo': 'hang',
  };

  for (final mode in modes.entries) {
    testWidgets('Khi ${mode.key}: vẫn ghi được, đồng bộ lại sau, màn AI không văng', (t) async {
      final server = FakeBackend();
      String? failing;
      final client = MockClient((request) {
        switch (failing) {
          case 'offline':
            throw http.ClientException('Không có mạng', request.url);
          case 'error':
            return Future.value(http.Response.bytes(utf8.encode('{"error":{"message":"Lỗi máy chủ"}}'), 500));
          case 'hang':
            return Completer<http.Response>().future;
        }
        // request đã gửi thì không gửi lại được, chép ra bản mới cho máy chủ giả
        final copy = http.Request(request.method, request.url)
          ..headers.addAll(request.headers)
          ..bodyBytes = request.bodyBytes;
        return server.client.send(copy).then(http.Response.fromStream);
      });
      final p = FinanceProvider(api: ApiClient(client: client), sessionStore: MemorySessionStore());
      expect(await signIn(p), isFalse);
      failing = mode.value;

      final errors = <String>[];
      final original = FlutterError.onError;
      FlutterError.onError = (d) {
        final at = RegExp(r'(lib|finance_app)/[\w/]+\.dart[:\s]+\d+')
            .allMatches(d.toString())
            .map((m) => m.group(0))
            .take(3)
            .join(' < ');
        errors.add('${d.exceptionAsString().split('\n').first} $at');
      };
      try {
        p.saveEntry(MoneyEntry(
            id: 'offline-meal',
            kind: EntryKind.expense,
            amount: 45000,
            walletId: 'cash',
            categoryId: 'food',
            date: DateTime.now(),
            note: 'Phở bò'));
        // máy chủ treo thì phải chờ hết thời gian chờ của ApiClient
        await t.runAsync(() => p.syncNow().timeout(const Duration(seconds: 20), onTimeout: () {}));
        expect(p.entries.any((e) => e.id == 'offline-meal'), isTrue, reason: 'giao dịch vẫn còn trên máy');
        expect(p.pendingChanges, greaterThan(0), reason: 'chờ đồng bộ khi có mạng');

        await t.pumpWidget(FinanceApp(finance: p, returning: true));
        // qua màn khởi động
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(seconds: 1));
        }
        final nav = Navigator.of(t.element(find.byType(MainScreen)));

        nav.push(MaterialPageRoute<void>(builder: (_) => const AssistantScreen()));
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 300));
        }
        await t.enterText(find.byKey(const ValueKey('assistant-input')), 'tháng này mình chi bao nhiêu');
        await t.tap(find.byTooltip('Gửi'));
        // trợ lý chờ tối đa 60 giây rồi trả lời bằng chế độ trên máy
        for (var i = 0; i < 70; i++) {
          await t.pump(const Duration(seconds: 1));
        }
        expect(find.textContaining('45.000'), findsWidgets, reason: 'vẫn trả lời từ dữ liệu trên máy');
        nav.pop();
        await t.pump(const Duration(seconds: 1));

        nav.push(MaterialPageRoute<void>(builder: (_) => const InsightsScreen()));
        for (var i = 0; i < 20; i++) {
          await t.pump(const Duration(seconds: 1));
        }
        nav.pop();
        await t.pump(const Duration(seconds: 1));

        nav.push(MaterialPageRoute<void>(builder: (_) => const SmartSearchScreen()));
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 300));
        }
        await t.enterText(find.byType(TextField).first, 'phở');
        await t.testTextInput.receiveAction(TextInputAction.search);
        await t.pump();
        expect(find.textContaining('Phở bò'), findsWidgets, reason: 'kết quả trên máy hiện ngay, không chờ máy chủ');
        // máy chủ treo: chờ hết lượt đồng bộ và lượt tìm kiếm (mỗi lượt 15 giây)
        for (var i = 0; i < 35; i++) {
          await t.pump(const Duration(seconds: 1));
        }
        expect(find.textContaining('Phở bò'), findsWidgets, reason: 'tìm trên máy khi máy chủ không trả lời');
        nav.pop();
        await t.pump(const Duration(seconds: 1));

        // có mạng lại thì đẩy thay đổi đang chờ lên
        failing = null;
        await t.runAsync(p.syncNow);
        expect(p.syncError, isNull);
        expect(p.pendingChanges, 0);
        expect(server.batches.expand((b) => b['ops'] as List).any((op) => op['id'] == 'offline-meal'), isTrue);

        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      } finally {
        FlutterError.onError = original;
      }
      // FinanceApp đã tự giải phóng provider khi gỡ khỏi cây
      expect(errors, isEmpty, reason: errors.join('\n'));
    });
  }
}
