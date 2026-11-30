import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:finance_app/core/widgets/brand_logo.dart';
import 'package:finance_app/core/utils/dates.dart';
import 'package:finance_app/features/ai/data/repositories/ai_repository.dart';
import 'package:finance_app/features/ai/domain/entities/ai_models.dart';
import 'package:finance_app/features/ai/domain/services/category_model.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';
import 'package:finance_app/core/widgets/finance_ui.dart';
import 'package:finance_app/core/widgets/photo_picker.dart';
import 'package:finance_app/features/wallets/presentation/widgets/select_wallet_sheet.dart';
import 'package:finance_app/features/wallets/presentation/screens/create_wallet_screen.dart';
import 'package:finance_app/features/categories/presentation/screens/select_category_screen.dart';
import 'package:finance_app/features/categories/presentation/screens/select_person_screen.dart';
import 'package:finance_app/features/finance/presentation/widgets/entity_icons.dart';

class AddTransactionScreen extends StatefulWidget {
  const AddTransactionScreen(
      {super.key,
      this.entry,
      this.initialKind = EntryKind.expense,
      this.initialWalletId,
      this.initialDestinationId,
      this.initialPersonId,
      this.initialAmount,
      this.initialCategoryId,
      this.initialNote,
      this.initialDate,
      this.initialPhoto});
  final MoneyEntry? entry;
  final EntryKind initialKind;
  final String? initialWalletId, initialDestinationId, initialPersonId, initialCategoryId, initialNote;
  final double? initialAmount;
  final DateTime? initialDate;

  final String? initialPhoto;
  @override
  State<AddTransactionScreen> createState() => _AddTransactionScreenState();
}

class _AddTransactionScreenState extends State<AddTransactionScreen> {
  final form = GlobalKey<FormState>();
  late final amount = TextEditingController(text: formatAmountInput(widget.entry?.amount ?? widget.initialAmount ?? 0));
  late final note = TextEditingController(text: widget.entry?.note ?? widget.initialNote ?? '');
  late EntryKind kind = widget.entry?.kind ?? widget.initialKind;
  late String? walletId = widget.entry?.walletId ?? widget.initialWalletId,
      destinationId = widget.entry?.destinationId ?? widget.initialDestinationId,
      categoryId = widget.entry?.categoryId ?? widget.initialCategoryId,
      personId = widget.entry?.personId ?? widget.initialPersonId;
  late DateTime date = widget.entry?.date ?? widget.initialDate ?? DateTime.now();
  late String? photo = widget.entry?.photo ?? widget.initialPhoto;
  late final String entryId = widget.entry?.id ?? context.read<FinanceProvider>().newId();
  // Khoản điều chỉnh số dư không có danh mục; sửa lại vẫn giữ nguyên như vậy.
  late final bool adjustment = widget.entry?.adjustment ?? false;
  late bool categoryTouched = widget.entry != null || widget.initialCategoryId != null;
  String? suggestedCategory;
  late DateTime? dueDate = widget.entry?.dueDate;
  late final String initialSignature;
  bool saving = false;
  int get tab => kind.isDebt ? 3 : kind.index;

  @override
  void initState() {
    super.initState();
    final p = context.read<FinanceProvider>();
    if (p.findWallet(walletId) == null) walletId = p.wallets.firstOrNull?.id;
    if (!adjustment) categoryId ??= p.categories.where((c) => c.income == kind.isIncome).firstOrNull?.id;
    initialSignature = signature;
  }

  String get signature =>
      '$kind|${amount.text}|$walletId|$destinationId|$categoryId|$personId|$date|$dueDate|${note.text}|$photo';

  void suggestCategory(String text) {
    if (!(kind.isExpense || kind.isIncome) || text.trim().length < 2) {
      setState(() => suggestedCategory = null);
      return;
    }
    final p = context.read<FinanceProvider>();
    final model = p.cached(() => CategoryModel.train(p.categories, p.entries));
    final s = model.suggest(text, income: kind.isIncome);
    setState(() {
      suggestedCategory = s;
      if (s != null && !categoryTouched) categoryId = s;
    });
  }

  Future<void> pickPhoto(ImageSource source) async {
    final path = await choosePhoto(context, source, maxWidth: 1600, quality: 80);
    if (path == null || !mounted) return;
    setState(() => photo = path);
    await readReceipt(path);
  }

