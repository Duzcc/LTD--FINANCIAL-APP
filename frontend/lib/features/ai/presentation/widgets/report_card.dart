import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'package:finance_app/core/widgets/finance_ui.dart';

const _palette = [
  AppColors.primaryGreen,
  AppColors.accentOrange,
  AppColors.accentYellow,
  AppColors.accentSage,
  AppColors.walletTerracotta,
  AppColors.textGrey,
];
const _axis = TextStyle(fontSize: 10, color: AppColors.textSecondary);
const _small = TextStyle(fontSize: 11, color: AppColors.textSecondary);

// Thẻ báo cáo trong khung chat. Số liệu do máy chủ tính sẵn, ở đây chỉ vẽ.
class ReportCard extends StatelessWidget {
  const ReportCard(this.data, {super.key, required this.currency});
  final Map<String, dynamic> data;
  final String currency;

  static List<double?> _nums(Object? v) => [for (final x in (v as List? ?? const [])) (x as num?)?.toDouble()];
  static List<String> _texts(Object? v) => [for (final x in (v as List? ?? const [])) '$x'];
  static List<Map<String, dynamic>> _maps(Object? v) =>
      [for (final x in (v as List? ?? const [])) (x as Map).cast<String, dynamic>()];

  static Color _color(String name, int i) => switch (name) {
        'Thu' || 'Gợi ý' || 'Tháng này' => AppColors.primaryGreen,
        'Chi' || 'Chi/ngày' => AppColors.accentRed,
        'Dự kiến' => AppColors.accentOrange,
        'Tháng trước' => AppColors.textGrey,
        _ => _palette[i % _palette.length],
      };

