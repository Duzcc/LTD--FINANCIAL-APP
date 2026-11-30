import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:finance_app/core/utils/dates.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';
import 'package:finance_app/core/widgets/finance_ui.dart';
import 'package:finance_app/features/finance/presentation/widgets/entity_icons.dart';

class BudgetsScreen extends StatefulWidget {
  const BudgetsScreen({super.key});
  @override
  State<BudgetsScreen> createState() => _BudgetsScreenState();
}

class _BudgetsScreenState extends State<BudgetsScreen> {
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTimeRange? range;
  bool income = false;
  String walletId = '';
  bool showFilters = false;
  String query = '';
  final search = TextEditingController();

  int get activeFilters => walletId.isEmpty ? 0 : 1;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  DateTime get periodStart => range == null ? DateTime(month.year, month.month) : dateOnly(range!.start);
  DateTime get periodEnd => range == null ? DateTime(month.year, month.month + 1, 0) : dateOnly(range!.end);

  Future<void> pickTimeRange() async {
    final selected = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: DateTime(2100),
        initialDateRange: range ?? DateTimeRange(start: periodStart, end: periodEnd));
    if (selected == null || !mounted) return;
    setState(() {
      month = DateTime(selected.start.year, selected.start.month);
      range = DateTimeRange(start: dateOnly(selected.start), end: dateOnly(selected.end));
    });
  }

  Future<void> openBudgetEditor({MoneyBudget? budget, String? initialCategoryId}) async {
    final selected = await openPage<DateTimeRange>(
        context,
        BudgetEditor(
            month: periodStart,
            income: income,
            startDate: periodStart,
            endDate: periodEnd,
            budget: budget,
            initialCategoryId: initialCategoryId));
    if (selected == null || !mounted) return;
    final start = dateOnly(selected.start);
    final end = dateOnly(selected.end);
    final firstMonth = DateTime(start.year, start.month);
    final lastMonth = DateTime(end.year, end.month + 1, 0);
    setState(() {
      month = firstMonth;
      range =
          start.year == end.year && start.month == end.month ? null : DateTimeRange(start: firstMonth, end: lastMonth);
    });
  }

  Future<void> editOverall(FinanceProvider p, MoneyBudget? current, double categoryTarget) async {
    final text = await editText(context, income ? 'Mục tiêu thu nhập' : 'Mục tiêu chi tiêu',
        initial: current == null && categoryTarget == 0 ? '' : formatAmountInput(current?.amount ?? categoryTarget),
        numeric: true, validator: (value) {
      final error = validatePositiveAmount(value);
      if (error != null) return error;
      if (parseAmount(value!)! < categoryTarget) {
        return 'Mục tiêu tháng không được thấp hơn tổng mục tiêu danh mục (${money(categoryTarget, p.currency)}).';
      }
      return null;
    });
    if (text == null || !mounted) return;
    final amount = parseAmount(text)!;
    attempt(context, () {
      p.saveBudget(MoneyBudget(
          id: current?.id ?? p.newId(),
          categoryId: null,
          month: DateTime(periodStart.year, periodStart.month),
          amount: amount,
          startDate: periodStart,
          endDate: periodEnd,
          currency: p.currency,
          income: income));
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<FinanceProvider>();
    final now = DateTime.now();
    if (walletId.isNotEmpty && !p.wallets.any((w) => w.id == walletId && w.currency == p.currency)) {
      walletId = '';
    }
    final allBudgets = p.budgets
        .where((b) =>
            b.categoryId != null &&
            p.budgetOverlapsPeriod(b, periodStart, periodEnd) &&
            b.currency == p.currency &&
            p.budgetIncome(b) == income)
        .toList();
    final walletBudgets =
        allBudgets.where((b) => walletId.isEmpty || b.walletId == null || b.walletId == walletId).toList();
    final q = query.trim().toLowerCase();
    final budgets = walletBudgets.where((b) {
      if (q.isEmpty) return true;
      final categoryName = p.category(b.categoryId)?.name ?? '';
      final walletName = b.walletId == null ? 'tất cả ví' : p.findWallet(b.walletId)?.name ?? '';
      return '$categoryName $walletName ${b.amount} ${money(b.amount, b.currency)}'.toLowerCase().contains(q);
    }).toList();
    final overall = p.overallBudgetForPeriod(periodStart, periodEnd, income: income);
    final actual = p.sumBetween(periodStart, DateTime(periodEnd.year, periodEnd.month, periodEnd.day + 1),
        income: income, walletId: walletId.isEmpty ? null : walletId);
    final categoryTarget = allBudgets.fold(0.0, (s, b) => s + b.amount);
    final visibleCategoryTarget = walletBudgets.fold(0.0, (s, b) => s + b.amount);
    final days = periodEnd.difference(periodStart).inDays + 1;
    final today = dateOnly(now);
    final isCurrent = !today.isBefore(periodStart) && !today.isAfter(periodEnd);
    final daysLeft = isCurrent ? periodEnd.difference(today).inDays + 1 : 0;
    final prev = DateTime(month.year, month.month - 1);
    final monthTitle = month.year == now.year && month.month == now.month
        ? 'THÁNG NÀY'
        : 'THÁNG ${month.month.toString().padLeft(2, '0')}/${month.year}';
    final prevHas = p.budgets.any((b) =>
        b.periodStart == prev && b.periodEnd == DateTime(prev.year, prev.month + 1, 0) && b.currency == p.currency);
    final periodTitle = range == null
        ? 'MỤC TIÊU ${income ? 'THU' : 'CHI'} $monthTitle'
        : (income ? 'MỤC TIÊU THU KHOẢNG THỜI GIAN' : 'MỤC TIÊU CHI KHOẢNG THỜI GIAN');
    final hasTarget = overall != null || visibleCategoryTarget > 0;
    final target = overall?.amount ?? visibleCategoryTarget;
    final color = budgetColor(actual, target, income: income);
    return FinancePage(
        title: income ? 'Mục tiêu thu nhập' : 'Mục tiêu chi tiêu',
        child: ListView(padding: const EdgeInsets.all(16), children: [
          const SizedBox(height: 10),
          Panel(
              child: Column(children: [
            if (range == null)
              MonthPicker(value: month, onChanged: (value) => setState(() => month = DateTime(value.year, value.month)))
            else
              Row(children: [
                const Icon(Icons.date_range_outlined),
                const SizedBox(width: 8),
                Expanded(child: Text('${dayLabel(periodStart)} – ${dayLabel(periodEnd)}')),
                TextButton(onPressed: () => setState(() => range = null), child: const Text('Theo tháng')),
              ]),
            Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                    key: const ValueKey('budget-time-filter'),
                    onPressed: pickTimeRange,
                    icon: const Icon(Icons.date_range),
                    label: Text(range == null ? 'Chọn khoảng thời gian' : 'Đổi khoảng thời gian'))),
          ])),
          const SizedBox(height: 12),
          TextField(
              key: const ValueKey('budget-search'),
              controller: search,
              onChanged: (v) => setState(() => query = v),
              decoration: InputDecoration(
                  hintText: 'Tìm danh mục, ví, số tiền…',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: IconButton(
                      tooltip: 'Bộ lọc',
                      onPressed: () => setState(() => showFilters = !showFilters),
                      icon: Badge(
                          isLabelVisible: activeFilters > 0,
                          label: Text('$activeFilters'),
                          child: const Icon(Icons.tune))))),
          const SizedBox(height: 12),
          if (showFilters || activeFilters > 0) ...[
            DropdownButtonFormField<String>(
                key: ValueKey('budget-wallet-filter-$walletId-${p.currency}'),
                initialValue: walletId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Ví'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('Tất cả ví')),
                  for (final w in p.wallets.where((w) => w.currency == p.currency))
                    DropdownMenuItem(value: w.id, child: Text(w.name))
                ],
                onChanged: (v) => setState(() => walletId = v ?? '')),
            if (activeFilters > 0)
              Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                      icon: const Icon(Icons.filter_alt_off_outlined),
                      label: const Text('Xóa bộ lọc'),
                      onPressed: () => setState(() => walletId = ''))),
            const SizedBox(height: 12),
          ],
          Panel(
              color: const Color(0xFFEDE3DA),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(periodTitle, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
                  IconButton(
                      tooltip: 'Sửa mục tiêu',
                      onPressed: () => editOverall(p, overall, categoryTarget),
                      icon: const Icon(Icons.edit_outlined, size: 20)),
                  if (overall != null)
                    IconButton(
                        tooltip: 'Xóa mục tiêu',
                        onPressed: () async {
                          if (await confirmDelete(context, 'Xóa mục tiêu?')) {
                            p.deleteBudget(overall.id);
                          }
                        },
                        icon: const Icon(Icons.delete_outline, size: 20)),
                ]),
                Text(hasTarget ? money(target, p.currency) : 'Chưa đặt',
                    style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                if (overall == null && categoryTarget > 0)
                  const Text('Tổng mục tiêu theo danh mục', style: TextStyle(fontSize: 12)),
                if (hasTarget) ...[
                  LinearProgressIndicator(
                      value: (actual / target).clamp(0, 1),
                      minHeight: 8,
                      color: color,
                      backgroundColor: Colors.white,
                      borderRadius: BorderRadius.circular(8)),
                  const SizedBox(height: 8),
                ],
                Text(
                    '${income ? 'Đã thu' : 'Đã chi'}: ${money(actual, p.currency)}'
                    '${overall == null ? '' : income ? (actual >= target ? ' • đã đạt mục tiêu' : ' • còn thiếu ${money(target - actual, p.currency)}') : (actual > target ? ' • vượt ${money(actual - target, p.currency)}' : ' • còn lại ${money(target - actual, p.currency)}')}',
                    style: TextStyle(color: overall == null ? null : color, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                if (!hasTarget)
                  const Text('Chạm biểu tượng bút chì để đặt mục tiêu cho kỳ này.', style: TextStyle(fontSize: 12))
                else if (!income && isCurrent && target > actual)
                  Text(
                      'Bạn có thể chi trung bình ${money((target - actual) / daysLeft, p.currency)}/ngày trong $daysLeft ngày còn lại.',
                      style: const TextStyle(fontSize: 12))
                else
                  Text('Trung bình mục tiêu: ${money(target / days, p.currency)}/ngày',
                      style: const TextStyle(fontSize: 12)),
                if (overall != null && categoryTarget > target) ...[
                  const SizedBox(height: 8),
                  Row(children: [
                    const Icon(Icons.warning_amber_rounded, size: 18, color: AppColors.accentYellow),
                    const SizedBox(width: 6),
                    Expanded(
                        child: Text(
                            'Tổng mục tiêu các danh mục (${money(categoryTarget, p.currency)}) lớn hơn mục tiêu kỳ này. Hãy cân đối lại.',
                            style: const TextStyle(fontSize: 12))),
                  ]),
                ],
              ])),
          SectionTitle('Theo danh mục', action: 'Thêm mới', onTap: openBudgetEditor),
          const Text('Chạm vào từng danh mục để chỉnh mục tiêu riêng.', style: TextStyle(fontSize: 12)),
          const SizedBox(height: 10),
          for (final b in budgets)
            _BudgetTile(
                key: ValueKey(b.id),
                budget: b,
                periodStart: periodStart,
                periodEnd: periodEnd,
                income: income,
                onEdit: () => openBudgetEditor(budget: b)),
          if (budgets.isEmpty)
            EmptyView(
                title: q.isNotEmpty
                    ? 'Không tìm thấy mục tiêu'
                    : walletId.isNotEmpty
                        ? 'Chưa có mục tiêu cho ví này'
                        : 'Chưa có mục tiêu theo danh mục',
                subtitle: q.isNotEmpty
                    ? 'Thử từ khóa khác hoặc xóa tìm kiếm.'
                    : walletId.isNotEmpty
                        ? 'Thử xóa bộ lọc ví hoặc tạo mục tiêu mới.'
                        : 'Chọn danh mục và ví. Tiến độ tự cập nhật khi bạn ghi giao dịch.',
                icon: q.isNotEmpty ? Icons.search_off : Icons.track_changes,
                action: q.isNotEmpty
                    ? 'Xóa tìm kiếm'
                    : walletId.isNotEmpty
                        ? 'Xóa bộ lọc'
                        : 'Tạo mục tiêu',
                onTap: q.isNotEmpty
                    ? () {
                        search.clear();
                        setState(() => query = '');
                      }
                    : walletId.isNotEmpty
                        ? () => setState(() => walletId = '')
                        : openBudgetEditor),
          if (range == null && budgets.isEmpty && overall == null && prevHas)
            Center(
                child: TextButton.icon(
                    onPressed: () {
                      final n = p.copyBudgets(prev, month);
                      message(context,
                          n == 0 ? 'Không có mục tiêu nào để sao chép.' : 'Đã sao chép $n mục tiêu từ tháng trước.');
                    },
                    icon: const Icon(Icons.copy_all_outlined),
                    label: const Text('Sao chép mục tiêu tháng trước'))),
          const SizedBox(height: 16),
          const Wrap(spacing: 14, runSpacing: 6, children: [
            _Legend(AppColors.onPlan, 'Đúng kế hoạch'),
            _Legend(AppColors.remaining, 'Sắp chạm hạn mức (≥ 80%)'),
            _Legend(AppColors.overPlan, 'Vượt kế hoạch'),
          ]),
        ]));
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.color, this.label);
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        CircleAvatar(radius: 5, backgroundColor: color),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 12)),
      ]);
}

