import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:finance_app/app/app.dart';
import 'package:finance_app/app/main_screen.dart';
import 'package:finance_app/features/ai/presentation/screens/assistant_screen.dart';
import 'package:finance_app/features/ai/presentation/screens/insights_screen.dart';
import 'package:finance_app/features/ai/presentation/screens/receipt_scan_screen.dart';
import 'package:finance_app/features/ai/presentation/screens/smart_search_screen.dart';
import 'package:finance_app/features/ai/presentation/widgets/quick_entry_sheet.dart';
import 'package:finance_app/features/ai/presentation/widgets/reminders_sheet.dart';
import 'package:finance_app/features/auth/presentation/screens/auth_screen.dart';
import 'package:finance_app/features/auth/presentation/screens/email_link_screens.dart';
import 'package:finance_app/features/auth/presentation/screens/forgot_password_screen.dart';
import 'package:finance_app/features/banking/presentation/screens/receive_qr_screen.dart';
import 'package:finance_app/features/banking/presentation/screens/sepay_screen.dart';
import 'package:finance_app/features/budgets/presentation/screens/budgets_screen.dart';
import 'package:finance_app/features/categories/presentation/screens/select_category_screen.dart';
import 'package:finance_app/features/categories/presentation/screens/select_person_screen.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';
import 'package:finance_app/features/ledger/presentation/screens/ledger_screen.dart';
import 'package:finance_app/features/settings/presentation/screens/account_screen.dart';
import 'package:finance_app/features/transactions/presentation/screens/add_transaction_screen.dart';
import 'package:finance_app/features/wallets/presentation/screens/create_wallet_screen.dart';
import 'package:finance_app/features/wallets/presentation/screens/currency_selection_screen.dart';
import 'package:finance_app/features/wallets/presentation/screens/wallet_detail_screen.dart';
import 'package:finance_app/features/wallets/presentation/screens/wallet_icon_screen.dart';
import 'package:finance_app/features/wallets/presentation/screens/wallets_screen.dart';
import 'package:finance_app/features/wallets/presentation/widgets/adjust_balance_sheet.dart';
import 'package:finance_app/features/wallets/presentation/widgets/select_wallet_sheet.dart';

import 'helpers/memory_session_store.dart';