  // Đọc ảnh hóa đơn vừa đính kèm rồi điền sẵn số tiền, ngày, ghi chú, danh mục; người dùng vẫn sửa được
  Future<void> readReceipt(String path) async {
    final p = context.read<FinanceProvider>();
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(content: Text('Đang đọc hóa đơn…'), duration: Duration(seconds: 2)));
    final r = await AiRepository(p).readReceipt(path).then<ReceiptResult?>((v) => v, onError: (_) => null);
    if (!mounted || photo != path) return;
    messenger.hideCurrentSnackBar();
    if (r == null || r.total == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Chưa đọc được tổng tiền trên ảnh, bạn nhập tay nhé.')));
      return;
    }
    final now = DateTime.now();
    final d = r.date;
    final oldDate = d != null && now.difference(d).inDays > 60;
    setState(() {
      if (widget.entry == null && (kind.isExpense || kind.isIncome)) kind = r.kind;
      amount.text = formatAmountInput(r.total!);
      if (d != null && !d.isAfter(now) && !oldDate) {
        date = d.hour == 0 && d.minute == 0 ? DateTime(d.year, d.month, d.day, 12) : d;
      }
      if (note.text.trim().isEmpty) note.text = r.note.length > 500 ? r.note.substring(0, 500) : r.note;
      if (!categoryTouched && p.category(r.categoryId)?.income == kind.isIncome) categoryId = r.categoryId;
    });
    messenger.showSnackBar(SnackBar(
        duration: const Duration(seconds: 5),
        content: Text([
          'Đã điền từ hóa đơn${r.merchant == null ? '' : ' ${r.merchant}'}: ${money(r.total!, p.currency)}'
              '${r.items.isEmpty ? '' : ', ${r.items.length} món'}.',
          if (oldDate) 'Ngày in trên hóa đơn là ${dayLabel(d)}, đã giữ ngày hôm nay.',
          if (r.items.length > 1) 'Muốn tách theo từng danh mục thì dùng Quét hóa đơn ở nút +.',
        ].join(' '))));
  }

  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  void changeKind(EntryKind next) {
    final p = context.read<FinanceProvider>();
    setState(() {
      final incomeChanged = next.isIncome != kind.isIncome;
      kind = next;
      final current = p.category(categoryId);
      if (incomeChanged || current == null || current.income != kind.isIncome) {
        categoryId = p.categories.where((c) => c.income == kind.isIncome).firstOrNull?.id;
      }
    });
  }

  Future<void> pickWallet({bool destination = false}) async {
    final p = context.read<FinanceProvider>();
    final id = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => SelectWalletSheet(
            selectedWallet: destination ? destinationId : walletId,
            excludeId: destination ? walletId : null,
            currency: destination && walletId != null ? p.wallet(walletId!).currency : null));
    if (id == null || !mounted) return;
    setState(() {
      if (destination) {
        destinationId = id;
      } else {
        walletId = id;
        if (destinationId != null && p.findWallet(destinationId)?.currency != p.wallet(id).currency) {
          destinationId = null;
        }
        if (destinationId == id) destinationId = null;
      }
    });
  }

  double available(FinanceProvider p, String id) {
    var value = p.balance(id);
    final old = widget.entry;
    if (old != null) {
      if (old.walletId == id) value -= old.amount * old.kind.sign;
      if (old.kind == EntryKind.transfer && old.destinationId == id) {
        value -= old.amount;
      }
    }
    return value;
  }

  List<String> overBudgets(FinanceProvider p, double value, MoneyWallet w) {
    final old = widget.entry;
    bool hit(MoneyBudget b, String? cat, String wallet, DateTime d) =>
        p.budgetCoversDate(b, d) &&
        (b.categoryId == null || b.categoryId == cat) &&
        (b.walletId == null || b.walletId == wallet);
    final out = <String>[];
    for (final b in p.budgets) {
      if (p.budgetIncome(b) || b.currency != w.currency || !hit(b, categoryId, w.id, date)) continue;
      var spent = p.used(b) + value;
      // Khi sửa thì số cũ đã nằm trong phần đã chi, phải trừ ra
      if (old != null &&
          old.kind.isExpense &&
          !old.excluded &&
          p.findWallet(old.walletId)?.currency == b.currency &&
          hit(b, old.categoryId, old.walletId, old.date)) {
        spent -= old.amount;
      }
      if (spent > b.amount + 1e-9) {
        final name = b.categoryId == null ? 'mục tiêu chi tổng' : 'mục tiêu ${p.category(b.categoryId)?.name ?? ''}';
        out.add('vượt $name ${money(spent - b.amount, b.currency)}');
      }
    }
    return out;
  }

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    if (walletId == null) {
      message(context, 'Vui lòng tạo và chọn ví.');
      return;
    }
    final p = context.read<FinanceProvider>();
    final value = parseAmount(amount.text)!;
    final w = p.wallet(walletId!);
    if (kind.sign < 0 && kind != EntryKind.transfer) {
      final left = available(p, w.id);
      if (value > left + 1e-9) {
        final go = await confirmAction(context,
            title: 'Số tiền vượt số dư ví',
            content:
                'Số dư hiện có của ví ${w.name} là ${money(left, w.currency)}. Sau giao dịch, ví sẽ âm ${money(value - left, w.currency)}. Bạn vẫn muốn lưu?',
            confirm: 'Vẫn lưu');
        if (!go || !mounted) return;
      }
    }
    if (kind.isExpense && !(widget.entry?.excluded ?? false)) {
      final over = overBudgets(p, value, w);
      if (over.isNotEmpty) {
        // Giao dịch đã xảy ra rồi nên chỉ cảnh báo, vẫn cho ghi lại
        final go = await confirmAction(context,
            title: 'Vượt ngân sách',
            content: 'Giao dịch này làm ${over.join(', ')}. Bạn vẫn muốn lưu?',
            confirm: 'Vẫn lưu');
        if (!go || !mounted) return;
      }
    }
    setState(() => saving = true);
    final saved = await attempt(context, () {
      p.saveEntry(MoneyEntry(
          id: entryId,
          kind: kind,
          amount: value,
          walletId: walletId!,
          destinationId: kind == EntryKind.transfer ? destinationId : null,
          categoryId: (kind.isExpense || kind.isIncome) && !adjustment ? categoryId : null,
          personId: kind == EntryKind.transfer ? null : personId,
          date: date,
          dueDate: kind.isDebt ? dueDate : null,
          note: note.text.trim(),
          excluded: widget.entry?.excluded ?? false,
          photo: photo,
          recurringId: widget.entry?.recurringId,
          adjustment: adjustment && (kind.isExpense || kind.isIncome)));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text(widget.entry == null ? 'Đã lưu giao dịch ${kind.label.toLowerCase()}.' : 'Đã cập nhật giao dịch.')));
      Navigator.pop(context, true);
    });
    if (!saved && mounted) setState(() => saving = false);
  }

  void adjustAmount(double delta) {
    final next = (parseAmount(amount.text) ?? 0) + delta;
    setState(() => amount.text = next <= 0 ? '' : formatAmountInput(next));
  }

  Future<void> leave() async {
    final go = await confirmAction(context,
        title: 'Bỏ thay đổi?',
        content: 'Thông tin bạn vừa nhập sẽ không được lưu.',
        confirm: 'Bỏ thay đổi',
        cancel: 'Tiếp tục nhập',
        danger: true);
    if (go && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<FinanceProvider>();
    final wallet = p.findWallet(walletId);
    final unit = wallet?.currency ?? 'VND';
    final categories = p.categories.where((c) => c.income == kind.isIncome).toList();
    final settle = kind == EntryKind.collect || kind == EntryKind.repay;
    final remaining = personId == null || !settle
        ? null
        : p.debt(borrowed: kind == EntryKind.repay, personId: personId, unit: unit, excludeId: widget.entry?.id);
    return PopScope(
        canPop: saving || signature == initialSignature,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) leave();
        },
        child: FinancePage(
            title: widget.entry == null ? 'Thêm giao dịch mới' : 'Chỉnh sửa giao dịch',
            actions: [
              IconButton(
                  tooltip: 'Đính kèm ảnh hóa đơn',
                  onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      builder: (ctx) => SafeArea(
                              child: Column(mainAxisSize: MainAxisSize.min, children: [
                            ListTile(
                                leading: const Icon(Icons.photo_camera_outlined),
                                title: const Text('Chụp ảnh hóa đơn'),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  pickPhoto(ImageSource.camera);
                                }),
                            ListTile(
                                leading: const Icon(Icons.photo_library_outlined),
                                title: const Text('Chọn từ thư viện'),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  pickPhoto(ImageSource.gallery);
                                }),
                          ]))),
                  icon: const Icon(Icons.receipt_long_outlined)),
            ],
            bottom: FilledButton(
                onPressed: saving ? null : save,
                child: const Padding(padding: EdgeInsets.all(14), child: Text('Lưu giao dịch'))),
            child: Form(
                autovalidateMode: AutovalidateMode.onUserInteraction,
                key: form,
                onChanged: () => setState(() {}),
                child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
                  SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        for (final (i, label) in ['Chi tiêu', 'Thu nhập', 'Chuyển tiền', 'Vay / Nợ'].indexed)
                          Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                  label: Text(label),
                                  selected: tab == i,
                                  onSelected: (_) => changeKind(
                                      [EntryKind.expense, EntryKind.income, EntryKind.transfer, EntryKind.borrow][i]))),
                      ])),
                  if (kind.isDebt) ...[
                    const SizedBox(height: 12),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final k in EntryKind.values.where((k) => k.isDebt))
                        ChoiceChip(label: Text(k.label), selected: kind == k, onSelected: (_) => changeKind(k)),
                    ]),
                    const SizedBox(height: 8),
                    Row(children: [
                      Icon(kind.sign > 0 ? Icons.south_west : Icons.north_east,
                          size: 16, color: kind.sign > 0 ? AppColors.primaryGreen : AppColors.accentRed),
                      const SizedBox(width: 6),
                      Expanded(
                          child: Text(
                              '${kind.sign > 0 ? 'Tiền vào ví' : 'Tiền ra khỏi ví'}${kind == EntryKind.interestIncome || kind == EntryKind.interestExpense ? ' • tính vào báo cáo thu chi' : ' • không tính vào thu chi'}',
                              style: const TextStyle(fontSize: 12))),
                    ]),
                  ],
                  const SizedBox(height: 16),
                  Panel(
                      child: TextFormField(
                    key: const ValueKey('transaction-amount'),
                    controller: amount,
                    inputFormatters: [AmountInputFormatter()],
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w700,
                        color: kind == EntryKind.transfer
                            ? AppColors.textPrimary
                            : kind.sign < 0
                                ? AppColors.accentRed
                                : AppColors.primaryGreen),
                    decoration: InputDecoration(
                        labelText: 'Số tiền giao dịch',
                        hintText: '0',
                        suffixText: unit,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        filled: false),
                    validator: validatePositiveAmount,
                  )),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        for (final n in [20000, 50000, 100000, 200000, 500000])
                          Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ActionChip(
                                  label: Text('+${n ~/ 1000}k',
                                      style:
                                          const TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w600)),
                                  onPressed: () => adjustAmount(n.toDouble()))),
                      ])),
                  const SizedBox(height: 6),
                  Builder(builder: (_) {
                    final hasAmount = (parseAmount(amount.text) ?? 0) > 0;
                    return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: [
                          for (final n in [20000, 50000, 100000, 200000, 500000])
                            Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ActionChip(
                                    label: Text('-${n ~/ 1000}k',
                                        style: TextStyle(
                                            color: hasAmount ? AppColors.accentRed : AppColors.textSecondary,
                                            fontWeight: FontWeight.w600)),
                                    onPressed: hasAmount ? () => adjustAmount(-n.toDouble()) : null)),
                          if (hasAmount)
                            ActionChip(label: const Text('Xóa'), onPressed: () => setState(() => amount.clear())),
                        ]));
                  }),
                  if ((kind.isExpense || kind.isIncome) && !adjustment) ...[
                    SectionTitle(
                        'Danh mục${p.category(categoryId) == null ? '' : ' • ${p.category(categoryId)!.name}'}',
                        action: 'Xem tất cả', onTap: () async {
                      final c = await openPage<MoneyCategory>(
                          context, SelectCategoryScreen(selectedCategoryId: categoryId, income: kind.isIncome));
                      if (c != null && mounted) {
                        setState(() {
                          categoryId = c.id;
                          categoryTouched = true;
                        });
                      }
                    }),
                    SizedBox(
                        height: 68 + MediaQuery.textScalerOf(context).scale(32),
                        child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: categories.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 8),
                            itemBuilder: (_, i) {
                              final c = categories[i];
                              final selected = c.id == categoryId;
                              return SizedBox(
                                  width: 76,
                                  child: InkWell(
                                      onTap: () => setState(() {
                                            categoryId = c.id;
                                            categoryTouched = true;
                                          }),
                                      borderRadius: BorderRadius.circular(12),
                                      child: Column(children: [
                                        Container(
                                            padding: const EdgeInsets.all(11),
                                            decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: selected ? const Color(0xFFE8D8CB) : Colors.white,
                                                border: Border.all(
                                                    width: selected ? 2 : 1,
                                                    color: selected ? const Color(0xFFAD8D76) : AppColors.divider)),
                                            child: Icon(c.icon, color: const Color(0xFF8D7564))),
                                        const SizedBox(height: 7),
                                        Text(c.name,
                                            maxLines: 2,
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(fontSize: 12))
                                      ])));
                            })),
                  ],
                  if ((kind.isExpense || kind.isIncome) &&
                      suggestedCategory != null &&
                      p.category(suggestedCategory) != null)
                    Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Align(
                            alignment: Alignment.centerLeft,
                            child: ActionChip(
                                avatar: const BrandLogo.ai(size: 18),
                                label: Text(suggestedCategory == categoryId
                                    ? 'AI đã chọn: ${p.category(suggestedCategory)!.name}'
                                    : 'AI gợi ý: ${p.category(suggestedCategory)!.name}'),
                                onPressed: () => setState(() {
                                      categoryId = suggestedCategory;
                                      categoryTouched = true;
                                    })))),
                  const SizedBox(height: 12),
                  ListTile(
                      leading: const RoundIcon(Icons.account_balance_wallet_outlined),
                      title: Text(kind == EntryKind.transfer ? 'Từ ví' : 'Ví thanh toán'),
                      subtitle: Text(wallet == null
                          ? 'Chưa chọn ví'
                          : '${wallet.name} • ${money(p.balance(wallet.id), wallet.currency)}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: pickWallet),
                  if (p.wallets.isEmpty)
                    TextButton.icon(
                        onPressed: () async {
                          await openPage(context, const CreateWalletScreen());
                          if (mounted) {
                            setState(() => walletId = p.wallets.firstOrNull?.id);
                          }
                        },
                        icon: const Icon(Icons.add),
                        label: const Text('Tạo ví đầu tiên')),
                  if (kind == EntryKind.transfer) ...[
                    const SizedBox(height: 10),
                    ListTile(
                        leading: const RoundIcon(Icons.move_to_inbox_outlined),
                        title: const Text('Đến ví'),
                        subtitle: Text(p.findWallet(destinationId) == null
                            ? 'Chọn ví nhận cùng tiền tệ'
                            : p.wallet(destinationId!).name),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => pickWallet(destination: true)),
                    const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text(
                            'Chuyển tiền nội bộ chỉ thay đổi số dư hai ví, không tính vào thu nhập hoặc chi tiêu.'))
                  ],
                  // Chuyển tiền chỉ giữa các ví của mình, không gắn đối tượng.
                  if (kind != EntryKind.transfer) ...[
                    const SizedBox(height: 10),
                    ListTile(
                        leading: const RoundIcon(Icons.person_outline),
                        title: Text(kind.isDebt ? 'Đối tượng (người vay / cho vay)' : 'Đối tượng'),
                        subtitle: Text(personId == null
                            ? (kind.isDebt ? 'Bắt buộc với vay / nợ' : 'Chọn người hoặc cửa hàng')
                            : '${p.personName(personId)}${remaining == null ? '' : ' • ${kind == EntryKind.repay ? 'còn phải trả' : 'còn phải thu'} ${money(remaining, unit)}'}'),
                        trailing: personId == null
                            ? const Icon(Icons.chevron_right)
                            : IconButton(
                                tooltip: 'Bỏ đối tượng',
                                onPressed: () => setState(() => personId = null),
                                icon: const Icon(Icons.clear)),
                        onTap: () async {
                          final person =
                              await openPage<MoneyPerson>(context, SelectPersonScreen(selectedPerson: personId));
                          if (person != null && mounted) {
                            setState(() => personId = person.id);
                          }
                        }),
                  ],
                  if (remaining != null && remaining > 0)
                    Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                            onPressed: () => setState(() => amount.text = formatAmountInput(remaining)),
                            child: Text('Điền toàn bộ ${money(remaining, unit)}'))),
                  const SizedBox(height: 10),
                  ListTile(
                      leading: const RoundIcon(Icons.event_outlined),
                      title: const Text('Thời gian'),
                      subtitle: Text('${dayLabel(date)} • ${TimeOfDay.fromDateTime(date).format(context)}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        final d = await showDatePicker(
                            context: context, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime(2100));
                        if (d == null || !context.mounted) return;
                        final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(date));
                        if (!mounted) return;
                        setState(() {
                          date = DateTime(d.year, d.month, d.day, t?.hour ?? date.hour, t?.minute ?? date.minute);
                          if (dueDate != null && dateOnly(dueDate!).isBefore(dateOnly(date))) {
                            dueDate = null;
                          }
                        });
                      }),
                  if (kind.isDebt) ...[
                    const SizedBox(height: 10),
                    ListTile(
                        leading: const RoundIcon(Icons.event_available),
                        title: const Text('Ngày đến hạn'),
                        subtitle: Text(dueDate == null ? 'Chưa đặt thời hạn' : dayLabel(dueDate!)),
                        trailing: dueDate == null
                            ? const Icon(Icons.chevron_right)
                            : IconButton(
                                tooltip: 'Bỏ thời hạn',
                                onPressed: () => setState(() => dueDate = null),
                                icon: const Icon(Icons.clear)),
                        onTap: () async {
                          final first = DateTime(date.year, date.month, date.day);
                          final d = await showDatePicker(
                              context: context,
                              initialDate: dueDate != null && !dueDate!.isBefore(first) ? dueDate : first,
                              firstDate: first,
                              lastDate: DateTime(2100));
                          if (d != null && mounted) {
                            setState(() => dueDate = d);
                          }
                        })
                  ],
                  const SizedBox(height: 12),
                  Panel(
                      child: TextFormField(
                          key: const ValueKey('transaction-note'),
                          controller: note,
                          onChanged: suggestCategory,
                          maxLines: 3,
                          maxLength: 500,
                          decoration:
                              const InputDecoration(labelText: 'Ghi chú', hintText: 'Bạn đã chi tiêu cho điều gì?'))),
                  if (photo != null) ...[
                    const SizedBox(height: 12),
                    Panel(
                        padding: const EdgeInsets.all(8),
                        child: Row(children: [
                          ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: GestureDetector(
                                  onTap: () => showDialog<void>(
                                      context: context,
                                      builder: (_) =>
                                          Dialog(child: InteractiveViewer(child: Image.file(File(photo!))))),
                                  child: Image.file(File(photo!),
                                      width: 64,
                                      height: 64,
                                      cacheWidth: (64 * MediaQuery.devicePixelRatioOf(context)).round(),
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) => const SizedBox.square(
                                          dimension: 64, child: Icon(Icons.broken_image_outlined))))),
                          const SizedBox(width: 12),
                          const Expanded(child: Text('Ảnh hóa đơn đính kèm (lưu trên thiết bị)')),
                          IconButton(
                              tooltip: 'Bỏ ảnh',
                              onPressed: () => setState(() => photo = null),
                              icon: const Icon(Icons.close)),
                        ])),
                  ],
                  if (widget.entry?.recurringId != null)
                    const Padding(
                        padding: EdgeInsets.only(top: 12),
                        child: Row(children: [
                          Icon(Icons.event_repeat, size: 18),
                          SizedBox(width: 8),
                          Expanded(
                              child: Text('Giao dịch được tạo tự động từ một giao dịch định kỳ.',
                                  style: TextStyle(fontSize: 12))),
                        ])),
                  if (widget.entry != null) ...[
                    const SizedBox(height: 16),
                    TextButton.icon(
                        icon: const Icon(Icons.delete_outline, color: AppColors.accentRed),
                        label: const Text('Xóa giao dịch', style: TextStyle(color: AppColors.accentRed)),
                        onPressed: () async {
                          if (await confirmDelete(context, 'Xóa giao dịch này?') && context.mounted) {
                            setState(() => saving = true);
                            p.deleteEntry(widget.entry!.id);
                            message(context, 'Đã xóa giao dịch.');
                            Navigator.pop(context, true);
                          }
                        })
                  ],
                ]))));
  }
}