class _BudgetTile extends StatelessWidget {
  const _BudgetTile(
      {super.key,
      required this.budget,
      required this.periodStart,
      required this.periodEnd,
      required this.income,
      required this.onEdit});
  final MoneyBudget budget;
  final DateTime periodStart, periodEnd;
  final bool income;
  final VoidCallback onEdit;
  @override
  Widget build(BuildContext context) {
    final p = context.watch<FinanceProvider>();
    final b = budget;
    final c = p.category(b.categoryId);
    final used = p.used(b);
    final color = budgetColor(used, b.amount, income: income);
    void edit() => onEdit();
    return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: edit,
            child: Panel(
                child: Column(children: [
              Row(children: [
                RoundIcon(c?.icon ?? Icons.category_outlined),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c?.name ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(b.walletId == null ? 'Tất cả ví ${b.currency}' : p.findWallet(b.walletId)?.name ?? '',
                      style: const TextStyle(fontSize: 12))
                ])),
                const SizedBox(width: 8),
                ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .32),
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(money(b.amount, b.currency), style: const TextStyle(fontWeight: FontWeight.w600)))),
                PopupMenuButton<String>(
                    tooltip: 'Tùy chọn',
                    onSelected: (v) async {
                      if (v == 'edit') {
                        edit();
                      } else if (await confirmDelete(context, 'Xóa mục tiêu ${c?.name ?? ''}?') && context.mounted) {
                        p.deleteBudget(b.id);
                      }
                    },
                    itemBuilder: (_) => const [
                          PopupMenuItem(value: 'edit', child: Text('Chỉnh sửa')),
                          PopupMenuItem(value: 'delete', child: Text('Xóa')),
                        ]),
              ]),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                  value: (used / b.amount).clamp(0, 1),
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(8),
                  color: color,
                  backgroundColor: AppColors.backgroundBeige),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                    child: Text('${income ? 'Đã thu' : 'Đã chi'} ${money(used, b.currency)}',
                        style: const TextStyle(fontSize: 12))),
                const SizedBox(width: 8),
                // số lớn hoặc chữ to thì thu nhỏ cho vừa
                ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .45),
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                            income
                                ? (used >= b.amount
                                    ? 'Đã đạt mục tiêu'
                                    : 'Còn thiếu ${money(b.amount - used, b.currency)}')
                                : (used > b.amount
                                    ? 'Vượt ${money(used - b.amount, b.currency)}'
                                    : 'Còn lại ${money(b.amount - used, b.currency)}'),
                            style: TextStyle(fontSize: 12, color: color)))),
              ]),
            ]))));
  }
}

