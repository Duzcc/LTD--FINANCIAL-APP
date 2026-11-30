import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';
import 'package:finance_app/features/ai/domain/services/quick_parser.dart';
import 'package:finance_app/features/transactions/presentation/screens/add_transaction_screen.dart';

Future<void> openParsedEntry(BuildContext context, ParsedEntry r, {String? photo}) async {
  final p = context.read<FinanceProvider>();
  var personId = r.personId;
  if (personId == null && r.newPersonName != null) {
    final existing = p.people.where((x) => x.name.toLowerCase() == r.newPersonName!.toLowerCase()).firstOrNull;
    if (existing != null) {
      personId = existing.id;
    } else {
      final person = MoneyPerson(p.newId(), r.newPersonName!, 'Bạn bè & Đồng nghiệp');
      p.savePerson(person);
      personId = person.id;
    }
  }
  await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AddTransactionScreen(
          initialKind: r.kind,
          initialAmount: r.amount,
          initialWalletId: r.walletId,
          initialPersonId: personId,
          initialCategoryId: r.categoryId,
          initialNote: r.note,
          initialDate: r.date,
          initialPhoto: photo)));
}
