import 'package:finance_app/features/ai/domain/entities/ai_models.dart';

class ReceiptGroup {
  const ReceiptGroup(this.categoryId, this.amount, this.items);
  final String categoryId;
  final double amount;
  final List<ReceiptItem> items;

  // ghi đủ từng món kèm số lượng để xem lại trong sổ giao dịch; ghi chú tối đa 500 ký tự
  String note(String? merchant) {
    final names = [
      for (final i in items) i.quantity != null && i.quantity! > 1 ? '${i.name} ×${i.quantity!.round()}' : i.name
    ].join(', ');
    final text = names.isEmpty ? merchant ?? 'Hóa đơn' : (merchant == null ? names : '$merchant: $names');
    return text.length > 500 ? '${text.substring(0, 499)}…' : text;
  }
}

bool itemsMatchTotal(List<ReceiptItem> items, double total) {
  final sum = items.fold(0.0, (s, i) => s + i.amount);
  return sum > 0 && sum >= total * .5 && sum <= total * 1.5;
}

List<ReceiptGroup> splitReceipt(List<ReceiptItem> items, double total, String fallbackCategoryId) {
  if (total <= 0) return const [];
  if (!itemsMatchTotal(items, total)) return [ReceiptGroup(fallbackCategoryId, total, items)];
  final byCategory = <String, List<ReceiptItem>>{};
  for (final i in items) {
    byCategory.putIfAbsent(i.categoryId ?? fallbackCategoryId, () => []).add(i);
  }
  final sum = items.fold(0.0, (s, i) => s + i.amount);
  final groups = [
    for (final e in byCategory.entries)
      ReceiptGroup(e.key, (e.value.fold(0.0, (s, i) => s + i.amount) * total / sum).roundToDouble(), e.value)
  ]..sort((a, b) => b.amount.compareTo(a.amount));
  final residue = total - groups.fold(0.0, (s, g) => s + g.amount);
  if (residue != 0) {
    final first = groups.first;
    groups[0] = ReceiptGroup(first.categoryId, first.amount + residue, first.items);
  }
  return groups.where((g) => g.amount > 0).toList();
}