class BudgetEditor extends StatefulWidget {
  const BudgetEditor(
      {super.key,
      required this.month,
      required this.income,
      this.startDate,
      this.endDate,
      this.budget,
      this.initialCategoryId});
  final DateTime month;
  final bool income;
  final DateTime? startDate, endDate;
  final MoneyBudget? budget;
  final String? initialCategoryId;
  @override
  State<BudgetEditor> createState() => _BudgetEditorState();
}

class _BudgetEditorState extends State<BudgetEditor> {
  final form = GlobalKey<FormState>();
  late final amount = TextEditingController(text: formatAmountInput(widget.budget?.amount ?? 0));
  late String? categoryId = widget.budget?.categoryId ?? widget.initialCategoryId;
  late String walletId = widget.budget?.walletId ?? '';
  late final initialPeriodStart =
      widget.budget?.periodStart ?? widget.startDate ?? DateTime(widget.month.year, widget.month.month);
  late final initialPeriodEnd =
      widget.budget?.periodEnd ?? widget.endDate ?? DateTime(widget.month.year, widget.month.month + 1, 0);
  late DateTime month = DateTime(initialPeriodStart.year, initialPeriodStart.month);
  late DateTimeRange? range = _isWholeMonth(initialPeriodStart, initialPeriodEnd)
      ? null
      : DateTimeRange(start: initialPeriodStart, end: initialPeriodEnd);

