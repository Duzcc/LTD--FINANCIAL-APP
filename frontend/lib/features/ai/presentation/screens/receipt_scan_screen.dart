import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import 'package:finance_app/core/network/api_client.dart';
import 'package:finance_app/core/widgets/finance_ui.dart';
import 'package:finance_app/core/widgets/photo_picker.dart';
import 'package:finance_app/features/finance/presentation/providers/finance_provider.dart';
import 'package:finance_app/features/ai/domain/entities/ai_models.dart';
import 'package:finance_app/features/ai/data/repositories/ai_repository.dart';
import 'package:finance_app/features/ai/presentation/widgets/receipt_review_card.dart';

class ReceiptScanScreen extends StatefulWidget {
  const ReceiptScanScreen({super.key, this.repository});

  final AiRepository? repository;
  @override
  State<ReceiptScanScreen> createState() => _ReceiptScanScreenState();
}

class _ReceiptScanScreenState extends State<ReceiptScanScreen> with BusyState {
  final pasted = TextEditingController();
  String? imagePath;
  ReceiptResult? result;
  bool showPaste = false, showText = false;

  AiRepository get repo => widget.repository ?? AiRepository(context.read<FinanceProvider>());

  @override
  void dispose() {
    pasted.dispose();
    super.dispose();
  }

  Future<void> _run(Future<ReceiptResult> Function() task) async {
    setState(() => result = null);
    ReceiptResult? read;
    final failure = await runBusy(() async => read = await task());
    if (!mounted) return;
    final r = read;
    if (r == null) {
      setState(() {
        if (failure is ApiException && failure.code == 'AI_NOT_SUPPORTED') {
          error = 'Chưa đọc được ảnh hóa đơn. Bạn có thể dán nội dung hóa đơn bên dưới.';
        }
        showPaste = true;
      });
      return;
    }
    setState(() {
      result = r;
      if (r.total == null) error = 'Không tìm thấy tổng tiền — hãy nhập tay hoặc chụp lại rõ hơn.';
    });
  }

  Future<void> pick(ImageSource source) async {
    final path = await choosePhoto(context, source);
    if (path == null || !mounted) return;
    setState(() => imagePath = path);
    await _run(() => repo.readReceipt(path));
  }

  Future<void> analyzeText() async {
    final r = repo;
    final text = pasted.text;
    await _run(() async {
      final remote = r.remoteAvailable ? await r.receiptFromText(text).orNullOnApiError() : null;
      return remote?.withSource('Trợ lý AI', text: text) ?? r.parseLocally(text);
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = result;
    return FinancePage(
        title: 'Quét hóa đơn',
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Panel(
              color: AppColors.primaryGreenSurface,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Chụp thẳng, đủ sáng, thấy rõ dòng TỔNG CỘNG.',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                const Text('Chữ được nhận dạng ngay trên điện thoại; ảnh được đính kèm vào giao dịch.',
                    style: TextStyle(fontSize: 12)),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                      child: FilledButton.icon(
                          onPressed: busy ? null : () => pick(ImageSource.camera),
                          icon: const Icon(Icons.photo_camera_outlined),
                          label: const Text('Chụp ảnh'))),
                  const SizedBox(width: 10),
                  Expanded(
                      child: OutlinedButton.icon(
                          onPressed: busy ? null : () => pick(ImageSource.gallery),
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('Chọn ảnh'))),
                ]),
                TextButton(
                    onPressed: () => setState(() => showPaste = !showPaste),
                    child: const Text('Hoặc dán nội dung hóa đơn')),
              ])),
          if (showPaste) ...[
            const SizedBox(height: 12),
            TextField(
                key: const ValueKey('receipt-text'),
                controller: pasted,
                minLines: 4,
                maxLines: 10,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(hintText: 'Dán văn bản hóa đơn')),
            const SizedBox(height: 8),
            FilledButton.tonal(
                onPressed: busy || pasted.text.trim().isEmpty ? null : analyzeText,
                child: const Text('Phân tích văn bản')),
          ],
          if (imagePath != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.file(File(imagePath!),
                    height: 220,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    cacheWidth: (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round(),
                    errorBuilder: (_, __, ___) => const SizedBox.shrink())),
          ],
          if (busy)
            const Padding(
                padding: EdgeInsets.all(16),
                child: Column(children: [
                  LinearProgressIndicator(),
                  SizedBox(height: 8),
                  Text('Đang đọc hóa đơn…', style: TextStyle(fontSize: 12)),
                ])),
          if (error != null)
            Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(error!, style: const TextStyle(color: AppColors.accentRed))),
          if (r != null) ...[
            const SectionTitle('Kết quả'),
            // cùng thẻ xác nhận với khung chat: tách theo danh mục, chọn ví, ghi đúng thu hay chi
            ReceiptReviewCard(
                key: ObjectKey(r),
                receipt: r,
                imagePath: imagePath,
                onSaved: (entries) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(entries.length > 1
                          ? 'Đã ghi ${entries.length} giao dịch từ hóa đơn.'
                          : 'Đã ghi giao dịch từ hóa đơn.')));
                  Navigator.pop(context, true);
                }),
            if (r.checks.isNotEmpty)
              Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Tổng tiền khớp với: ${r.checks.join(', ')}',
                      style: const TextStyle(fontSize: 11, color: AppColors.textSecondary))),
            if (r.rawText.isNotEmpty)
              TextButton(
                  onPressed: () => setState(() => showText = !showText),
                  child: Text(showText ? 'Ẩn văn bản nhận dạng' : 'Xem văn bản nhận dạng')),
            if (showText)
              Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  color: AppColors.backgroundBeige,
                  child: Text(r.rawText, style: const TextStyle(fontFamily: 'monospace', fontSize: 11))),
          ],
        ]));
  }
}
