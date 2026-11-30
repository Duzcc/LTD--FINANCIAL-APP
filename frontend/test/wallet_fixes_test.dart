import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:finance_app/core/theme/app_theme.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';
import 'package:finance_app/features/transactions/presentation/screens/add_transaction_screen.dart';
import 'package:finance_app/features/wallets/presentation/screens/create_wallet_screen.dart';
import 'package:finance_app/features/wallets/presentation/screens/wallet_detail_screen.dart';
import 'package:finance_app/features/wallets/presentation/screens/wallets_screen.dart';
import 'package:finance_app/features/wallets/presentation/widgets/adjust_balance_sheet.dart';
import 'package:finance_app/features/home/presentation/screens/home_screen.dart';
import 'package:finance_app/core/widgets/finance_ui.dart';

void main() {
  late FinanceProvider p;
  setUp(() => p = FinanceProvider()..saveWallet(const MoneyWallet(id: 'w', name: 'Ví A', opening: 100000)));
  tearDown(() => p.dispose());

  Future<void> pump(WidgetTester t, Widget home) async {
    await t
        .pumpWidget(ChangeNotifierProvider.value(value: p, child: MaterialApp(theme: AppTheme.lightTheme, home: home)));
    await t.pumpAndSettle();
  }

  testWidgets('Ví tiết kiệm: không báo lỗi sớm, chỉ bắt buộc mục tiêu, ngày kết thúc và số tiền ban đầu tùy chọn',
      (t) async {
    await pump(t, const CreateWalletScreen(savings: true));
    expect(find.byKey(const ValueKey('wallet-notify')), findsNothing);
    expect(find.text('Bật thông báo'), findsNothing);

    await t.enterText(find.widgetWithText(TextFormField, 'Tên ví'), 'Heo đất');
    await t.pumpAndSettle();
    // Chưa bấm lưu thì không được hiện lỗi đỏ ở các ô chưa nhập
    expect(find.text('Nhập mục tiêu lớn hơn 0'), findsNothing);

    await t.tap(find.text('Lưu ví'));
    await t.pumpAndSettle();
    expect(find.text('Vui lòng nhập thông tin này'), findsNothing);
    expect(find.text('Nhập mục tiêu lớn hơn 0'), findsOneWidget);

    await t.enterText(find.widgetWithText(TextFormField, 'Mục tiêu tiết kiệm'), '1000000');
    await t.tap(find.text('Lưu ví'));
    await t.pumpAndSettle();
    final saved = p.wallets.where((w) => w.name == 'Heo đất').single;
    expect(saved.opening, 0);
    expect(saved.target, 1000000);
    expect(saved.startDate, isNotNull);
    expect(saved.deadline, isNull);
  });

  testWidgets('Chi tiết ví không còn biểu đồ số dư cuối mỗi tháng', (t) async {
    await pump(t, const WalletDetailScreen(walletId: 'w'));
    expect(find.text('Số dư cuối mỗi tháng'), findsNothing);
  });

  testWidgets('Bỏ qua ví tiết kiệm đồng bộ tổng ở Ví của tôi và Tổng quan', (t) async {
    p.saveWallet(const MoneyWallet(id: 'savings', name: 'Heo đất', opening: 200000, savings: true));
    await pump(t, const WalletList());
    expect(find.text(money(300000)), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('exclude-savings-from-total')));
    await t.pumpAndSettle();
    expect(p.excludeSavingsFromTotal, isTrue);
    expect(
      find.descendant(
        of: find.byType(Panel).first,
        matching: find.text(money(100000)),
      ),
      findsOneWidget,
    );
    expect(p.totalBalance('VND', spendableOnly: false), 300000);

    await pump(t, const HomeScreen());
    expect(find.text(money(100000)), findsOneWidget);
  });

  testWidgets('Điều chỉnh số dư không cho chọn danh mục, ghi thành khoản điều chỉnh', (t) async {
    await pump(t, Scaffold(body: AdjustBalanceSheet(wallet: p.wallet('w'))));
    await t.enterText(find.byKey(const ValueKey('adjust-actual')), '150000');
    await t.pumpAndSettle();
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(find.text('Danh mục'), findsNothing);
    await t.tap(find.text('Lưu điều chỉnh'));
    await t.pumpAndSettle();
    expect(p.balance('w'), 150000);
    expect((p.entries.single.adjustment, p.entries.single.categoryId), (true, null));

    // Sửa lại khoản điều chỉnh: không hiện chọn danh mục, lưu xong vẫn là khoản điều chỉnh.
    await t.pumpWidget(const SizedBox.shrink()); // màn điều chỉnh đã tự pop trang gốc khi lưu
    await pump(t, AddTransactionScreen(entry: p.entries.single));
    expect(find.textContaining('Danh mục'), findsNothing);
    await t.tap(find.text('Lưu giao dịch'));
    await t.pumpAndSettle();
    expect((p.entries.single.adjustment, p.entries.single.categoryId), (true, null));
  });

  testWidgets('Chuyển tiền không có ô chọn đối tượng', (t) async {
    await pump(t, const AddTransactionScreen(initialKind: EntryKind.transfer, initialPersonId: 'x'));
    expect(find.text('Đối tượng'), findsNothing);
    expect(find.text('Chọn người hoặc cửa hàng'), findsNothing);
  });
}