  @override
  Widget build(BuildContext context) {
    final chart = (data['chart'] as Map? ?? const {}).cast<String, dynamic>();
    final columns = _texts(data['columns']);
    final rows = [for (final r in (data['rows'] as List? ?? const [])) r as List];
    return Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: AppColors.backgroundLight,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.divider)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${data['title'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 10),
          switch (chart['type']) {
            'pie' => _pie(chart),
            'line' => _line(chart),
            'progress' => _progress(chart),
            _ => _bar(chart),
          },
          if (columns.isNotEmpty)
            SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                    headingRowHeight: 32,
                    dataRowMinHeight: 28,
                    dataRowMaxHeight: 34,
                    horizontalMargin: 0,
                    columnSpacing: 14,
                    headingTextStyle:
                        const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    dataTextStyle: const TextStyle(fontSize: 12, color: AppColors.textPrimary),
                    columns: [
                      for (var i = 0; i < columns.length; i++) DataColumn(label: Text(columns[i]), numeric: i > 0)
                    ],
                    rows: [
                      for (final r in rows)
                        DataRow(cells: [for (final v in r) DataCell(Text(v is num ? money(v, currency) : '$v'))]),
                    ])),
          if (data['note'] != null)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('${data['note']}', style: _small)),
        ]));
  }

  FlTitlesData _titles(List<String> labels, {int step = 1}) => FlTitlesData(
        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        leftTitles: AxisTitles(
            sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 40,
                getTitlesWidget: (v, meta) =>
                    v == meta.max ? const SizedBox.shrink() : Text(compactMoney(v), style: _axis))),
        bottomTitles: AxisTitles(
            sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 22,
                interval: 1,
                getTitlesWidget: (v, meta) {
                  final i = v.toInt();
                  if (v != i || i < 0 || i >= labels.length || i % step != 0) return const SizedBox.shrink();
                  final text = labels[i].length > 8 ? '${labels[i].substring(0, 7)}…' : labels[i];
                  return Padding(padding: const EdgeInsets.only(top: 4), child: Text(text, style: _axis));
                })),
      );

  FlGridData get _grid => FlGridData(
      drawVerticalLine: false, getDrawingHorizontalLine: (_) => const FlLine(color: AppColors.divider, strokeWidth: 1));

  Widget _legend(List<String> names) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(spacing: 12, children: [
        for (final (i, n) in names.indexed)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.square, size: 10, color: _color(n, i)),
            Text(' $n', style: _small),
          ]),
      ]));

  Widget _bar(Map<String, dynamic> c) {
    final labels = _texts(c['labels']);
    final series = _maps(c['series']);
    final values = [for (final s in series) _nums(s['values'])];
    final top = values.expand((v) => v).whereType<double>().fold(0.0, math.max);
    return Column(children: [
      SizedBox(
          height: 160,
          child: BarChart(BarChartData(
            maxY: math.max(top * 1.2, 1),
            alignment: BarChartAlignment.spaceAround,
            borderData: FlBorderData(show: false),
            gridData: _grid,
            barTouchData: BarTouchData(
                touchTooltipData: BarTouchTooltipData(
                    getTooltipItem: (_, __, rod, ___) =>
                        BarTooltipItem(money(rod.toY, currency), const TextStyle(color: Colors.white, fontSize: 11)))),
            titlesData: _titles(labels),
            barGroups: [
              for (var i = 0; i < labels.length; i++)
                BarChartGroupData(x: i, barsSpace: 3, barRods: [
                  for (var j = 0; j < series.length; j++)
                    BarChartRodData(
                        toY: (i < values[j].length ? values[j][i] : null) ?? 0,
                        width: series.length > 1 ? 10 : 18,
                        color: _color('${series[j]['name']}', j),
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(4))),
                ]),
            ],
          ))),
      if (series.length > 1) _legend([for (final s in series) '${s['name']}']),
    ]);
  }

  Widget _line(Map<String, dynamic> c) {
    final labels = _texts(c['labels']);
    final series = _maps(c['series']);
    final values = [for (final s in series) _nums(s['values'])];
    final top = values.expand((v) => v).whereType<double>().fold(0.0, math.max);
    return Column(children: [
      SizedBox(
          height: 170,
          child: LineChart(LineChartData(
            minX: 0,
            maxX: math.max(labels.length - 1, 1).toDouble(),
            minY: 0,
            maxY: math.max(top * 1.15, 1),
            borderData: FlBorderData(show: false),
            gridData: _grid,
            lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                    getTooltipItems: (spots) => [
                          for (final s in spots)
                            LineTooltipItem(money(s.y, currency), const TextStyle(color: Colors.white, fontSize: 11))
                        ])),
            titlesData: _titles(labels, step: 7),
            lineBarsData: [
              for (var j = 0; j < series.length; j++)
                LineChartBarData(
                    spots: [
                      for (var i = 0; i < values[j].length; i++)
                        if (values[j][i] != null) FlSpot(i.toDouble(), values[j][i]!)
                    ],
                    color: _color('${series[j]['name']}', j),
                    barWidth: series[j]['dashed'] == true ? 2 : 3,
                    dashArray: series[j]['dashed'] == true ? const [5, 4] : null,
                    dotData: const FlDotData(show: false)),
            ],
          ))),
      _legend([for (final s in series) '${s['name']}']),
    ]);
  }

  Widget _pie(Map<String, dynamic> c) {
    final labels = _texts(c['labels']);
    final values = [for (final v in _nums(c['values'])) v ?? 0];
    final total = values.fold(0.0, (s, v) => s + v);
    return Row(children: [
      SizedBox.square(
          dimension: 120,
          child: PieChart(PieChartData(sectionsSpace: 2, centerSpaceRadius: 30, sections: [
            for (var i = 0; i < values.length; i++)
              PieChartSectionData(value: values[i], color: _palette[i % _palette.length], radius: 26, title: ''),
          ]))),
      const SizedBox(width: 12),
      Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < labels.length; i++)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Icon(Icons.circle, size: 10, color: _palette[i % _palette.length]),
                const SizedBox(width: 6),
                Expanded(child: Text(labels[i], style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis)),
                Text('${total == 0 ? 0 : (values[i] / total * 100).round()}%',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              ])),
      ])),
    ]);
  }

  Widget _progress(Map<String, dynamic> c) => Column(children: [
        for (final it in _maps(c['items']))
          Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                      child: Text('${it['label']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                  Text('${money(it['used'] as num, currency)} / ${money(it['limit'] as num, currency)}', style: _small),
                ]),
                const SizedBox(height: 4),
                ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                        value: (it['limit'] as num) > 0
                            ? ((it['used'] as num) / (it['limit'] as num)).clamp(0, 1).toDouble()
                            : 0,
                        minHeight: 8,
                        color: budgetColor((it['used'] as num).toDouble(), (it['limit'] as num).toDouble()),
                        backgroundColor: AppColors.divider)),
              ])),
      ]);
}
