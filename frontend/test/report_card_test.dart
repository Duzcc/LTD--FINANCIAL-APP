import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_chart/fl_chart.dart';

import 'package:finance_app/features/ai/presentation/widgets/report_card.dart';

Widget host(Map<String, dynamic> data) => MaterialApp(
    home: Scaffold(body: SingleChildScrollView(child: SizedBox(width: 340, child: ReportCard(data, currency: 'VND')))));

void main() {
  testWidgets('vẽ đủ các loại biểu đồ mà không tràn', (tester) async {
    final cases = <Map<String, dynamic>>[
      {
        'title': 'Thu chi 3 tháng',
        'chart': {
          'type': 'bar',
          'labels': ['T8', 'T9', 'T10'],
          'series': [
            {
              'name': 'Thu',
              'values': [18000000, 18000000, 18000000]
            },
            {
              'name': 'Chi',
              'values': [7642000, 7956000, 6702000]
            },
          ],
        },
        'columns': ['Danh mục', 'T8', 'T9', 'T10', 'T9 so T8'],
        'rows': [
          ['Ăn uống', 1646000, 1565000, 1016000, '-5%'],
        ],
        'note': 'T10 tính đến 20/10',
      },
      {
        'title': 'Cơ cấu chi',
        'chart': {
          'type': 'pie',
          'labels': ['Nhà cửa', 'Ăn uống', 'Một danh mục có tên rất dài'],
          'values': [5000000, 1016000, 476000],
        },
      },
      {
        'title': 'Chi tiêu cộng dồn',
        'chart': {
          'type': 'line',
          'labels': [for (var d = 1; d <= 31; d++) '$d'],
          'series': [
            {
              'name': 'Tháng này',
              'values': [for (var d = 1; d <= 31; d++) d <= 20 ? d * 300000 : null]
            },
            {
              'name': 'Dự kiến',
              'values': [for (var d = 1; d <= 31; d++) d >= 20 ? d * 300000 : null],
              'dashed': true
            },
          ],
        },
      },
      {
        'title': 'Ngân sách',
        'chart': {
          'type': 'progress',
          'items': [
            {'label': 'Ăn uống', 'used': 2100000, 'limit': 2000000},
            {'label': 'Tổng', 'used': 3000000, 'limit': 8000000},
          ],
        },
      },
    ];
    for (final data in cases) {
      await tester.pumpWidget(host(data));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: data['title'] as String);
      expect(find.text(data['title'] as String), findsOneWidget);
    }
    await tester.pumpWidget(host(cases[1]));
    expect(find.byType(PieChart), findsOneWidget);
    expect(find.text('77%'), findsOneWidget);
    await tester.pumpWidget(host(cases[3]));
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
  });
}
