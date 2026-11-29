import 'package:finance_app/features/finance/domain/entities/entities.dart';

double? _num(Object? v) => v is num ? v.toDouble() : null;
DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

class AssistantAction {
  const AssistantAction(this.type, this.data);
  final String type;
  final Map<String, dynamic> data;
  factory AssistantAction.fromJson(Map<String, dynamic> j) =>
      AssistantAction('${j['type']}', (j['data'] as Map? ?? {}).cast<String, dynamic>());
}

class AssistantReply {
  const AssistantReply(this.reply, this.source, {this.actions = const [], this.toolsUsed = const []});
  final String reply;

  final String source;
  final List<AssistantAction> actions;
  final List<String> toolsUsed;
  factory AssistantReply.fromJson(Map<String, dynamic> j) =>
      AssistantReply('${j['reply'] ?? ''}', '${j['source'] ?? 'server'}', actions: [
        for (final a in (j['actions'] as List? ?? const []))
          if (a is Map) AssistantAction.fromJson(a.cast<String, dynamic>())
      ], toolsUsed: [
        for (final t in (j['toolsUsed'] as List? ?? const [])) '$t'
      ]);
}

class ForecastResult {
  const ForecastResult(
      {required this.spent,
      required this.projected,
      required this.lower,
      required this.upper,
      required this.daysLeft,
      required this.method,
      this.nextMonth,
      this.byCategory = const {}});
  final double spent, projected, lower, upper;
  final int daysLeft;
  final String method;
  final double? nextMonth;
  final Map<String, double> byCategory;
  factory ForecastResult.fromJson(Map<String, dynamic> j) => ForecastResult(
          spent: _num(j['spent']) ?? 0,
          projected: _num(j['projected']) ?? 0,
          lower: _num(j['lower']) ?? 0,
          upper: _num(j['upper']) ?? 0,
          daysLeft: (j['daysLeft'] as num?)?.toInt() ?? 0,
          method: '${j['method'] ?? ''}',
          nextMonth: _num(j['nextMonth']),
          byCategory: {
            for (final e in ((j['byCategory'] as Map?) ?? {}).entries)
              '${e.key}': _num((e.value as Map?)?['projected']) ?? 0
          });
}

class AnomalyItem {
  const AnomalyItem(this.transactionId, this.score, this.kind, this.reasons);
  final String transactionId, kind;
  final double score;
  final List<String> reasons;
}

class CategorySpike {
  const CategorySpike(this.categoryId, this.recent, this.baseline, this.ratio);
  final String categoryId;
  final double recent, baseline, ratio;
}

class BudgetSuggestion {
  const BudgetSuggestion(this.categoryId, this.amount, this.group, this.note);
  final String categoryId, group, note;
  final double amount;
}

class ServerInsights {
  const ServerInsights(
      {this.forecast, this.anomalies = const [], this.spikes = const [], this.budgets = const [], this.plan});
  final ForecastResult? forecast;
  final List<AnomalyItem> anomalies;
  final List<CategorySpike> spikes;
  final List<BudgetSuggestion> budgets;
  final Map<String, dynamic>? plan;

  factory ServerInsights.fromJson(Map<String, dynamic> j) {
    final a = j['anomalies'] as Map?;
    final b = j['budgets'] as Map?;
    return ServerInsights(
        forecast: j['forecast'] is Map ? ForecastResult.fromJson((j['forecast'] as Map).cast()) : null,
        anomalies: [
          for (final x in (a?['anomalies'] as List? ?? const []))
            AnomalyItem('${x['transactionId']}', _num(x['score']) ?? 0, '${x['kind']}',
                [for (final r in x['reasons'] as List) '$r'])
        ],
        spikes: [
          for (final x in (a?['spikes'] as List? ?? const []))
            CategorySpike('${x['categoryId']}', _num(x['recent']) ?? 0, _num(x['baseline']) ?? 0, _num(x['ratio']) ?? 0)
        ],
        budgets: [
          for (final x in (b?['suggestions'] as List? ?? const []))
            BudgetSuggestion('${x['categoryId']}', _num(x['amount']) ?? 0, '${x['group']}', '${x['note'] ?? ''}')
        ],
        plan: (b?['plan'] as Map?)?.cast<String, dynamic>());
  }
}

