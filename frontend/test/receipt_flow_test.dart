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

const realBill = '''Lý Thường Kiệt - TP. Đà Năng
PHIẾU THANH TOÁN
Bàn sô: 10  Khu vực Trong Nhà
Tên nhân viên:
Giờ vào: 11.02.16 20:31 Giờ ra: 11.02.16 22:33
Món  SL  Đ Già  T. Tiên
TRA GUNG  3  90.000  270.000
NƯỚC CAM  3  110.000  330.000
NƯỚC CHANH  1  90.000  90.000
Ga phe Sua SG  1  86.000  86.000
RUOU VANG  2  450.000  900.000
HEINEKEN  18  90.000  1.620.000
KHAN LANH  10  5000  50.000
BÒ KHÔ  1  50.000  50.000
hoa  50  10.000  500.000
MỰC  1  80.000  80.000
Tổng cộng:  3.976.000
Thanh toán:  3.976.000''';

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

  test('Phiếu thanh toán thật: đủ 10 món, mọi món vào Ăn uống, ghi chú có đủ món', () {
    final p = FinanceProvider();
    final r = AiRepository(p).parseLocally(realBill);
    expect(r.items, hasLength(10));
    expect(r.total, 3976000);
    expect(r.merchant, isNull);
    expect(r.address, 'Lý Thường Kiệt - TP. Đà Năng');
    expect(r.receiptType, 'Ăn uống');
    expect(r.items.map((i) => i.categoryId).toSet(), {'food'});
    p.dispose();
  });

  testWidgets('Hóa đơn cũ thì nhắc và cho ghi vào hôm nay, ghi lại lần hai thì cảnh báo trùng', (tester) async {
    final p = FinanceProvider();
    p.saveWallet(const MoneyWallet(id: 'cash', name: 'Tiền mặt', opening: 10000000));
    final r = AiRepository(p).parseLocally(realBill);
    await tester.pumpWidget(host(p, r, (_) {}));
    expect(find.textContaining('không hiện trong báo cáo tháng này'), findsOneWidget);
    await tester.tap(find.text('Ghi hôm nay'));
    await tester.pumpAndSettle();
    expect(find.textContaining('không hiện trong báo cáo tháng này'), findsNothing);
    // thẻ 10 món dài hơn màn hình thử nghiệm
    await tester.ensureVisible(find.byType(DropdownButtonFormField<String>));
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Tiền mặt •').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Ghi khoản chi'));
    await tester.tap(find.text('Ghi khoản chi'));
    await tester.pumpAndSettle();
    final e = p.entries.single;
    expect(DateUtils.isSameDay(e.date, DateTime.now()), isTrue);
    expect(e.note, contains('HEINEKEN ×18'));
    expect(e.note, contains('MỰC'));
    expect(p.balance('cash'), 10000000 - 3976000);

    // quét lại đúng hóa đơn đó
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(host(p, r, (_) {}));
    await tester.tap(find.text('Ghi hôm nay'));
    await tester.pumpAndSettle();
    // thẻ 10 món dài hơn màn hình thử nghiệm
    await tester.ensureVisible(find.byType(DropdownButtonFormField<String>));
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Tiền mặt •').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Ghi khoản chi'));
    await tester.tap(find.text('Ghi khoản chi'));
    await tester.pumpAndSettle();
    expect(find.text('Hóa đơn này có thể đã được ghi'), findsOneWidget);
    await tester.tap(find.text('Hủy'));
    await tester.pumpAndSettle();
    expect(p.entries, hasLength(1));
    p.dispose();
  });
}