  DateTime get periodStart => range == null ? DateTime(month.year, month.month) : dateOnly(range!.start);
  DateTime get periodEnd => range == null ? DateTime(month.year, month.month + 1, 0) : dateOnly(range!.end);

  bool _isWholeMonth(DateTime start, DateTime end) =>
      start == DateTime(start.year, start.month) && end == DateTime(start.year, start.month + 1, 0);

  Future<void> pickRange() async {
    final selected = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: DateTime(2100),
        initialDateRange: range ?? DateTimeRange(start: periodStart, end: periodEnd));
    if (selected != null && mounted) setState(() => range = selected);
  }

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<FinanceProvider>();
    final unit = widget.budget?.currency ?? p.currency;
    final used = categoryId == null
        ? 0.0
        : p.sumBetween(periodStart, DateTime(periodEnd.year, periodEnd.month, periodEnd.day + 1),
            income: widget.income, categoryId: categoryId, walletId: walletId.isEmpty ? null : walletId, unit: unit);
    return FinancePage(
        title: widget.budget == null ? 'Tạo mục tiêu' : 'Chỉnh sửa mục tiêu',
        child: Form(
            autovalidateMode: AutovalidateMode.onUserInteraction,
            key: form,
            child: ListView(padding: const EdgeInsets.all(16), children: [
              const SectionTitle('Khoảng thời gian'),
              if (range == null) ...[
                MonthPicker(value: month, onChanged: (v) => setState(() => month = v)),
                Text('${dayLabel(periodStart)} – ${dayLabel(periodEnd)}',
                    textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
                Align(
                    child: TextButton.icon(
                        onPressed: pickRange,
                        icon: const Icon(Icons.date_range),
                        label: const Text('Khoảng thời gian'))),
              ] else
                Row(children: [
                  const Icon(Icons.date_range, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text('${dayLabel(periodStart)} – ${dayLabel(periodEnd)}',
                          style: const TextStyle(fontWeight: FontWeight.w600))),
                  IconButton(
                      tooltip: 'Đổi khoảng thời gian', onPressed: pickRange, icon: const Icon(Icons.edit_calendar)),
                  TextButton(
                      onPressed: () => setState(() {
                            month = DateTime(range!.start.year, range!.start.month);
                            range = null;
                          }),
                      child: const Text('Theo tháng')),
                ]),
              Text('${widget.income ? 'Thu nhập' : 'Chi tiêu'} • $unit'),
              const SizedBox(height: 20),
              DropdownButtonFormField<String>(
                  initialValue: categoryId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Danh mục'),
                  items: [
                    for (final c in p.categories.where((c) => c.income == widget.income))
                      DropdownMenuItem(value: c.id, child: Text(c.name))
                  ],
                  onChanged: (v) => setState(() => categoryId = v),
                  validator: (v) => v == null ? 'Chọn danh mục' : null),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                  initialValue: walletId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Áp dụng cho ví'),
                  items: [
                    DropdownMenuItem(value: '', child: Text('Tất cả ví $unit')),
                    for (final w in p.wallets.where((w) => w.currency == unit))
                      DropdownMenuItem(value: w.id, child: Text(w.name))
                  ],
                  onChanged: (v) => setState(() => walletId = v ?? '')),
              const SizedBox(height: 16),
              TextFormField(
                  controller: amount,
                  inputFormatters: [AmountInputFormatter()],
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: 'Số tiền mục tiêu', suffixText: unit),
                  validator: (v) {
                    final n = parseAmount(v ?? '');
                    return n == null || !n.isFinite || n <= 0 ? 'Nhập số tiền lớn hơn 0' : null;
                  }),
              if (categoryId != null) ...[
                const SizedBox(height: 8),
                Text('${widget.income ? 'Đã thu' : 'Đã chi'} trong kỳ: ${money(used, unit)}',
                    style: const TextStyle(fontSize: 12)),
              ],
              const SizedBox(height: 24),
              FilledButton(
                  onPressed: () {
                    if (!form.currentState!.validate()) return;
                    attempt(context, () {
                      p.saveBudget(MoneyBudget(
                          id: widget.budget?.id ?? p.newId(),
                          categoryId: categoryId!,
                          month: DateTime(periodStart.year, periodStart.month),
                          amount: parseAmount(amount.text)!,
                          startDate: periodStart,
                          endDate: periodEnd,
                          walletId: walletId.isEmpty ? null : walletId,
                          currency: unit,
                          income: widget.income));
                      Navigator.pop(context, DateTimeRange(start: periodStart, end: periodEnd));
                    });
                  },
                  child: const Text('Lưu mục tiêu')),
              if (widget.budget != null)
                TextButton(
                    onPressed: () async {
                      if (await confirmDelete(context, 'Xóa mục tiêu?') && context.mounted) {
                        p.deleteBudget(widget.budget!.id);
                        Navigator.pop(context);
                      }
                    },
                    child: const Text('Xóa mục tiêu')),
            ])));
  }
}
