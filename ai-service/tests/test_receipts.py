import io
import random

import pytest

from app.services.receipt import (
    OcrBox,
    available_engines,
    clean_ocr_numbers,
    from_llm_json,
    group_rows,
    ocr_image,
    parse_receipt_text,
)
from ml.data.receipts import make_receipt


def test_clean_ocr_numbers():
    assert clean_ocr_numbers("TONG: 46. 000") == "TONG: 46.000"
    assert clean_ocr_numbers("Tong 1O5.OOO") == "Tong 105.000"
    assert clean_ocr_numbers("tổng 46 000đ") == "tổng 46.000đ"


def test_group_rows_with_skew():
    boxes = [
        OcrBox("Tổng cộng:", 10, 100, 120, 20, angle=0.05),
        OcrBox("154.000", 500, 124, 90, 20, angle=0.05),
        OcrBox("Tiền thừa:", 10, 130, 120, 20, angle=0.05),
        OcrBox("46.000", 500, 154, 80, 20, angle=0.05),
    ]
    assert group_rows(boxes) == ["Tổng cộng:  154.000", "Tiền thừa:  46.000"]


def test_vote_repairs_misread_total():
    text = "HIGHLANDS COFFEE\nTổng tiền hàng: 454.900đ\nTổng cộng: 454.999đ\nTiền khách đưa: 500.000\nTiền thừa: 46.000"
    r = parse_receipt_text(text)
    assert r.total == 454_000 and len(r.checks) >= 2


def test_cash_minus_change_without_total_keyword():
    r = parse_receipt_text("QUÁN A\nCơm gà 45.000\nTrà đá 5.000\nKhách đưa 100.000\nTiền thừa 50.000")
    assert r.total == 50_000


def test_fuzzy_keywords_and_label_value_on_next_line():
    r = parse_receipt_text("CIRCLE K\nT0NG C0NG\n46.000\nTien thira: 4.000\nTien khach dua 50.000")
    assert r.total == 46_000


def test_dates():
    assert parse_receipt_text("A\nNgày 18 tháng 10 năm 2026\nTổng 10.000").date.day == 18
    d = parse_receipt_text("A\n2026-10-05 08:30\nTổng 10.000").date
    assert (d.month, d.day, d.hour) == (10, 5, 8)


@pytest.mark.skipif(not available_engines(), reason="máy không có engine OCR")
def test_end_to_end_ocr_on_synthetic_receipts():
    rnd = random.Random(11)
    correct = 0
    for i in range(6):
        img, label, _ = make_receipt(rnd, i)
        buf = io.BytesIO()
        img.save(buf, "JPEG", quality=90)
        text, _engine = ocr_image(buf.getvalue())
        correct += parse_receipt_text(text).total == label.total
    assert correct >= 5


def test_items_keep_quantity_unit_price_and_time():
    from tests.test_analytics import RECEIPT

    r = parse_receipt_text(RECEIPT)
    water = r.items[0]
    assert (water.quantity, water.unit_price, water.amount) == (2, 6_000, 12_000)
    assert r.items[1].quantity is None
    assert (r.date.hour, r.date.minute) == (19, 32)


def test_quantity_on_line_below_name():
    r = parse_receipt_text(
        "WINMART\nSữa tươi Vinamilk 1L\n3 32.000 96.000\nDầu gội Clear\n1 x 89.000 89.000\nTổng cộng 185.000"
    )
    assert [(i.name, i.quantity, i.unit_price) for i in r.items] == [
        ("Sữa tươi Vinamilk 1L", 3, 32_000),
        ("Dầu gội Clear", 1, 89_000),
    ]


def test_receipt_kind():
    assert parse_receipt_text("CIRCLE K\nNước suối 10.000\nTổng cộng 10.000").kind == "expense"
    assert parse_receipt_text("SHOPEE\nHoàn tiền đơn hàng\nSố tiền 250.000").kind == "income"
    assert parse_receipt_text("Bạn đã nhận 500.000đ từ NGUYEN VAN A").kind == "income"
    assert from_llm_json('{"kind": "income", "total": 500000}').kind == "income"
    assert from_llm_json('{"kind": "gift", "total": 500000}').kind == "expense"


GARBLED = """BÁCH HÓA XANH
Ngày bán: 28/09/2026 23:17
Sô HĐ: 35504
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
Tiéh thừa: 270.000 VND"""


def test_anh_mo_doi_chieu_nhieu_nguon_moi_chon_tong():
    # OCR đọc 730.000 thành 730.600; tổng tiền hàng − giảm giá và cộng các dòng hàng phải sửa lại
    r = parse_receipt_text(GARBLED)
    assert r.total == 730_000 and len(r.items) == 5
    assert {"tổng các dòng hàng", "tổng tiền hàng − giảm giá"} <= set(r.checks)


def test_chi_mot_nguon_thi_khong_qua_chac():
    r = parse_receipt_text("QUÁN CƠM\nCơm sườn 45.000\nTỔNG CỘNG 45.000")
    assert r.total == 45_000 and r.confidence < 0.8


def test_mat_dong_thanh_toan_thi_khong_qua_chac():
    # OCR làm mất dòng giảm giá và tổng thanh toán, tổng tiền hàng chưa chắc là số thực trả
    text = "CIRCLE K\nSữa tươi TH 1 55.000 55.000\nXúc xích Đức 2 89.000 178.000\nTổng tiền hàng: 233.000đ"
    r = parse_receipt_text(text)
    assert r.total == 233_000 and r.confidence < 0.8