class ReceiptItem {
  const ReceiptItem(this.name, this.amount, {this.quantity, this.unitPrice, this.categoryId});
  final String name;
  final double amount;
  final double? quantity, unitPrice;
  final String? categoryId;

  ReceiptItem withCategory(String? id) =>
      ReceiptItem(name, amount, quantity: quantity, unitPrice: unitPrice, categoryId: id);

  factory ReceiptItem.fromJson(Map<String, dynamic> j) => ReceiptItem('${j['name']}', _num(j['amount']) ?? 0,
      quantity: _num(j['quantity']), unitPrice: _num(j['unitPrice']), categoryId: j['categoryId'] as String?);
}

class ReceiptResult {
  const ReceiptResult(
      {this.merchant,
      this.address,
      this.total,
      this.vat,
      this.vatRate,
      this.receiptType,
      this.date,
      this.note = '',
      this.categoryId,
      this.items = const [],
      this.source = '',
      this.confidence = 0,
      this.checks = const [],
      this.rawText = '',
      this.kind = EntryKind.expense});
  final String? merchant, address, receiptType, categoryId;
  final EntryKind kind;
  final double? total, vat, vatRate;
  final DateTime? date;
  final String note, source, rawText;
  final List<ReceiptItem> items;

  final double confidence;
  final List<String> checks;

  factory ReceiptResult.fromJson(Map<String, dynamic> j) => ReceiptResult(
      merchant: j['merchant'] as String?,
      address: j['address'] as String?,
      total: _num(j['total']),
      vat: _num(j['vat']),
      vatRate: _num(j['vatRate']),
      receiptType: j['receiptType'] as String?,
      date: _date(j['date']),
      note: '${j['note'] ?? ''}',
      categoryId: j['categoryId'] as String?,
      source: '${j['source'] ?? ''}',
      confidence: _num(j['confidence']) ?? 0,
      checks: [for (final c in (j['checks'] as List? ?? const [])) '$c'],
      rawText: '${j['rawText'] ?? ''}',
      kind: j['kind'] == 'income' ? EntryKind.income : EntryKind.expense,
      items: [
        for (final i in (j['items'] as List? ?? const []))
          if (i is Map) ReceiptItem.fromJson(i.cast<String, dynamic>())
      ]);

  ReceiptResult withSource(String value, {String? text}) => copyWith(source: value, rawText: text);

  ReceiptResult copyWith(
          {String? source,
          String? rawText,
          EntryKind? kind,
          String? categoryId,
          List<ReceiptItem>? items,
          String? receiptType}) =>
      ReceiptResult(
          merchant: merchant,
          address: address,
          total: total,
          vat: vat,
          vatRate: vatRate,
          receiptType: receiptType ?? this.receiptType,
          date: date,
          note: note,
          categoryId: categoryId ?? this.categoryId,
          items: items ?? this.items,
          source: source ?? this.source,
          confidence: confidence,
          checks: checks,
          rawText: rawText ?? this.rawText,
          kind: kind ?? this.kind);

  ReceiptResult categorized(EntryKind kind, String? categoryId, List<ReceiptItem> items) => ReceiptResult(
      merchant: merchant,
      address: address,
      total: total,
      vat: vat,
      vatRate: vatRate,
      receiptType: receiptType,
      date: date,
      note: note,
      categoryId: categoryId,
      items: items,
      source: source,
      confidence: confidence,
      checks: checks,
      rawText: rawText,
      kind: kind);
}

EntryKind kindFromName(String? name) => EntryKind.values.where((k) => k.name == name).firstOrNull ?? EntryKind.expense;
