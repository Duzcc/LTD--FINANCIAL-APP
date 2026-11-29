import 'package:flutter_test/flutter_test.dart';

import 'package:finance_app/features/ai/data/datasources/text_recognizer.dart';
import 'package:finance_app/features/ai/domain/services/receipt_parser.dart';

// vị trí các ô chữ Apple Vision trả về khi đọc ảnh phiếu thanh toán chụp xéo trên iPhone
const boxes = [
  OcrLine("Lý Thường Kiệt - TP. Đà Năng", 124.0, 118.0, 272.0, 22.0, angle: -0.0000),
  OcrLine("PHIẾU THÀNH TOÁN", 104.0, 138.0, 286.0, 30.0, angle: -0.0000),
  OcrLine("Bàn sô: 10", 57.8, 175.0, 104.4, 21.9, angle: -0.0186),
  OcrLine("Tên nhân viên:", 58.0, 200.0, 130.0, 18.0, angle: -0.0000),
  OcrLine("Khu vực Trong Nhà", 224.0, 180.0, 160.0, 20.0, angle: -0.0000),
  OcrLine("Giờ vào: 11.02.16 20:31", 58.0, 220.0, 206.0, 20.0, angle: -0.0000),
  OcrLine("Giờ ra: 11.02.16 22:33", 262.0, 218.0, 200.0, 18.0, angle: -0.0000),
  OcrLine("Món", 52.0, 245.9, 38.1, 16.2, angle: 0.0044),
  OcrLine("SL", 258.0, 244.0, 20.0, 16.0, angle: -0.0000),
  OcrLine("Đ Già", 330.0, 242.0, 44.0, 16.0, angle: -0.0000),
  OcrLine("T. Tiên", 416.0, 241.9, 54.0, 16.1, angle: 0.0028),
  OcrLine("TRA GUNG", 52.0, 279.9, 94.0, 18.2, angle: 0.0025),
  OcrLine("3", 258.0, 278.0, 12.0, 16.0, angle: -0.0000),
  OcrLine("90.000", 330.0, 275.9, 52.1, 18.2, angle: -0.0046),
  OcrLine("270.000", 406.0, 273.9, 62.1, 20.2, angle: -0.0034),
  OcrLine("NƯỚC CAM", 50.0, 315.9, 106.0, 20.3, angle: 0.0025),
  OcrLine("3", 258.0, 316.0, 12.0, 14.0, angle: -0.0000),
  OcrLine("110.000", 332.0, 313.9, 62.1, 18.3, angle: 0.0041),
  OcrLine("330.000", 408.0, 312.0, 62.0, 18.0, angle: -0.0000),
  OcrLine("NƯỚC CHANH", 50.0, 350.0, 130.0, 22.0, angle: -0.0000),
  OcrLine("1", 260.0, 350.0, 10.0, 16.0, angle: -0.0000),
  OcrLine("90.000", 332.0, 348.0, 54.0, 18.0, angle: -0.0000),
  OcrLine("90.000", 418.0, 346.0, 54.0, 18.0, angle: -0.0000),
  OcrLine("Ga phe Sua SG", 50.0, 385.8, 124.1, 24.3, angle: -0.0026),
  OcrLine("86.000", 334.0, 382.0, 54.0, 20.0, angle: -0.0000),
  OcrLine("86.000", 419.8, 377.3, 56.4, 19.3, angle: -0.0239),
  OcrLine("RUOU VANG", 49.9, 425.6, 110.2, 22.8, angle: -0.0073),
  OcrLine("2", 262.0, 422.0, 10.0, 18.0, angle: -0.0000),
  OcrLine("450.000", 335.9, 417.8, 64.1, 20.3, angle: -0.0054),
  OcrLine("900.000", 413.9, 413.7, 68.2, 20.7, angle: 0.0096),
  OcrLine("HEINEKEN", 48.0, 465.8, 98.1, 20.3, angle: 0.0035),
  OcrLine("18", 260.0, 460.0, 22.0, 18.0, angle: -0.0000),
  OcrLine("90.000 1.620.000", 335.3, 451.0, 147.4, 25.4, angle: -0.0400),
  OcrLine("KHAN LANH", 48.0, 502.0, 106.0, 22.0, angle: -0.0000),
  OcrLine("10", 262.0, 498.0, 20.0, 16.0, angle: -0.0000),
  OcrLine("5000", 338.0, 494.0, 42.0, 18.0, angle: -0.0000),
  OcrLine("50.000", 430.0, 490.0, 56.0, 20.0, angle: -0.0000),
  OcrLine("BÒ KHO", 45.9, 537.7, 74.2, 24.7, angle: 0.0092),
  OcrLine("1", 264.0, 534.0, 10.0, 18.0, angle: -0.0000),
  OcrLine("50.000", 339.9, 529.8, 56.1, 20.4, angle: 0.0064),
  OcrLine("50.000", 432.0, 524.0, 60.0, 24.0, angle: -0.0000),
  OcrLine("hoa", 40.0, 586.0, 36.0, 18.0, angle: -0.0000),
  OcrLine("50", 262.0, 576.0, 22.0, 20.0, angle: -0.0000),
  OcrLine("10.000", 342.0, 570.0, 60.0, 26.0, angle: -0.0000),
  OcrLine("500.000", 425.9, 565.6, 70.3, 24.8, angle: -0.0119),
  OcrLine("1", 266.0, 620.0, 8.0, 14.0, angle: -0.0000),
  OcrLine("80.000", 344.0, 614.0, 58.0, 20.0, angle: -0.0000),
  OcrLine("80.000", 438.0, 610.0, 58.0, 22.0, angle: -0.0000),
  OcrLine("MỰC", 40.0, 624.0, 52.0, 24.0, angle: -0.0000),
  OcrLine("Tổng cộng:", 40.0, 672.0, 144.0, 28.0, angle: -0.0000),
  OcrLine("Thanh toán:", 37.7, 719.7, 160.5, 25.8, angle: -0.0000),
  OcrLine("huic", 94.0, 766.0, 36.0, 16.0, angle: -0.0000),
  OcrLine("3.976.000", 370.7, 655.8, 130.5, 33.8, angle: -0.0624),
  OcrLine("3.976.000", 374.0, 702.0, 130.0, 30.0, angle: -0.0000),
  OcrLine("ột ngày", 270.0, 752.0, 78.0, 14.0, angle: -0.0000),
];

void main() {
  test('Ảnh chụp xéo vẫn ghép tên món với đúng số tiền cùng dòng', () {
    final text = groupRows(boxes).join('\n');
    expect(text, contains('hoa  50  10.000  500.000'));
    expect(text, contains('MỰC  1  80.000  80.000'));
    final r = parseReceipt(text);
    expect(r.items, hasLength(10));
    expect(r.items.fold(0.0, (s, i) => s + i.amount), 3976000);
    expect(r.total, 3976000);
  });
}
