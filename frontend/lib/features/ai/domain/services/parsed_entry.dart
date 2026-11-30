import 'package:finance_app/features/finance/domain/entities/entities.dart';

class ParsedEntry {
  ParsedEntry(
      {required this.kind,
      required this.amount,
      required this.date,
      required this.note,
      this.categoryId,
      this.personId,
      this.newPersonName,
      this.walletId,
      this.confidence = 0});
  final EntryKind kind;
  final double? amount;
  final DateTime date;
  final String note;
  final String? categoryId, personId, newPersonName, walletId;

  final double confidence;
}
