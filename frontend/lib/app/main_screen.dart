import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';
import 'package:finance_app/core/widgets/finance_ui.dart';
import 'package:finance_app/features/home/presentation/screens/home_screen.dart';
import 'package:finance_app/features/ledger/presentation/screens/ledger_screen.dart';
import 'package:finance_app/features/transactions/presentation/screens/add_transaction_screen.dart';
import 'package:finance_app/features/budgets/presentation/screens/budgets_screen.dart';
import 'package:finance_app/features/ai/presentation/screens/assistant_screen.dart';
import 'package:finance_app/features/settings/presentation/screens/account_screen.dart';
import 'package:finance_app/app/app_drawer.dart';
import 'package:finance_app/app/main_bottom_nav.dart';
import 'package:finance_app/app/ai_bubble.dart';
import 'package:finance_app/core/services/notification_service.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});
  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int index = 0;

  // Trợ lý AI mở từ bong bóng nổi, để thanh dưới còn 4 mục cân hai bên nút thêm
  void openAssistant() => openPage(context, const AssistantScreen());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ask = NotificationService.instance.pending;
      NotificationService.instance.pending = null;
      if (ask != null && mounted) openPage(context, AssistantScreen(ask: ask));
    });
  }

  @override
  Widget build(BuildContext context) {
    final storageError = context.select<FinanceProvider, String?>((p) => p.storageError);
    return Scaffold(
        drawer: AppDrawer(
            selected: index,
            onSelect: (i) {
              Navigator.pop(context);
              if (i == 3) {
                openAssistant();
              } else {
                setState(() => index = i);
              }
            }),
        body: Stack(children: [
          Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: Column(children: [
                    if (storageError != null)
                      SafeArea(
                          bottom: false,
                          child: MaterialBanner(content: Text(storageError), actions: [
                            TextButton(
                                onPressed: context.read<FinanceProvider>().retrySave, child: const Text('Thử lưu lại'))
                          ])),
                    Expanded(
                        child: IndexedStack(index: index, children: const [
                      HomeScreen(),
                      LedgerScreen(),
                      SizedBox.shrink(),
                      SizedBox.shrink(),
                      BudgetsScreen(),
                      AccountScreen()
                    ])),
                  ]))),
          Positioned.fill(child: AiBubble(onTap: openAssistant)),
        ]),
        bottomNavigationBar: MainBottomNav(
            currentIndex: index,
            onTap: (i) {
              if (i == 2) {
                openPage(context, const AddTransactionScreen());
              } else {
                setState(() => index = i);
              }
            }));
  }
}
