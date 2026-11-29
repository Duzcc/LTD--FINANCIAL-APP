import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:finance_app/core/theme/app_theme.dart';
import 'package:finance_app/features/ai/data/repositories/ai_repository.dart';
import 'package:finance_app/features/ai/domain/entities/ai_models.dart';
import 'package:finance_app/features/ai/domain/services/receipt_parser.dart';
import 'package:finance_app/features/ai/presentation/widgets/receipt_review_card.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';

const pharmacy = '''NHÀ THUỐC LONG CHÂU
Địa chỉ: 25 Phố Huế, P. Hàng Bài, Q. Hoàn Kiếm
ĐT: 0901234567
HÓA ĐƠN BÁN HÀNG
Ngày: 29/11/2026
Giờ: 14:35
Tên hàng           SL     Đ.Giá     T.Tiền
Panadol Extra       2    25.000     50.000
Vitamin C 500mg     1   120.000    120.000
Tổng tiền hàng:                    170.000
Thuế VAT (10%):                     17.000
Tổng thanh toán:                   187.000
Tiền khách đưa:                    200.000
Tiền thừa:                          13.000''';

Widget host(FinanceProvider p, ReceiptResult r, void Function(List<MoneyEntry>) onSaved) =>
    ChangeNotifierProvider.value(
        value: p,
        child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(body: SingleChildScrollView(child: ReceiptReviewCard(receipt: r, onSaved: onSaved)))));

void main() {
  test('Đọc trên máy đủ tên quán, địa chỉ, giờ, VAT, loại hóa đơn và tổng sau thuế', () {
    final r = parseReceipt(pharmacy);
    expect(r.merchant, 'NHÀ THUỐC LONG CHÂU');
    expect(r.address, '25 Phố Huế, P. Hàng Bài, Q. Hoàn Kiếm');
    expect(r.date, DateTime(2026, 11, 29, 14, 35));
    expect((r.vat, r.vatRate), (17000, 10));
    expect(r.total, 187000);
    expect(r.confidence, greaterThanOrEqualTo(.8));
    expect([
      for (final i in r.items) (i.name, i.amount, i.quantity, i.unitPrice)
    ], [
      ('Panadol Extra', 50000, 2, 25000),
      ('Vitamin C 500mg', 120000, 1, 120000),
    ]);
    expect(r.receiptType, 'Sức khỏe');
  });

  test('Không có dòng VAT thì để trống, số lẻ do VAT không bị làm tròn', () {
    final noVat = parseReceipt('CIRCLE K\nBánh mì 20.000\nNước suối 10.000\nTổng cộng 30.000');
    expect(noVat.vat, isNull);
    expect(noVat.receiptType, 'Sinh hoạt');
    final odd = parseReceipt('CO. OPMART\nKhăn giấy 50.000\nTổng tiền hàng 50.000\nVAT 8% 4.300\nTổng cộng 54.300');
    expect(odd.total, 54300);
    expect(odd.merchant, 'CO.OPMART');
  });

  test('Loại hóa đơn chọn đúng danh mục của người dùng', () {
    final p = FinanceProvider();
    final r = AiRepository(p).parseLocally(pharmacy);
    expect(r.categoryId, 'health');
    expect(r.receiptType, 'Sức khỏe');
    p.dispose();
  });

  testWidgets('Ghi hóa đơn chi trừ đúng tiền ở ví đã chọn, ví khác giữ nguyên', (tester) async {
    final p = FinanceProvider();
    p.saveWallet(const MoneyWallet(id: 'cash', name: 'Tiền mặt', opening: 500000));
    p.saveWallet(const MoneyWallet(id: 'bank', name: 'Ngân hàng', opening: 2000000));
    final r = AiRepository(p).parseLocally(pharmacy);
    final before = {for (final w in p.wallets) w.id: p.balance(w.id)};
    List<MoneyEntry>? saved;
    await tester.pumpWidget(host(p, r, (e) => saved = e));
    expect(find.textContaining('25 Phố Huế'), findsOneWidget);
    expect(find.text('Loại hóa đơn: Sức khỏe'), findsOneWidget);
    expect(find.text('Thuế VAT 10%'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Ngân hàng •').last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Ghi '));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    expect(saved!.fold(0.0, (s, e) => s + e.amount), 187000);
    expect(saved!.every((e) => e.kind == EntryKind.expense && e.walletId == 'bank'), isTrue);
    expect(saved!.first.date, DateTime(2026, 11, 29, 14, 35));
    expect(p.balance('bank'), before['bank']! - 187000);
    expect(p.balance('cash'), before['cash']);
    expect(p.entries.where((e) => saved!.contains(e)), hasLength(saved!.length));
    p.dispose();
  });

  testWidgets('Hóa đơn chi vượt số dư ví thì hỏi lại, đồng ý vẫn ghi', (tester) async {
    final p = FinanceProvider();
    p.saveWallet(const MoneyWallet(id: 'cash', name: 'Tiền mặt', opening: 100000));
    for (final w in p.wallets.where((w) => w.id != 'cash').toList()) {
      p.deleteWallet(w.id);
    }
    final r = AiRepository(p).parseLocally(pharmacy);
    await tester.pumpWidget(host(p, r, (_) {}));
    await tester.tap(find.textContaining('Ghi '));
    await tester.pumpAndSettle();
    expect(find.text('Số tiền vượt số dư ví'), findsOneWidget);
    await tester.tap(find.text('Vẫn lưu'));
    await tester.pumpAndSettle();
    expect(p.balance('cash'), 100000 - 187000);
    p.dispose();
  });

  testWidgets('Hóa đơn hoàn tiền ghi khoản thu và cộng vào ví', (tester) async {
    final p = FinanceProvider();
    p.saveWallet(const MoneyWallet(id: 'cash', name: 'Tiền mặt', opening: 0));
    final r = AiRepository(p).parseLocally('SHOPEE\nHoàn tiền đơn hàng 250.000\nTổng cộng 250.000');
    expect(r.kind, EntryKind.income);
    await tester.pumpWidget(host(p, r, (_) {}));
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Tiền mặt •').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ghi khoản thu'));
    await tester.pumpAndSettle();
    expect(p.balance('cash'), 250000);
    expect(p.entries.single.kind, EntryKind.income);
    p.dispose();
  });
}