def test_tu_khoa_giam_gia_va_tong_cong_bi_meo():
    text = (
        "HIGHLANDS COFFEE\nPhin sữa đá 15.000 15.000\nBánh mì que 35.000 35.000\n"
        "Tổng tiến hàng: 50.000đ\nGiÁs gia: 5.000đ\nrổng công: 45.000đ\nTiền thăa: 5.000đ"
    )
    assert parse_receipt_text(text).total == 45_000


def test_chu_d_cuoi_so_bi_doc_thanh_chu_so():
    assert clean_ocr_numbers("Tổng thanh toán  318.0006") == "Tổng thanh toán  318.000"
    assert clean_ocr_numbers("Giảm gia:  10.0000") == "Giảm gia:  10.000"
    assert clean_ocr_numbers("SĐT 0898396784") == "SĐT 0898396784"


PHARMACY = """NHÀ THUỐC LONG CHÂU
Địa chỉ: 25 Phố Huế, P. Hàng Bài, Q. Hoàn Kiếm
ĐT: 0901234567
HÓA ĐƠN BÁN HÀNG
Ngày: 29/11/2026
Giờ: 14:35
Tên hàng           SL     Đ.Giá     T.Tiền
Panadol Extra       2    25.000     50.000
Vitamin C 500mg     1   120.000    120.000
Tổng tiền hàng:                    170.000
Thuế VAT (10%):                     17.000
Tổng thanh toán:                   187.000
Tiền khách đưa:                    200.000
Tiền thừa:                          13.000"""


def test_doc_dia_chi_gio_vat_va_loai_hoa_don():
    r = parse_receipt_text(PHARMACY)
    assert r.merchant == "NHÀ THUỐC LONG CHÂU"
    assert r.address == "25 Phố Huế, P. Hàng Bài, Q. Hoàn Kiếm"
    assert (r.date.day, r.date.hour, r.date.minute) == (29, 14, 35)
    assert r.vat == 17_000 and r.vat_rate == 10
    assert r.total == 187_000 and r.confidence >= 0.8
    assert [(i.name, i.amount, i.quantity, i.unit_price) for i in r.items] == [
        ("Panadol Extra", 50_000, 2, 25_000),
        ("Vitamin C 500mg", 120_000, 1, 120_000),
    ]
    # địa chỉ có "Phố" không làm hóa đơn nhà thuốc thành ăn uống
    assert r.receipt_type == "Sức khỏe"


def test_tong_tien_hang_cong_vat_khi_thieu_dong_tong():
    r = parse_receipt_text("QUÁN CƠM A\nCơm gà 45.000\nTrà đá 5.000\nTổng tiền hàng 50.000\nVAT 8% 4.000")
    assert r.total == 54_000 and r.vat == 4_000
    assert r.receipt_type == "Ăn uống"


def test_gia_da_gom_vat_thi_khong_cong_them():
    r = parse_receipt_text(
        "CIRCLE K\nBánh mì 20.000\nNước suối 10.000\nTổng tiền hàng 30.000\nGiá đã bao gồm VAT 2.727"
    )
    assert r.total == 30_000 and r.vat == 2_727


def test_tien_thue_phong_khong_phai_vat():
    r = parse_receipt_text("PHIẾU THU\nTiền thuê phòng tháng 11 3.000.000\nTiền điện 450.000\nTổng cộng 3.450.000")
    assert r.vat is None and r.total == 3_450_000


def test_ai_doc_anh_tra_ve_dia_chi_va_vat():
    r = from_llm_json(
        '{"kind":"expense","merchant":"Highlands Coffee","address":"12 Lê Lợi, Q.1","date":"2026-11-29 08:15",'
        '"total":59400,"vat":5400,"vatRate":10,"items":[{"name":"Phin sữa đá","amount":54000}]}'
    )
    assert r.address == "12 Lê Lợi, Q.1" and r.vat == 5_400 and r.vat_rate == 10
    assert r.receipt_type == "Ăn uống" and r.date.hour == 8


# chữ Apple Vision đọc từ ảnh phiếu thanh toán thật (tên quán bị che)
REAL_BILL = """Lý Thường Kiệt - TP. Đà Năng
PHIẾU THANH TOÁN
Bàn sô: 10  Khu vực Trong Nhà
Tên nhân viên:
Giờ vào: 11.02.16 20:31 Giờ ra: 11.02.16 22:33
Món  SL  Đ Già  T. Tiên
TRA GUNG  3  90.000  270.000
NƯỚC CAM  3  110.000  330.000
NƯỚC CHANH  1  90.000  90.000
Ga phe Sua SG  1  86.000  86.000
RUOU VANG  2  450.000  900.000
HEINEKEN  18  90.000  1.620.000
KHAN LANH  10  5000  50.000
BÒ KHÔ  1  50.000  50.000
hoa  50  10.000  500.000
MỰC  1  80.000  80.000
Tổng cộng:  3.976.000
Thanh toán:  3.976.000
ột ngày vui ve"""


def test_phieu_thanh_toan_that_tach_du_mon():
    r = parse_receipt_text(REAL_BILL)
    # "Tên nhân viên" không được hiểu là "tiền nhận" rồi cắt mất danh sách món
    assert len(r.items) == 10 and sum(i.amount for i in r.items) == 3_976_000
    assert r.items[5].name == "HEINEKEN" and (r.items[5].quantity, r.items[5].unit_price) == (18, 90_000)
    assert r.total == 3_976_000 and r.confidence >= 0.8
    assert r.merchant is None and r.address == "Lý Thường Kiệt - TP. Đà Năng"
    assert (r.date.year, r.date.month, r.date.day, r.date.hour, r.date.minute) == (2016, 2, 11, 20, 31)
    assert r.receipt_type == "Ăn uống"
