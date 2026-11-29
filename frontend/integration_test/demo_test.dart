import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:finance_app/main.dart' as app;
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';
import 'package:finance_app/features/auth/presentation/screens/auth_screen.dart';
import 'package:finance_app/app/main_screen.dart';
import 'package:finance_app/features/ai/presentation/screens/insights_screen.dart';
import 'package:finance_app/features/ai/presentation/screens/receipt_scan_screen.dart';
import 'package:finance_app/features/ai/presentation/screens/smart_search_screen.dart';
import 'package:finance_app/features/ai/data/datasources/text_recognizer.dart';
import 'package:finance_app/features/ai/data/repositories/ai_repository.dart';
import 'package:finance_app/features/ai/domain/services/receipt_parser.dart';
import 'package:path_provider/path_provider.dart';

Future<String> renderReceipt() async {
  const lines = [
    'CIRCLE K',
    '12 Lê Lợi, Q.1',
    'HÓA ĐƠN BÁN HÀNG',
    'Ngày: 18/10/2026 19:32',
    '',
    'Nước suối Aquafina      2 x 6.000      12.000',
    'Bánh mì sandwich        1 x 25.000     25.000',
    'Mì ly Hảo Hảo           1 x 9.000       9.000',
    '',
    'Tổng tiền hàng:                         46.000',
    'TỔNG CỘNG:                              46.000',
    'Tiền khách đưa:                        100.000',
    'Tiền thừa:                              54.000',
    'Cảm ơn quý khách!',
  ];
  const w = 900.0, lineH = 44.0;
  final h = lineH * (lines.length + 3);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, w, h));
  canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFFF7F5F0));
  canvas.translate(w / 2, h / 2);
  canvas.rotate(-1.5 * math.pi / 180);
  canvas.translate(-w / 2, -h / 2);
  for (var i = 0; i < lines.length; i++) {
    final tp = TextPainter(
        text: TextSpan(
            text: lines[i], style: const TextStyle(color: Color(0xFF222222), fontSize: 26, fontFamily: 'Courier')),
        textDirection: TextDirection.ltr)
      ..layout();
    final x = i < 4 || i == lines.length - 1 ? (w - tp.width) / 2 : 30.0;
    tp.paint(canvas, Offset(x, lineH * (i + 1.5)));
  }
  final image = await recorder.endRecording().toImage(w.toInt(), h.toInt());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File('${(await getTemporaryDirectory()).path}/hoa_don_thu.png');
  await file.writeAsBytes(bytes!.buffer.asUint8List());
  return file.path;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> settle(WidgetTester t, [int ms = 600]) async {
    await t.pumpAndSettle(
        const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 20));
    await Future<void>.delayed(Duration(milliseconds: ms));
    await t.pump();
  }

  final canShoot = defaultTargetPlatform != TargetPlatform.android;
  Future<void> shot(WidgetTester t, String name) async {
    await settle(t, 300);
    if (canShoot) await binding.takeScreenshot(name);
  }

  Future<void> tapText(WidgetTester t, String text, {bool last = false}) async {
    final f = last ? find.text(text).last : find.text(text).first;
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await settle(t);
  }

  Future<void> waitFor(WidgetTester t, Finder f, {int seconds = 20}) async {
    for (var i = 0; i < seconds * 5; i++) {
      await t.pump(const Duration(milliseconds: 200));
      if (f.evaluate().isNotEmpty) return;
    }
    final shown = find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>();
    throw TestFailure('Không thấy: $f\nĐang hiện: ${shown.take(20).join(' | ')}');
  }

  testWidgets('Chạy thử ứng dụng với backend', (t) async {
    (await SharedPreferences.getInstance()).clear();
    // phiên đăng nhập nằm trong Keychain, trên iOS không mất khi xóa app
    await const FlutterSecureStorage().deleteAll();
    app.main();
    await settle(t, 1500);
    // máy ảo chậm có thể chưa qua màn khởi động
    await waitFor(t, find.text('Đăng ký'), seconds: 60);

    await tapText(t, 'Đăng ký');
    final email = 'demo${DateTime.now().millisecondsSinceEpoch % 100000}@nhom3.vn';
    await t.enterText(find.widgetWithText(TextFormField, 'Họ và tên'), 'Trần Văn Đức');
    await t.enterText(find.byKey(const ValueKey('auth-email')), email);
    await t.enterText(find.byKey(const ValueKey('auth-password')), 'matkhau123');
    await t.enterText(find.widgetWithText(TextFormField, 'Nhập lại mật khẩu'), 'matkhau123');
    FocusManager.instance.primaryFocus?.unfocus();
    await shot(t, '01_dang_ky');
    await tapText(t, 'Tạo tài khoản');
    await waitFor(t, find.byType(VerificationPendingScreen));
    final p = Provider.of<FinanceProvider>(t.element(find.byType(VerificationPendingScreen)), listen: false);
    final resend = await p.resendVerification(email);
    final token = Uri.parse(resend['devLink'] as String).queryParameters['token']!;
    await p.api.send('POST', p.serverUrl, '/auth/verify-email', body: {'token': token});
    await shot(t, '01b_xac_minh_email');
    await tapText(t, 'Quay lại đăng nhập');
    await tapText(t, 'Đăng nhập');
    await t.enterText(find.byKey(const ValueKey('auth-password')), 'matkhau123');
    // chữ "Đăng nhập" đầu tiên là nút chuyển tab, nút gửi nằm sau
    await tapText(t, 'Đăng nhập', last: true);
    await waitFor(t, find.byType(MainScreen));
    await shot(t, '02_tong_quan_moi');

    expect(p.signedIn, isTrue);

    Future<void> quick(String text, String name) async {
      await t.tap(find.byKey(const ValueKey('quick-entry-button')));
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('quick-entry')), text);
      await settle(t);
      await shot(t, name);
      await tapText(t, 'Tiếp tục');
      await tapText(t, 'Lưu giao dịch');
      if (find.text('Vẫn lưu').evaluate().isNotEmpty) await tapText(t, 'Vẫn lưu');
      await settle(t, 800);
    }

    await quick('lương tháng 15tr', '03_nhap_nhanh_luong');
    await quick('ăn phở 45k sáng nay', '04_nhap_nhanh_pho');
    await quick('đổ xăng 70.000 hôm nay', '05_nhap_nhanh_xang');
    await quick('cho Minh mượn 500k', '06_nhap_nhanh_cho_vay');
    expect(p.entries.length, 4, reason: p.entries.map((e) => '${e.kind.name} ${e.amount} ${e.note}').join('; '));

    await tapText(t, 'Ngân sách', last: true);
    await t.tap(find.byTooltip('Sửa mục tiêu tháng'));
    await settle(t);
    await t.enterText(find.byType(TextFormField).last, '6000000');
    await tapText(t, 'Lưu', last: true);
    await shot(t, '07_ngan_sach');

    await tapText(t, 'Tổng quan', last: true);
    await shot(t, '08_tong_quan');
    await t.drag(find.byType(ListView).first, const Offset(0, -600));
    await shot(t, '09_tong_quan_phan_tich');
    await tapText(t, 'Sổ nợ');
    await shot(t, '10_so_no');

    await tapText(t, 'Tài khoản', last: true);
    await p.syncNow();
    await settle(t, 800);
    await shot(t, '11_tai_khoan_dong_bo');
    expect(p.pendingChanges, 0);
    expect(p.syncError, isNull);
    // trợ lý mở từ menu bên ở tab Tổng quan
    await tapText(t, 'Tổng quan', last: true);
    await t.tap(find.byKey(const ValueKey('open-drawer')));
    await settle(t);
    await tapText(t, 'Trợ lý AI', last: true);
    await t.enterText(find.byKey(const ValueKey('assistant-input')), 'Dự báo chi tiêu cuối tháng');
    await t.tap(find.byTooltip('Gửi'));
    // bật LLM thì câu chữ khác nên chờ câu trả lời có số tiền; máy ảo chậm cần chờ lâu hơn
    await waitFor(t, find.textContaining(RegExp(r'\d{1,3}(\.\d{3})+ ?đ')), seconds: 60);
    await shot(t, '12_tro_ly_ai');

    await t.enterText(find.byKey(const ValueKey('assistant-input')), 'ghi giúp trà sữa 35k');
    await t.tap(find.byTooltip('Gửi'));
    await waitFor(t, find.text('Xác nhận'), seconds: 30);
    await shot(t, '13_tro_ly_de_xuat');
    await tapText(t, 'Xác nhận', last: true);
    await tapText(t, 'Lưu giao dịch');
    if (find.text('Vẫn lưu').evaluate().isNotEmpty) await tapText(t, 'Vẫn lưu');
    await settle(t, 800);
    expect(p.entries.length, 5);
    expect(p.entries.any((e) => e.amount == 35000), isTrue);
    final nav = Navigator.of(t.element(find.byType(MainScreen, skipOffstage: false)));

    nav.push(MaterialPageRoute<void>(builder: (_) => const InsightsScreen()));
    await waitFor(t, find.textContaining(RegExp('Khoảng 80%|Dự báo')), seconds: 30);
    await shot(t, '14_phan_tich_ai');
    nav.pop();
    await settle(t);

    nav.push(MaterialPageRoute<void>(builder: (_) => const SmartSearchScreen()));
    await settle(t);
    await t.enterText(find.byType(TextField).first, 'phở hôm nay');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await waitFor(t, find.textContaining('kết quả'), seconds: 30);
    await shot(t, '15_tim_kiem_ai');

    final path = await renderReceipt();
    final ocr = await const TextRecognizer().recognize(path);
    expect(ocr, isNotNull, reason: 'thiết bị phải có OCR');
    debugPrint('OCR (${ocr!.engine}):\n${ocr.text}');
    final local = parseReceipt(ocr.text);
    expect(local.total, 46000, reason: 'phân tích trên thiết bị');
    final server = await AiRepository(p).readReceipt(path);
    expect(server.total, 46000, reason: 'OCR thiết bị + phân tích máy chủ');
    expect(server.confidence, greaterThanOrEqualTo(0.8));
    debugPrint(
        'Hóa đơn: ${server.merchant} ${server.total} ${server.date} nguồn=${server.source} tin cậy=${server.confidence}');

    nav.push(MaterialPageRoute<void>(builder: (_) => const ReceiptScanScreen()));
    await settle(t);
    await tapText(t, 'Hoặc dán nội dung hóa đơn');
    await t.enterText(find.byKey(const ValueKey('receipt-text')), ocr.text);
    await tapText(t, 'Phân tích văn bản');
    await waitFor(t, find.text('Tạo giao dịch chi'), seconds: 30);
    await shot(t, '16_quet_hoa_don');
    await tapText(t, 'Tạo giao dịch chi');
    await tapText(t, 'Lưu giao dịch');
    if (find.text('Vẫn lưu').evaluate().isNotEmpty) await tapText(t, 'Vẫn lưu');
    await settle(t, 800);
    expect(p.entries.any((e) => e.amount == 46000), isTrue);
  });
}
