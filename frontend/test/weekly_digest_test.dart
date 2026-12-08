import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/features/ai/domain/services/insights.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';

void main() {
  MoneyEntry spend(String id, double amount, String category, DateTime date) =>
      MoneyEntry(id: id, kind: EntryKind.expense, amount: amount, walletId: 'cash', categoryId: category, date: date);

  test('Bản tin tuần: tổng từ thứ Hai, mục nhiều nhất và so với cùng kỳ tuần trước', () {
    final p = FinanceProvider();
    // Chủ nhật 25/10/2026 lúc 20h, tuần bắt đầu thứ Hai 19/10
    final at = DateTime(2026, 10, 25, 20);
    p.saveEntry(spend('a', 100000, 'food', DateTime(2026, 10, 19, 12)));
    p.saveEntry(spend('b', 50000, 'transport', DateTime(2026, 10, 24, 9)));
    p.saveEntry(spend('c', 100000, 'food', DateTime(2026, 10, 13, 12)));
    // sau giờ này của Chủ nhật tuần trước thì không tính vào cùng kỳ
    p.saveEntry(spend('cu', 999000, 'food', DateTime(2026, 10, 18, 21)));
    final d = FinanceInsights(p, now: at).weeklyDigest()!;
    expect(d.title, contains('150.000'));
    expect(d.body, contains('${p.category('food')!.name} 100.000'));
    expect(d.body, contains('tăng 50% so với tuần trước'));
    expect(FinanceInsights(p, now: DateTime(2026, 11, 8, 20)).weeklyDigest(), isNull);
    p.dispose();
  });
}
