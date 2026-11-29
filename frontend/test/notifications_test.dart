import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:finance_app/core/services/notification_service.dart';
import 'package:finance_app/core/widgets/finance_ui.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  final calls = <MethodCall>[];
  late bool granted;
  late bool allowRequest;

  setUp(() {
    granted = false;
    allowRequest = false;
    calls.clear();
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'initialize':
          return true;
        case 'areNotificationsEnabled':
          return granted;
        case 'checkPermissions':
          return {'isEnabled': granted};
        case 'requestNotificationsPermission':
        case 'requestPermissions':
          granted = allowRequest;
          return granted;
        case 'pendingNotificationRequests':
          return [];
        default:
          return null;
      }
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('Chỉ gửi cảnh báo vượt ngân sách khi được cấp quyền', (tester) async {
    final service = NotificationService.instance;
    final budget = MoneyBudget(id: 'food', categoryId: 'food', month: DateTime.now(), amount: 100000);
    await service.budgetExceeded(budget, 'Ăn uống', 20000);
    expect(calls.where((c) => c.method == 'show'), isEmpty);

    granted = true;
    await service.budgetExceeded(budget, 'Ăn uống', 20000);
    final notification = calls.singleWhere((c) => c.method == 'show').arguments as Map;
    expect(notification['title'], 'Vượt ngân sách • Ăn uống');
    expect(notification['body'], contains(money(20000, 'VND')));
  }, variant: android);
}
