import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/features/ai/domain/entities/ai_models.dart';
import 'package:finance_app/features/ai/domain/services/local_assistant.dart';
import 'package:finance_app/features/ai/domain/services/category_model.dart';
import 'package:finance_app/features/ai/domain/services/insights.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';

void main() {
  _monthlyBills();
  final now = DateTime(2026, 10, 20, 10);
  MoneyEntry spend(String id, double amount, String category, DateTime date, {String note = ''}) => MoneyEntry(
      id: id, kind: EntryKind.expense, amount: amount, walletId: 'cash', categoryId: category, date: date, note: note);

  group('AI trên thiết bị', () {
    test('Mô hình gợi ý danh mục học từ lịch sử của người dùng', () {
      final p = FinanceProvider();
      p.saveCategory(const MoneyCategory('pet', 'Thú cưng', false, 19));
      for (var i = 0; i < 4; i++) {
        p.saveEntry(spend('m$i', 200000, 'pet', now, note: 'Hạt cho Mướp'));
      }
      final model = CategoryModel.train(p.categories, p.entries);
      expect(model.suggest('mua hạt cho mướp', income: false), 'pet');
      expect(model.suggest('đi grab tới trường', income: false), 'transport');
      expect(model.suggest('thưởng tết', income: true), 'bonus');
      expect(foldVietnamese('Đường Phố – Ăn Uống!'), 'duong pho an uong');
      p.dispose();
    });

    test('Dự báo, bất thường và trợ lý trả lời bằng số liệu thật', () {
      final p = FinanceProvider();
      for (var m = 7; m <= 9; m++) {
        for (var d = 1; d <= 28; d += 3) {
          p.saveEntry(spend('h$m$d', 50000, 'food', DateTime(2026, m, d)));
        }
      }
      for (var d = 1; d <= 20; d++) {
        p.saveEntry(spend('c$d', 60000, 'food', DateTime(2026, 10, d)));
      }
      p.saveBudget(MoneyBudget(id: 'all', categoryId: null, month: DateTime(2026, 10), amount: 1300000));
      final insights = FinanceInsights(p, now: now);
      final f = insights.forecast();
      expect(f.spent, 1200000);
      expect(f.projected, greaterThan(1300000));
      expect(f.overBudget, isTrue);
      final all = insights.all();
      expect(all.first.level, InsightLevel.danger);
      expect(all.any((i) => i.title.contains('Ăn uống tăng')), isTrue);

      final a = LocalAssistant(p, now: now);
      expect(a.answer('Tháng này tôi đã chi bao nhiêu?'), contains('1.200.000'));
      expect(a.answer('dự báo cuối tháng'), contains('vượt mục tiêu'));
      expect(a.answer('chi cho ăn uống tháng này'), contains('Ăn uống'));
      p.dispose();
    });
  });

  test('Đầu tháng chưa có lịch sử: không đưa dự báo nhân thẳng dễ sai', () {
    final p = FinanceProvider();
    p.saveEntry(MoneyEntry(
        id: 'x',
        kind: EntryKind.expense,
        amount: 50000,
        walletId: 'cash',
        categoryId: 'food',
        date: DateTime(2026, 11, 1, 9)));
    final tips = FinanceInsights(p, now: DateTime(2026, 11, 1, 12)).all();
    expect(tips.first.title, 'Đang học thói quen chi tiêu của bạn');
    expect(FinanceInsights(p, now: DateTime(2026, 11, 5, 12)).all().first.title, startsWith('Dự báo chi tiêu'));
    p.dispose();
  });

  test('Dự báo máy chủ ngày cuối tháng: trung bình/ngày lấy từ số đã chi', () {
    final p = FinanceProvider();
    final f = FinanceInsights(p,
            now: DateTime(2026, 10, 31),
            server: const ForecastResult(
                spent: 3100000, projected: 3100000, lower: 3100000, upper: 3100000, daysLeft: 0, method: 'x'))
        .forecast();
    expect(f.dailyAverage, 100000);
    p.dispose();
  });

  test('Tỷ giá quy đổi tổng tài sản nhiều tiền tệ', () {
    final p = FinanceProvider();
    p.saveWallet(const MoneyWallet(id: 'usd', name: 'USD', currency: 'USD', opening: 100));
    p.saveWallet(const MoneyWallet(id: 'cash', name: 'Tiền mặt', opening: 500000));
    p.setRate('USD', 25000);
    expect(p.hasManyCurrencies, isTrue);
    expect(p.convertedTotal('VND'), 3000000);
    expect(p.convert(3000000, 'VND', 'USD'), 120);
    expect(() => p.setRate('USD', 0), throwsArgumentError);
    p.dispose();
  });

}

void _monthlyBills() {
  MoneyEntry spend(String id, double amount, String category, DateTime date, {String note = ''}) => MoneyEntry(
      id: id, kind: EntryKind.expense, amount: amount, walletId: 'cash', categoryId: category, date: date, note: note);
  test('Tiền nhà đầu tháng không bị báo tăng đột biến hay chi lớn bất thường', () {
    final p = FinanceProvider();
    for (var m = 7; m <= 10; m++) {
      p.saveEntry(spend('rent$m', 6000000, 'house', DateTime(2026, m, 3), note: 'tiền nhà'));
      for (var d = 1; d <= 28; d += 2) {
        p.saveEntry(spend('f$m$d', 60000, 'food', DateTime(2026, m, d)));
      }
    }
    final tips = FinanceInsights(p, now: DateTime(2026, 10, 4, 12)).all();
    expect(tips.where((i) => i.title.contains('Nhà cửa tăng')), isEmpty);
    expect(tips.where((i) => i.title.startsWith('Khoản chi lớn')), isEmpty);
    p.dispose();
  });

  test('Tỷ lệ tiết kiệm tính theo số chi dự kiến, không phải số đã chi đầu tháng', () {
    final p = FinanceProvider();
    for (var m = 7; m <= 9; m++) {
      for (var d = 1; d <= 28; d++) {
        p.saveEntry(spend('f$m$d', 500000, 'food', DateTime(2026, m, d)));
      }
    }
    p.saveEntry(MoneyEntry(
        id: 'luong',
        kind: EntryKind.income,
        amount: 15000000,
        walletId: 'cash',
        categoryId: 'salary',
        date: DateTime(2026, 10, 1, 9)));
    p.saveEntry(spend('f101', 500000, 'food', DateTime(2026, 10, 1)));
    final rate =
        FinanceInsights(p, now: DateTime(2026, 10, 2, 12)).all().firstWhere((i) => i.title.startsWith('Tỷ lệ'));
    expect(rate.title, isNot(contains('97%')));
    expect(rate.level, isNot(InsightLevel.good), reason: 'chi khoảng 14 triệu/tháng trên 15 triệu thu nhập');
    p.dispose();
  });
}