// Mở mọi màn hình trên nhiều cỡ máy và cỡ chữ, báo mọi lỗi tràn hay lỗi dựng giao diện
void main() {
  const sizes = {
    'may nho 320x568': Size(320, 568),
    'may thuong 390x844': Size(390, 844),
    'may lon 430x932': Size(430, 932),
    'tablet 820x1180': Size(820, 1180),
    'xoay ngang 844x390': Size(844, 390),
  };
  const scales = [1.0, 1.3, 2.0];

  // tên dài, số lớn để dễ lộ chỗ chữ bị tràn
  Future<FinanceProvider> seed() async {
    SharedPreferences.setMockInitialValues({});
    final p = FinanceProvider(storage: await SharedPreferences.getInstance(), sessionStore: MemorySessionStore());
    final now = DateTime.now();
    p.preferences(name: 'Nguyễn Thị Phương Thảo Hoàng Anh');
    p.saveWallet(const MoneyWallet(id: 'cash', name: 'Tiền mặt', opening: 2500000));
    p.saveWallet(const MoneyWallet(
        id: 'bank',
        name: 'Tài khoản lương Ngân hàng Ngoại thương Việt Nam',
        opening: 1234567890000,
        bankBin: '970436',
        bankAccount: '0123456789',
        bankHolder: 'NGUYEN THI PHUONG THAO'));
    p.saveWallet(const MoneyWallet(
        id: 'save',
        name: 'Quỹ mua nhà mua xe và đi du lịch châu Âu',
        opening: 3000000,
        savings: true,
        target: 25000000000));
    p.savePerson(const MoneyPerson('an', 'Trần Văn Anh Tuấn Kiệt', 'Bạn bè & Đồng nghiệp cũ ở công ty'));
    for (var i = 0; i < 40; i++) {
      p.saveEntry(MoneyEntry(
          id: 'e$i',
          kind: i % 7 == 0 ? EntryKind.income : EntryKind.expense,
          amount: i % 7 == 0 ? 98765432100 : 45000.0 * (i + 1),
          walletId: i.isEven ? 'cash' : 'bank',
          categoryId: i % 7 == 0 ? 'salary' : (i.isEven ? 'food' : 'house'),
          date: now.subtract(Duration(days: i)),
          note: 'Ăn trưa cùng đồng nghiệp ở nhà hàng hải sản rất xa trung tâm thành phố lần $i'));
    }
    p.saveEntry(MoneyEntry(
        id: 'lend',
        kind: EntryKind.lend,
        amount: 1500000000,
        walletId: 'bank',
        personId: 'an',
        date: now.subtract(const Duration(days: 20)),
        dueDate: now.add(const Duration(days: 3))));
    p.saveEntry(MoneyEntry(
        id: 'borrow',
        kind: EntryKind.borrow,
        amount: 7000000,
        walletId: 'cash',
        personId: 'an',
        date: now.subtract(const Duration(days: 40)),
        dueDate: now.subtract(const Duration(days: 2))));
    p.saveBudget(MoneyBudget(id: 'all', categoryId: null, month: now, amount: 1000000200000));
    p.saveBudget(MoneyBudget(id: 'food', categoryId: 'food', month: now, amount: 200000));
    p.saveBudget(MoneyBudget(id: 'house', categoryId: 'house', month: now, amount: 999999999999));
    await p.flush();
    return p;
  }

  Widget sheet(Widget child) => Scaffold(body: SafeArea(child: SingleChildScrollView(child: child)));

  final pages = <String, Widget Function(FinanceProvider)>{
    'so giao dich': (_) => const LedgerScreen(),
    'ngan sach': (_) => const BudgetsScreen(),
    'tai khoan': (_) => const AccountScreen(),
    'danh sach vi': (_) => const WalletsScreen(),
    'chi tiet vi ngan hang': (_) => const WalletDetailScreen(walletId: 'bank'),
    'chi tiet vi tiet kiem': (_) => const WalletDetailScreen(walletId: 'save'),
    'tao vi': (_) => const CreateWalletScreen(),
    'tao vi tiet kiem': (_) => const CreateWalletScreen(savings: true),
    'chon bieu tuong vi': (_) => const WalletIconScreen(selected: 0),
    'chon tien te': (_) => const CurrencySelectionScreen(selectedCurrency: 'VND'),
    'them chi': (_) => const AddTransactionScreen(),
    'them thu': (_) => const AddTransactionScreen(initialKind: EntryKind.income),
    'chuyen tien': (_) => const AddTransactionScreen(initialKind: EntryKind.transfer),
    'cho vay': (_) => const AddTransactionScreen(initialKind: EntryKind.lend),
    'tra lai': (_) => const AddTransactionScreen(initialKind: EntryKind.interestExpense),
    'sua giao dich': (p) => AddTransactionScreen(entry: p.entries.first),
    'chon danh muc': (_) => const SelectCategoryScreen(),
    'quan ly doi tuong': (_) => const SelectPersonScreen(manage: true),
    'phan tich ai': (_) => const InsightsScreen(),
    'tro ly ai': (_) => const AssistantScreen(),
    'quet hoa don': (_) => const ReceiptScanScreen(),
    'tim kiem ai': (_) => const SmartSearchScreen(),
    'nhan tien qr': (_) => const ReceiveQrScreen(walletId: 'bank', personId: 'an', amount: 1500000000),
    'sepay': (_) => const SepayScreen(),
    'dang nhap': (_) => const AuthScreen(fromSettings: true),
    'quen mat khau': (_) => const ForgotPasswordScreen(),
    'doi mat khau': (_) => const ChangePasswordScreen(),
    'cho xac minh email': (_) => VerificationPendingScreen(
        email: 'nguyen.thi.phuong.thao.rat.dai@congty-rat-dai.com.vn', onBackToLogin: () {}, devLink: null),
    'xac minh email': (_) => const VerifyEmailScreen(token: 'abc'),
    'dat lai mat khau': (_) => const ResetPasswordScreen(token: 'abc'),
    'nhap nhanh': (_) => sheet(const QuickEntrySheet()),
    'nhac nho': (_) => sheet(const RemindersSheet()),
    'chon vi': (_) => sheet(const SelectWalletSheet(selectedWallet: 'bank')),
    'dieu chinh so du': (p) => sheet(AdjustBalanceSheet(wallet: p.wallet('bank'))),
  };

  Future<void> wait(WidgetTester t) async {
    // không dùng pumpAndSettle vì vài màn có vòng xoay chờ mạng
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
  }

  for (final size in sizes.entries) {
    for (final scale in scales) {
      testWidgets('${size.key}, chữ x$scale', (t) async {
        t.view.physicalSize = size.value;
        t.view.devicePixelRatio = 1;
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.view.reset);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        final p = await seed();
        final errors = <String>{};
        var where = 'khởi động';
        final original = FlutterError.onError;
        FlutterError.onError = (d) {
          // ghi kèm dòng code gây lỗi để dễ sửa
          final at = RegExp(r'lib/[\w/]+\.dart:\d+').firstMatch(d.toString())?.group(0) ?? '';
          errors.add('$where: ${d.exceptionAsString().split('\n').first} $at');
        };
        try {
          await t.pumpWidget(FinanceApp(finance: p, returning: true));
          await wait(t);
          for (final tab in ['Sổ giao dịch', 'Trợ lý AI', 'Ngân sách', 'Tài khoản', 'Tổng quan']) {
            where = 'tab $tab';
            await t.tap(find.descendant(of: find.byType(MainScreen), matching: find.text(tab)).last);
            await wait(t);
          }
          for (final tab in ['Sổ nợ', 'Ví', 'Tổng quan']) {
            where = 'tab tổng quan/$tab';
            await t.tap(find.text(tab).first);
            await wait(t);
          }
          final nav = Navigator.of(t.element(find.byType(MainScreen)));
          for (final page in pages.entries) {
            where = 'màn ${page.key}';
            nav.push(MaterialPageRoute<void>(builder: (_) => page.value(p)));
            await wait(t);
            nav.pop();
            await wait(t);
          }
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(seconds: 1));
        } finally {
          FlutterError.onError = original;
        }
        expect(errors, isEmpty, reason: errors.join('\n'));
      });
    }
  }
}
