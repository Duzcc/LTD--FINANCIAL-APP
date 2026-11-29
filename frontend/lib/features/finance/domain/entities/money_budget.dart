import 'package:finance_app/core/utils/dates.dart';
import 'package:finance_app/core/utils/json_fields.dart';

class MoneyBudget {
  const MoneyBudget(
      {required this.id,
      required this.categoryId,
      required this.month,
      required this.amount,
      this.startDate,
      this.endDate,
      this.walletId,
      this.currency = 'VND',
      this.income = false});
  final String id, currency;
  final String? categoryId, walletId;
  final DateTime month;
  final DateTime? startDate, endDate;
  final double amount;
  final bool income;
  bool get isOverall => categoryId == null;
  DateTime get periodStart => startDate == null ? DateTime(month.year, month.month) : dateOnly(startDate!);
  DateTime get periodEnd => endDate == null ? DateTime(month.year, month.month + 1, 0) : dateOnly(endDate!);

  String _dateString(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  Map<String, dynamic> toJson() => {
        'id': id,
        'categoryId': categoryId,
        'month': '${month.year.toString().padLeft(4, '0')}-${month.month.toString().padLeft(2, '0')}-01',
        'startDate': _dateString(periodStart),
        'endDate': _dateString(periodEnd),
        'amount': amount,
        'walletId': walletId,
        'currency': currency,
        'income': income
      };
  factory MoneyBudget.fromJson(Map<String, dynamic> j) {
    final m = parseLocalDate(j['month'])!;
    final start = parseLocalDate(j['startDate']);
    final end = parseLocalDate(j['endDate']);
    return MoneyBudget(
        id: j['id'],
        categoryId: j['categoryId'],
        month: DateTime((start ?? m).year, (start ?? m).month),
        startDate: start,
        endDate: end,
        amount: parseNumber(j['amount']),
        walletId: j['walletId'],
        currency: j['currency'] ?? 'VND',
        income: j['income'] == true);
  }
}
