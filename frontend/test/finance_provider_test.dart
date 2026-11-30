import 'package:flutter_test/flutter_test.dart';
import 'helpers/memory_session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';

void main() {
  final month = DateTime(2026, 10);
  MoneyEntry entry(String id, EntryKind kind, double amount,
          {String wallet = 'cash',
          String? dest,
          String? category,
          bool excluded = false,
          DateTime? date,
          String? person}) =>
      MoneyEntry(
        id: id,
        kind: kind,
        amount: amount,
        walletId: wallet,
        destinationId: dest,
        categoryId: category ?? (kind.isIncome ? 'salary' : 'food'),
        date: date ?? month,
        excluded: excluded,
        personId: person,
      );
  test('Thêm, sửa, chuyển ví và xóa giao dịch thì số dư và ngân sách được tính lại', () async {
    final p = FinanceProvider();
    p.saveWallet(const MoneyWallet(id: 'cash', name: 'Tiền mặt', opening: 1000000));
    p.saveWallet(const MoneyWallet(id: 'bank', name: 'Ngân hàng', opening: 500000));
    p.saveBudget(MoneyBudget(id: 'budget', categoryId: 'food', month: month, amount: 200000, walletId: 'cash'));
    p.saveEntry(entry('a', EntryKind.expense, 50000));
    expect(p.balance('cash'), 950000);
    expect(p.used(p.budgets.single), 50000);
    p.saveEntry(entry('a', EntryKind.expense, 80000, wallet: 'bank'));
    expect(p.balance('cash'), 1000000);
    expect(p.balance('bank'), 420000);
    expect(p.used(p.budgets.single), 0);
    expect(p.total(month, income: false), 80000);
    p.deleteEntry('a');
    expect(p.balance('bank'), 500000);
    expect(p.total(month, income: false), 0);
    await p.flush();
    p.dispose();
  });
  test('Chuyển tiền thay đổi cả hai ví và không tính vào thu chi', () async {
    final p = FinanceProvider();
    p.saveWallet(const MoneyWallet(id: 'cash', name: 'Tiền mặt', opening: 1000000));
    p.saveWallet(const MoneyWallet(id: 'saving', name: 'Tiết kiệm', savings: true));
    p.saveEntry(entry('t', EntryKind.transfer, 200000, dest: 'saving'));
    expect(p.balance('cash'), 800000);
    expect(p.balance('saving'), 200000);
    expect(p.totalBalance('VND'), 1000000);
    expect(p.total(month, income: false), 0);
    expect(p.total(month, income: true), 0);
    p.deleteEntry('t');
    expect(p.balance('cash'), 1000000);
    expect(p.balance('saving'), 0);
    expect(() => p.saveEntry(entry('x', EntryKind.transfer, 1, dest: 'cash')), throwsArgumentError);
    p.saveWallet(const MoneyWallet(id: 'usd', name: 'Dollar', currency: 'USD'));
    expect(() => p.saveEntry(entry('x', EntryKind.transfer, 1, dest: 'usd')), throwsArgumentError);
    await p.flush();
    p.dispose();
  });
  test('Gốc và lãi khoản vay được tính khác nhau trong báo cáo', () async {
    final p = FinanceProvider();
    p.savePerson(const MoneyPerson('a', 'An', 'Bạn bè'));
    p.saveEntry(entry('b', EntryKind.borrow, 1000, person: 'a'));
    p.saveEntry(entry('r', EntryKind.repay, 200, person: 'a'));
    p.saveEntry(entry('i', EntryKind.interestExpense, 50, person: 'a'));
    p.saveEntry(entry('l', EntryKind.lend, 100, person: 'a'));
    p.saveEntry(entry('c', EntryKind.collect, 30, person: 'a'));
    expect(p.balance('cash'), 680);
    expect(p.debt(borrowed: true, personId: 'a'), 800);
    expect(p.debt(borrowed: false, personId: 'a'), 70);
    expect(p.total(month, income: false), 50);
    expect(p.total(month, income: true), 0);
    expect(() => p.saveEntry(entry('invalid', EntryKind.borrow, 5)), throwsArgumentError);
    await p.flush();
    p.dispose();
  });
  test('Không lẫn dữ liệu giữa các tháng, loại tiền và ví loại khỏi báo cáo', () async {
    final p = FinanceProvider();
    p.saveWallet(const MoneyWallet(id: 'usd', name: 'USD', currency: 'USD', opening: 100));
    p.saveEntry(entry('one', EntryKind.expense, 5, wallet: 'usd'));
    p.saveEntry(entry('two', EntryKind.expense, 100));
    p.saveEntry(entry('hidden', EntryKind.expense, 20, excluded: true));
    p.saveEntry(entry('last', EntryKind.expense, 50, date: DateTime(2026, 9, 30)));
    p.saveEntry(entry('31', EntryKind.income, 200, date: DateTime(2026, 10, 31)));
    expect(p.total(month, income: false), 100);
    expect(p.total(month, income: false, unit: 'USD'), 5);
    expect(p.total(month, income: true), 200);
    expect(p.balance('cash'), 30);
    expect(p.totalBalance('USD'), 95);
    expect(() => p.deleteWallet('usd'), throwsArgumentError);
    expect(() => p.deleteCategory('food'), throwsArgumentError);
    expect(() => p.saveEntry(entry('zero', EntryKind.expense, 0)), throwsArgumentError);
    expect(() => p.saveEntry(entry('nan', EntryKind.expense, double.nan)), throwsArgumentError);
    await p.flush();
    p.dispose();
  });
  test('Dữ liệu còn nguyên sau khi mở lại app, kể cả chỉnh sửa, cài đặt và xóa', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = await SharedPreferences.getInstance();
    final p = FinanceProvider(storage: storage);
    p.preferences(name: 'Đức', unit: 'VND', hidden: true);
    p.setExcludeSavingsFromTotal(true);
    p.saveWallet(MoneyWallet(id: 'saving', name: 'Laptop', savings: true, target: 20000000, deadline: DateTime(2027)));
    p.saveEntry(entry('one', EntryKind.income, 300000));
    p.saveEntry(entry('two', EntryKind.expense, 50000));
    p.deleteEntry('two');
    p.saveBudget(MoneyBudget(id: 'b', categoryId: 'food', month: month, amount: 200000));
    await p.flush();
    final restored = FinanceProvider(storage: storage, sessionStore: MemorySessionStore());
    await restored.restore();
    expect(restored.entries.length, 1);
    expect(restored.balance('cash'), 300000);
    expect(restored.wallet('saving').target, 20000000);
    expect(restored.budgets.single.amount, 200000);
    expect(restored.displayName, 'Đức');
    expect(restored.hideBalance, true);
    expect(restored.excludeSavingsFromTotal, true);
    p.dispose();
    restored.dispose();
  });
  test('Chuyển tiền và nạp tiết kiệm không vượt số dư ví nguồn', () async {
    final p = FinanceProvider();
    p.saveWallet(const MoneyWallet(id: 'cash', name: 'Tiền mặt', opening: 300000));
    p.saveWallet(const MoneyWallet(id: 'saving', name: 'Tiết kiệm', savings: true));
    expect(
        () => p.saveEntry(entry('t', EntryKind.transfer, 300001, dest: 'saving')),
        throwsA(
            isA<ArgumentError>().having((e) => e.message, 'message', 'Số dư ví Tiền mặt không đủ (còn 300.000 VND).')));
    p.saveEntry(entry('t', EntryKind.transfer, 200000, dest: 'saving'));
    p.saveEntry(entry('t', EntryKind.transfer, 300000, dest: 'saving'));
    expect(p.balance('cash'), 0);
    expect(() => p.saveEntry(entry('back', EntryKind.transfer, 300001, wallet: 'saving', dest: 'cash')),
        throwsArgumentError);
    p.saveEntry(entry('back', EntryKind.transfer, 300000, wallet: 'saving', dest: 'cash'));
    expect(p.balance('saving'), 0);
    expect(
        () => p.saveEntry(
            entry('t', EntryKind.transfer, 300000, wallet: 'cash', dest: 'saving', date: DateTime(2026, 11))),
        returnsNormally);
    expect(p.entries, hasLength(2));
    p.saveRecurring(RecurringRule(
        id: 'auto',
        kind: EntryKind.transfer,
        amount: 5000000,
        walletId: 'cash',
        destinationId: 'saving',
        note: 'Nạp tiết kiệm',
        frequency: RepeatFrequency.monthly,
        startDate: DateTime(2026, 10, 1)));
    expect(p.runRecurring(now: DateTime(2026, 10, 2)), 0);
    expect(p.recurringError, contains('Số dư ví Tiền mặt không đủ'));
    await p.flush();
    p.dispose();
  });
  test('Quy tắc ví: trùng tên, ngày tiết kiệm và xóa kèm giao dịch', () async {
    final p = FinanceProvider();
    p.saveWallet(const MoneyWallet(id: 'bank', name: 'Ngân hàng'));
    expect(() => p.saveWallet(const MoneyWallet(id: 'x', name: ' ngân HÀNG ')), throwsArgumentError);
    expect(
        () => p.saveWallet(MoneyWallet(
            id: 's',
            name: 'Heo đất',
            savings: true,
            startDate: DateTime(2026, 10, 10),
            deadline: DateTime(2026, 10, 1))),
        throwsArgumentError);
    p.saveWallet(const MoneyWallet(id: 'cash', name: 'Tiền mặt', opening: 100));
    p.saveWallet(const MoneyWallet(id: 'saving', name: 'Tiết kiệm', savings: true));
    p.saveEntry(entry('t', EntryKind.transfer, 100, dest: 'saving'));
    p.saveEntry(entry('e', EntryKind.expense, 50, wallet: 'saving'));
    expect(p.totalBalance('VND'), 50);
    expect(p.totalBalance('VND', spendableOnly: true), 0);
    expect(p.walletReferences('saving'), 2);
    expect(() => p.deleteWallet('saving'), throwsArgumentError);
    p.deleteWallet('saving', cascade: true);
    expect(p.entries, isEmpty);
    expect(p.balance('cash'), 100);
    await p.flush();
    p.dispose();
  });
  test('Điều chỉnh số dư ghi phần chênh lệch và không tính vào báo cáo', () async {
    final p = FinanceProvider();
    p.saveWallet(const MoneyWallet(id: 'cash', name: 'Tiền mặt', opening: 1000000));
    p.saveEntry(entry('e', EntryKind.expense, 200000));
    final up = p.adjustBalance('cash', 900000, date: DateTime(2026, 11, 5));
    expect((up.kind, up.amount, up.excluded, up.note), (EntryKind.income, 100000.0, true, 'Điều chỉnh số dư'));
    expect((up.adjustment, up.categoryId), (true, null), reason: 'khoản điều chỉnh không có danh mục');
    expect(p.balance('cash'), 900000);
    final down = p.adjustBalance('cash', 850000, date: DateTime(2026, 11, 6));
    expect((down.kind, down.amount), (EntryKind.expense, 50000.0));
    expect(() => p.adjustBalance('cash', 850000), throwsArgumentError, reason: 'đã khớp');
    expect(
        () => p.saveEntry(MoneyEntry(
            id: 'no-cat', kind: EntryKind.income, amount: 1000, walletId: 'cash', date: DateTime(2026, 11, 7))),
        throwsArgumentError,
        reason: 'thu chi thường vẫn bắt buộc danh mục');
    expect(p.total(DateTime(2026, 11), income: true), 0);
    expect(p.total(DateTime(2026, 11), income: false), 0);
    expect(p.balanceAt('cash', DateTime(2026, 10)), 1000000);
    expect(p.balanceAt('cash', DateTime(2026, 11)), 800000);
    expect(p.balanceAt('cash', DateTime(2026, 12)), 850000);
    await p.flush();
    p.dispose();
  });
  test('Số tiền trả nợ không vượt số còn nợ của từng người', () async {
    final p = FinanceProvider();
    p.savePerson(const MoneyPerson('a', 'An', 'Bạn bè'));
    p.savePerson(const MoneyPerson('b', 'Bình', 'Bạn bè'));
    expect(() => p.saveEntry(entry('c0', EntryKind.collect, 10, person: 'a')), throwsArgumentError);
    p.saveEntry(entry('l', EntryKind.lend, 100, person: 'a'));
    expect(() => p.saveEntry(entry('c1', EntryKind.collect, 120, person: 'a')), throwsArgumentError);
    expect(() => p.saveEntry(entry('c2', EntryKind.collect, 10, person: 'b')), throwsArgumentError);
    p.saveEntry(entry('c3', EntryKind.collect, 100, person: 'a'));
    p.saveEntry(entry('c3', EntryKind.collect, 60, person: 'a'));
    final t = p.debtTotals(borrowed: false);
    expect(t.principal, 100);
    expect(t.settled, 60);
    expect(p.debt(borrowed: false, personId: 'a'), 40);
    await p.flush();
    p.dispose();
  });
  test('Mục tiêu tháng, ngân sách theo danh mục và sao chép sang tháng sau', () async {
    final p = FinanceProvider();
    p.saveBudget(MoneyBudget(id: 'all', categoryId: null, month: month, amount: 1000000));
    expect(() => p.saveBudget(MoneyBudget(id: 'all2', categoryId: null, month: month, amount: 5)), throwsArgumentError);
    p.saveBudget(MoneyBudget(id: 'goal', categoryId: null, month: month, amount: 9, income: true));
    p.saveBudget(MoneyBudget(id: 'food', categoryId: 'food', month: month, amount: 300));
    p.saveEntry(entry('a', EntryKind.expense, 200));
    p.saveEntry(entry('b', EntryKind.expense, 50, category: 'house'));
    p.saveEntry(entry('c', EntryKind.income, 7));
    expect(p.used(p.overallBudget(month, income: false)!), 250);
    expect(p.used(p.overallBudget(month, income: true)!), 7);
    expect(p.used(p.budgets.firstWhere((b) => b.id == 'food')), 200);
    final next = DateTime(2026, 11);
    expect(p.copyBudgets(month, next), 3);
    expect(p.copyBudgets(month, next), 0);
    expect(p.overallBudget(next, income: false)!.amount, 1000000);
    await p.flush();
    p.dispose();
  });
  test('Tổng mục tiêu danh mục không vượt mục tiêu tháng và mục tiêu tháng không thấp hơn tổng', () {
    final p = FinanceProvider();
    p.saveBudget(MoneyBudget(id: 'food', categoryId: 'food', month: month, amount: 300));
    p.saveBudget(MoneyBudget(id: 'house', categoryId: 'house', month: month, amount: 200));
    expect(
        () => p.saveBudget(MoneyBudget(id: 'all', categoryId: null, month: month, amount: 499)), throwsArgumentError);
    p.saveBudget(MoneyBudget(id: 'all', categoryId: null, month: month, amount: 500));
    expect(() => p.saveBudget(MoneyBudget(id: 'house', categoryId: 'house', month: month, amount: 201)),
        throwsArgumentError);
    expect(
        () => p.saveBudget(MoneyBudget(id: 'all', categoryId: null, month: month, amount: 499)), throwsArgumentError);
    p.deleteBudget('all');
    p.saveBudget(MoneyBudget(id: 'house', categoryId: 'house', month: month, amount: 201));
    p.dispose();
  });
  test('Ngân sách tính đúng kỳ ngày tùy chỉnh, bao gồm ngày cuối và chặn kỳ chồng lấn', () async {
    final p = FinanceProvider();
    final start = DateTime(2026, 10, 10);
    final end = DateTime(2026, 11, 5);
    p.saveBudget(
        MoneyBudget(id: 'period', categoryId: 'food', month: month, amount: 1000, startDate: start, endDate: end));
    p.saveEntry(entry('before', EntryKind.expense, 100, date: DateTime(2026, 10, 9)));
    p.saveEntry(entry('start', EntryKind.expense, 200, date: start));
    p.saveEntry(entry('end', EntryKind.expense, 300, date: end));
    p.saveEntry(entry('after', EntryKind.expense, 400, date: DateTime(2026, 11, 6)));
    expect(p.used(p.budgets.single), 500);
    expect(p.budgets.single.toJson()['startDate'], '2026-10-10');
    expect(p.budgets.single.toJson()['endDate'], '2026-11-05');
    final restored = MoneyBudget.fromJson(p.budgets.single.toJson());
    expect(restored.periodStart, start);
    expect(restored.periodEnd, end);
    expect(
        () => p.saveBudget(MoneyBudget(
            id: 'overlap',
            categoryId: 'food',
            month: month,
            amount: 100,
            walletId: 'cash',
            startDate: DateTime(2026, 11, 1),
            endDate: DateTime(2026, 11, 10))),
        throwsArgumentError);
    p.saveBudget(MoneyBudget(
        id: 'next-period',
        categoryId: 'food',
        month: DateTime(2026, 11),
        amount: 500,
        startDate: DateTime(2026, 11, 6),
        endDate: DateTime(2026, 11, 30)));
    final legacy = MoneyBudget.fromJson({
      'id': 'legacy',
      'categoryId': 'food',
      'month': '2026-10-01',
      'amount': 100,
    });
    expect(legacy.periodStart, DateTime(2026, 10, 1));
    expect(legacy.periodEnd, DateTime(2026, 10, 31));
    await p.flush();
    p.dispose();
  });

  test('Bộ lọc ngày chỉ giữ ngân sách giao với khoảng đã chọn', () {
    final p = FinanceProvider();
    final firstHalf = MoneyBudget(
        id: 'food-first-half',
        categoryId: 'food',
        month: DateTime(2026, 12),
        amount: 100,
        startDate: DateTime(2026, 12, 1),
        endDate: DateTime(2026, 12, 15));
    final secondHalf = MoneyBudget(
        id: 'house-second-half',
        categoryId: 'house',
        month: DateTime(2026, 12),
        amount: 200,
        startDate: DateTime(2026, 12, 16),
        endDate: DateTime(2026, 12, 31));
    expect(p.budgetOverlapsPeriod(firstHalf, DateTime(2026, 12, 1), DateTime(2026, 12, 15)), isTrue);
    expect(p.budgetOverlapsPeriod(secondHalf, DateTime(2026, 12, 1), DateTime(2026, 12, 15)), isFalse);
    expect(p.budgetOverlapsPeriod(firstHalf, DateTime(2026, 12, 16), DateTime(2026, 12, 31)), isFalse);
    expect(p.budgetOverlapsPeriod(secondHalf, DateTime(2026, 12, 16), DateTime(2026, 12, 31)), isTrue);
    p.dispose();
  });

  test('Chỉ cảnh báo khi chi tiêu của đúng ngân sách vừa vượt hạn mức', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = await SharedPreferences.getInstance();
    final p = FinanceProvider(storage: storage);
    final alerts = <(String, String, double)>[];
    p.onBudgetExceeded = (b, label, excess) => alerts.add((b.id, label, excess));
    p.saveWallet(const MoneyWallet(id: 'cash', name: 'Tiền mặt', opening: 1000));
    p.saveWallet(const MoneyWallet(id: 'bank', name: 'Ngân hàng'));
    p.saveWallet(const MoneyWallet(id: 'usd', name: 'Đô la', currency: 'USD'));

    void limit(double amount) {
      p.saveBudget(MoneyBudget(
        id: 'food-cash',
        categoryId: 'food',
        walletId: 'cash',
        month: month,
        amount: amount,
      ));
    }

    limit(100);
    p.saveBudget(MoneyBudget(id: 'income', categoryId: null, income: true, month: month, amount: 20));
    p.saveEntry(entry('other-wallet', EntryKind.expense, 150, wallet: 'bank'));
    p.saveEntry(entry('usd', EntryKind.expense, 150, wallet: 'usd'));
    p.saveEntry(entry('other-category', EntryKind.expense, 150, category: 'house'));
    p.saveEntry(entry('other-month', EntryKind.expense, 150, date: DateTime(2026, 9)));
    p.saveEntry(entry('hidden', EntryKind.expense, 150, excluded: true));
    p.saveEntry(entry('transfer', EntryKind.transfer, 20, dest: 'bank'));
    p.saveEntry(entry('income', EntryKind.income, 150));
    p.saveEntry(entry('meal', EntryKind.expense, 100));
    expect(alerts, isEmpty);

    p.saveEntry(entry('meal', EntryKind.expense, 120));
    p.saveEntry(entry('meal', EntryKind.expense, 125));
    expect(alerts, [('food-cash', 'Ăn uống', 20.0)]);
    limit(150);
    limit(115);
    expect(alerts.last, ('food-cash', 'Ăn uống', 10.0));
    p.deleteEntry('meal');
    p.saveEntry(entry('new-meal', EntryKind.expense, 135));
    expect(alerts, hasLength(3));

    p.setReminders(budgetAlerts: false);
    p.deleteEntry('new-meal');
    p.saveEntry(entry('another-meal', EntryKind.expense, 200));
    expect(alerts, hasLength(3));
    await p.flush();
    final restored = FinanceProvider(storage: storage, sessionStore: MemorySessionStore())..restore();
    expect(restored.budgetAlertsEnabled, isFalse);
    restored.dispose();
    p.dispose();
  });

  test('Trả khoản nợ cũ nhất của đúng người, đúng loại nợ và tiền tệ', () async {
    final p = FinanceProvider();
    p.savePerson(const MoneyPerson('an', 'An', 'Bạn bè'));
    p.savePerson(const MoneyPerson('binh', 'Bình', 'Bạn bè'));
    p.saveWallet(const MoneyWallet(id: 'usd', name: 'Đô la', currency: 'USD'));
    p.saveEntry(entry('new', EntryKind.borrow, 200, person: 'an', date: DateTime(2026, 10, 5)));
    p.saveEntry(entry('older-b', EntryKind.borrow, 30, person: 'an'));
    p.saveEntry(entry('older-a', EntryKind.borrow, 100, person: 'an'));
    p.saveEntry(entry('return', EntryKind.repay, 110, person: 'an', date: DateTime(2026, 10, 6)));
    p.saveEntry(entry('loan-usd', EntryKind.borrow, 12.5, wallet: 'usd', person: 'an'));
    p.saveEntry(entry('lent', EntryKind.lend, 50, person: 'an'));
    p.saveEntry(entry('collected', EntryKind.collect, 15, person: 'an'));
    p.saveEntry(entry('other-person', EntryKind.borrow, 80, person: 'binh'));
    p.saveEntry(entry('interest', EntryKind.interestExpense, 15, person: 'an'));
    expect(p.remainingByLoan(), {
      'older-b': 20.0,
      'new': 200.0,
      'loan-usd': 12.5,
      'lent': 35.0,
      'other-person': 80.0,
    });
    p.saveEntry(entry('return', EntryKind.repay, 160, person: 'an', date: DateTime(2026, 10, 6)));
    expect(p.remainingByLoan().containsKey('older-b'), isFalse);
    expect(p.remainingByLoan()['new'], 170);
    await p.flush();
    p.dispose();
  });
}
