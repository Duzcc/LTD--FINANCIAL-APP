import 'dart:math' as math;
import 'package:finance_app/features/finance/domain/ledger_queries.dart';
import 'package:finance_app/features/ai/domain/entities/ai_models.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';

enum InsightLevel { good, info, warning, danger }

class Insight {
  const Insight(this.level, this.title, this.detail, {this.categoryId});
  final InsightLevel level;
  final String title, detail;
  final String? categoryId;
}

class SpendForecast {
  const SpendForecast(
      {required this.spent, required this.projected, required this.dailyAverage, required this.daysLeft, this.target});
  final double spent, projected, dailyAverage;
  final int daysLeft;
  final double? target;
  bool get overBudget => target != null && projected > target!;
}

class FinanceInsights {
  FinanceInsights(this.p, {DateTime? now, this.server}) : now = now ?? DateTime.now();
  final LedgerQueries p;
  final DateTime now;

  final ForecastResult? server;

  String _m(double v) {
    final s = v.round().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}.');
    return p.currency == 'VND' ? '$s ₫' : '$s ${p.currency}';
  }

  DateTime get _monthStart => DateTime(now.year, now.month);
  int get _daysInMonth => DateTime(now.year, now.month + 1, 0).day;
  MoneyBudget? get _monthlyBudget =>
      p.overallBudgetForPeriod(_monthStart, DateTime(now.year, now.month + 1, 0), income: false);

  SpendForecast forecast() {
    final srv = server;
    if (srv != null) {
      return SpendForecast(
          spent: srv.spent,
          projected: srv.projected,
          dailyAverage:
              (srv.daysLeft > 0 ? (srv.projected - srv.spent) / srv.daysLeft : srv.spent / now.day).roundToDouble(),
          daysLeft: srv.daysLeft,
          target: _monthlyBudget?.amount);
    }
    final spent = p.total(now, income: false);
    final elapsed = now.day;
    final daysLeft = _daysInMonth - elapsed;
    final thisDaily = spent / elapsed;
    var history = 0.0, months = 0;
    for (var i = 1; i <= 3; i++) {
      final m = DateTime(now.year, now.month - i);
      final v = p.total(m, income: false);
      if (v > 0) {
        history += v / DateTime(m.year, m.month + 1, 0).day;
        months++;
      }
    }
    final histDaily = months == 0 ? thisDaily : history / months;
    final w = math.min(1.0, elapsed / 15);
    final daily = w * thisDaily + (1 - w) * histDaily;
    final target = _monthlyBudget?.amount;
    return SpendForecast(
        spent: spent,
        projected: (spent + daily * daysLeft).roundToDouble(),
        dailyAverage: daily.roundToDouble(),
        daysLeft: daysLeft,
        target: target);
  }

  bool get _hasHistory => [1, 2, 3].any((i) => p.total(DateTime(now.year, now.month - i), income: false) > 0);

  List<Insight> all() {
    final out = <Insight>[];
    final f = forecast();
    if (f.spent > 0 && server == null && !_hasHistory && now.day < 3) {
      out.add(Insight(InsightLevel.info, 'Đang học thói quen chi tiêu của bạn',
          'Cần thêm vài ngày ghi chép để dự báo cuối tháng chính xác. Đến nay bạn đã chi ${_m(f.spent)}.'));
    } else if (f.spent > 0) {
      if (f.overBudget) {
        out.add(Insight(InsightLevel.danger, 'Dự kiến vượt ngân sách tháng',
            'Với tốc độ hiện tại (${_m(f.dailyAverage)}/ngày), tháng này bạn sẽ chi khoảng ${_m(f.projected)}, vượt mục tiêu ${_m(f.target!)} khoảng ${_m(f.projected - f.target!)}.'));
      } else {
        out.add(Insight(
            InsightLevel.info,
            'Dự báo chi tiêu cuối tháng: ${_m(f.projected)}',
            f.target == null
                ? 'Trung bình ${_m(f.dailyAverage)}/ngày, còn ${f.daysLeft} ngày. Hãy đặt mục tiêu tháng để được cảnh báo sớm.'
                : 'Nằm trong mục tiêu ${_m(f.target!)}; bạn còn dư khoảng ${_m(f.target! - f.projected)}.'));
      }
    }

    for (final c in p.categories.where((c) => !c.income)) {
      final current = p.total(now, income: false, categoryId: c.id);
      if (current <= 0) continue;
      var sum = 0.0, n = 0;
      for (var i = 1; i <= 3; i++) {
        final start = DateTime(now.year, now.month - i);
        if (p.total(start, income: false, categoryId: c.id) <= 0) continue;
        // so với cùng số ngày đầu tháng trước: tiền nhà đóng ngày 3 không bị coi là "tăng 900%"
        final day = math.min(now.day, DateTime(start.year, start.month + 1, 0).day);
        sum += p.sumBetween(start, DateTime(start.year, start.month, day + 1), income: false, categoryId: c.id);
        n++;
      }
      if (n == 0) continue;
      final expected = sum / n;
      if (expected > 0 && current > expected * 1.5 && current - expected > 100000) {
        out.add(Insight(InsightLevel.warning, '${c.name} tăng ${((current / expected - 1) * 100).round()}%',
            'Từ đầu tháng bạn đã chi ${_m(current)} cho ${c.name}, trong khi cùng kỳ các tháng trước trung bình ${_m(expected)}.',
            categoryId: c.id));
      }
    }

    for (final b in p.budgets.where(
        (b) => b.categoryId != null && !p.budgetIncome(b) && b.currency == p.currency && p.budgetCoversDate(b, now))) {
      final used = p.used(b) / b.amount;
      final name = p.category(b.categoryId)?.name ?? '';
      final elapsed = DateTime(now.year, now.month, now.day).difference(b.periodStart).inDays + 1;
      final days = b.periodEnd.difference(b.periodStart).inDays + 1;
      final periodProgress = elapsed / days;
      if (used > 1) {
        out.add(Insight(
            InsightLevel.danger, 'Đã vượt ngân sách $name', 'Đã dùng ${(used * 100).round()}% hạn mức ${_m(b.amount)}.',
            categoryId: b.categoryId));
      } else if (used > periodProgress + .2 && used > .5) {
        out.add(Insight(InsightLevel.warning, 'Ngân sách $name đang tiêu nhanh',
            'Đã dùng ${(used * 100).round()}% hạn mức trong khi mới qua ${(periodProgress * 100).round()}% kỳ. Có thể chi tối đa ${_m((b.amount - p.used(b)) / math.max(1, b.periodEnd.difference(DateTime(now.year, now.month, now.day)).inDays + 1))}/ngày.',
            categoryId: b.categoryId));
      }
    }

    final recent = p
        .between(now.subtract(const Duration(days: 90)), now.add(const Duration(days: 1)), unit: p.currency)
        .where((e) => e.kind.isExpense && !e.excluded)
        .toList();
    if (recent.length >= 8) {
      final mean = recent.fold(0.0, (s, e) => s + e.amount) / recent.length;
      final sd = math.sqrt(recent.fold(0.0, (s, e) => s + math.pow(e.amount - mean, 2)) / recent.length);
      // tiền nhà, học phí lặp lại hằng tháng thì không phải khoản chi lớn bất thường
      bool monthly(MoneyEntry e) => recent.any((o) {
            final days = e.date.difference(o.date).inDays.abs();
            final same = o.categoryId == e.categoryId || (o.note.isNotEmpty && o.note == e.note);
            return o.id != e.id && same && days >= 20 && days <= 40 && (o.amount - e.amount).abs() <= .25 * e.amount;
          });
      for (final e in recent.where(
          (e) => e.date.isAfter(now.subtract(const Duration(days: 30))) && e.amount > mean + 3 * sd && !monthly(e))) {
        out.add(Insight(InsightLevel.info, 'Khoản chi lớn: ${_m(e.amount)}',
            '${p.category(e.categoryId)?.name ?? e.kind.label}${e.note.isEmpty ? '' : ' – ${e.note}'} ngày ${e.date.day}/${e.date.month}, cao hơn nhiều so với mức thường ngày (${_m(mean)}).',
            categoryId: e.categoryId));
      }
    }

    // tính theo số chi dự kiến cả tháng: đầu tháng lương vừa về, tính theo số đã chi luôn ra gần 100%
    final income = p.total(now, income: true), expense = math.max(f.projected, f.spent);
    if (income > 0) {
      final rate = (income - expense) / income;
      out.add(Insight(
          rate >= .2
              ? InsightLevel.good
              : rate >= 0
                  ? InsightLevel.info
                  : InsightLevel.danger,
          'Tỷ lệ tiết kiệm dự kiến tháng này: ${(rate * 100).round()}%',
          rate >= .2
              ? 'Rất tốt! Bạn đang để dành hơn 20% thu nhập.'
              : rate >= 0
                  ? 'Mục tiêu phổ biến là để dành 20% thu nhập (quy tắc 50/30/20).'
                  : 'Dự kiến chi vượt thu nhập ${_m(expense - income)}.'));
    }
    const order = [InsightLevel.danger, InsightLevel.warning, InsightLevel.info, InsightLevel.good];
    out.sort((a, b) => order.indexOf(a.level).compareTo(order.indexOf(b.level)));
    return out;
  }

  Map<String, Object> summary() {
    final f = forecast();
    final byCat = [
      for (final c in p.categories.where((c) => !c.income)) (c.name, p.total(now, income: false, categoryId: c.id))
    ].where((x) => x.$2 > 0).toList()
      ..sort((a, b) => b.$2.compareTo(a.$2));
    return {
      'month': '${now.month}/${now.year}',
      'currency': p.currency,
      'balance': p.totalBalance(p.currency),
      'income': p.total(now, income: true),
      'expense': f.spent,
      'forecast': f.projected,
      'target': f.target ?? 0,
      'topCategories': byCat.take(5).map((e) => '${e.$1}: ${_m(e.$2)}').toList(),
      'receivable': p.debt(borrowed: false),
      'payable': p.debt(borrowed: true),
      'monthStart': _monthStart.toIso8601String(),
    };
  }

  /// Bản tin tuần: chi từ thứ Hai đến [now], mục chi nhiều nhất và so với cùng kỳ tuần trước.
  ({String title, String body})? weeklyDigest() {
    final start = DateTime(now.year, now.month, now.day - now.weekday + 1);
    final lastStart = start.subtract(const Duration(days: 7)), lastEnd = now.subtract(const Duration(days: 7));
    final byCategory = <String?, double>{};
    for (final e in p.between(start, now, unit: p.currency).where((e) => !e.excluded && e.kind.isExpense)) {
      byCategory[e.categoryId] = (byCategory[e.categoryId] ?? 0) + e.amount;
    }
    if (byCategory.isEmpty) return null;
    final spent = byCategory.values.fold(0.0, (a, b) => a + b);
    final top = byCategory.entries.reduce((a, b) => a.value >= b.value ? a : b);
    final last = p.sumBetween(lastStart, lastEnd, income: false);
    final change = last > 0 ? ((spent - last) / last * 100).round() : null;
    return (
      title: 'Tuần này bạn chi ${_m(spent)}',
      body: '${[
        'Nhiều nhất: ${p.category(top.key)?.name ?? 'Khác'} ${_m(top.value)}',
        if (change != null) change >= 0 ? 'tăng $change% so với tuần trước' : 'giảm ${-change}% so với tuần trước',
      ].join(', ')}. Chạm để trợ lý phân tích.',
    );
  }
}
