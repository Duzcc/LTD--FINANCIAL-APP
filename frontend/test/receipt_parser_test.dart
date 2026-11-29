import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/features/ai/data/datasources/text_recognizer.dart';
import 'package:finance_app/features/ai/domain/services/receipt_parser.dart';
import 'package:finance_app/features/finance/domain/entities/entry_kind.dart';

const sample = '''CỬA HÀNG TIỆN LỢI CIRCLE K
Địa chỉ: 12 Lê Lợi, Q1
HÓA ĐƠN BÁN HÀNG
Ngày: 18/10/2026 19:32
Nước suối Lavie 2 x 6.000 12.000
Bánh mì sandwich 25.000
Mì ly Hảo Hảo 9.000
Tạm tính 46.000
Giảm giá 0
TỔNG CỘNG 46.000
Tiền khách đưa 100.000
Tiền thối lại 54.000''';

void main() {
  _garbledReceipts();
  _currencyMisread();
  test('Phân loại hóa đơn thu hay chi', () {
    expect(parseReceipt(sample).kind, EntryKind.expense);
    expect(parseReceipt('SHOPEE\nHoàn tiền đơn hàng\nSố tiền 250.000').kind, EntryKind.income);
    expect(parseReceipt('Bạn đã nhận 500.000đ từ NGUYEN VAN A').kind, EntryKind.income);
    expect(parseReceipt('PHIẾU LƯƠNG THÁNG 10\nThực lĩnh 12.000.000').kind, EntryKind.income);
  });

  test('Đọc hóa đơn chuẩn: tổng, ngày, cửa hàng, dòng hàng, kiểm tra chéo', () {
    final r = parseReceipt(sample);
    expect(r.total, 46000);
    expect(r.merchant, contains('CIRCLE K'));
    expect(r.date, DateTime(2026, 10, 18, 19, 32));
    expect(r.items.map((i) => i.amount), [12000, 25000, 9000]);
    expect(r.confidence, greaterThanOrEqualTo(0.8));
    expect(r.checks, contains('tiền khách đưa − tiền thừa'));
  });

  test('Sửa lỗi OCR trong số', () {
    expect(cleanOcrNumbers('TONG: 46. 000'), 'TONG: 46.000');
    expect(cleanOcrNumbers('Tong 1O5.OOO'), 'Tong 105.000');
    expect(cleanOcrNumbers('tổng 46 000đ'), 'tổng 46.000đ');
    expect(cleanOcrNumbers('BOSS 2024'), 'BOSS 2024');
  });

  test('Bỏ phiếu sửa tổng đọc nhầm (454.999 → 454.000)', () {
    final r = parseReceipt('HIGHLANDS COFFEE\nTổng tiền hàng: 454.900đ\nTổng cộng: 454.999đ\n'
        'Tiền khách đưa: 500.000\nTiền thừa: 46.000');
    expect(r.total, 454000);
    expect(r.checks.length, greaterThanOrEqualTo(2));
  });

  test('Không có dòng TỔNG: dùng tiền khách đưa − tiền thừa', () {
    expect(parseReceipt('QUÁN A\nCơm gà 45.000\nTrà đá 5.000\nKhách đưa 100.000\nTiền thừa 50.000').total, 50000);
  });

  test('Từ khóa sai chính tả và số nằm ở dòng sau', () {
    expect(parseReceipt('CIRCLE K\nT0NG C0NG\n46.000\nTien thira: 4.000\nTien khach dua 50.000').total, 46000);
  });

  test('Ngày dạng chữ và ISO', () {
    expect(parseReceipt('A\nNgày 18 tháng 10 năm 2026\nTổng 10.000').date?.day, 18);
    expect(parseReceipt('A\n2026-10-05 08:30\nTổng 10.000').date, DateTime(2026, 10, 5, 8, 30));
  });

  test('Dựng dòng từ khối OCR của ảnh nghiêng', () {
    const a = -0.05;
    final rows = groupRows(const [
      OcrLine('Cảm ơn quý khách! Hẹn gặp lại', 40, 20, 520, 24, angle: a),
      OcrLine('Tổng cộng:', 10, 130, 120, 20, angle: 0),
      OcrLine('154.000', 500, 106, 90, 20, angle: 0),
      OcrLine('Tiền thừa:', 10, 160, 120, 20, angle: 0),
      OcrLine('46.000', 500, 136, 80, 20, angle: 0),
    ]);
    expect(rows, ['Cảm ơn quý khách! Hẹn gặp lại', 'Tổng cộng:  154.000', 'Tiền thừa:  46.000']);
  });
}

void _garbledReceipts() {
  test('Ảnh mờ: đối chiếu nhiều nguồn để sửa tổng tiền đọc sai', () {
    const text = '''BÁCH HÓA XANH
Ngày bán: 28/09/2026 23:17
Tên hàng SL Đ.Giá T.Tiên
Sữa chua Vinamilk
2 x 159.000 318,000
Đậu hũ 1 29.000 29,000
Cà chua 3 15.000 45 ,000
Hành lá 2 159.000 318,000
Cá basa phi lê 1 25.000 25,000
Tôäg tiêh hàng: 735.008 VND
Giam gia: 5.000 VND
KHACH PHAI TRA: 730.600 VND
Tiên khách đưa: 1.006.000 VND
Tiéh thừa: 270.000 VND''';
    final r = parseReceipt(text);
    expect(r.total, 730000);
    expect(r.items, hasLength(5));
    expect(r.checks.length, greaterThanOrEqualTo(2));
  });

  test('Chỉ một dòng tổng, không có gì đối chiếu thì để người dùng xem lại', () {
    final r = parseReceipt('QUÁN CƠM\nCơm sườn 45.000\nTỔNG CỘNG 45.000');
    expect(r.total, 45000);
    expect(r.confidence, lessThan(0.8));
  });
}

void _currencyMisread() {
  test('Chữ đ cuối số bị đọc thành chữ số', () {
    expect(cleanOcrNumbers('Tổng thanh toán  318.0006'), 'Tổng thanh toán  318.000');
    expect(cleanOcrNumbers('SĐT 0898396784'), 'SĐT 0898396784');
  });
}
