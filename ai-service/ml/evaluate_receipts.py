from __future__ import annotations

import argparse
import io
import json
import random
import time
from pathlib import Path

from app.nlp.text import fold
from app.services.receipt import available_engines, ocr_image, parse_receipt_text

from .data.receipts import make_receipt


def degrade(img, rnd: random.Random):
    """Giả lập ảnh chụp điện thoại kém: nghiêng, chụp xéo, thiếu sáng, đổ bóng, rung tay, nén mạnh."""
    from PIL import Image, ImageEnhance, ImageFilter

    img = img.convert("L").rotate(rnd.uniform(-7, 7), resample=Image.BICUBIC, expand=True, fillcolor=200)
    w, h = img.size
    shear = rnd.uniform(-0.08, 0.08)
    img = img.transform((w, h), Image.AFFINE, (1, shear, -shear * h / 2, 0, 1, 0), Image.BICUBIC, fillcolor=200)
    img = ImageEnhance.Brightness(img).enhance(rnd.uniform(0.55, 0.85))
    img = ImageEnhance.Contrast(img).enhance(rnd.uniform(0.6, 0.9))
    shadow = Image.linear_gradient("L").resize((w, h)).rotate(rnd.choice([0, 90, 180, 270]))
    img = Image.composite(img, ImageEnhance.Brightness(img).enhance(0.6), shadow)
    img = img.filter(ImageFilter.GaussianBlur(rnd.uniform(0.8, 1.6)))
    buf = io.BytesIO()
    img.convert("RGB").save(buf, "JPEG", quality=rnd.randint(30, 50))
    return Image.open(io.BytesIO(buf.getvalue()))


def main(argv: list[str] | None = None) -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--n", type=int, default=40)
    ap.add_argument("--seed", type=int, default=2026)
    ap.add_argument("--show-errors", action="store_true")
    ap.add_argument("--hard", action="store_true", help="ảnh chụp kém: nghiêng, tối, đổ bóng, mờ")
    args = ap.parse_args(argv)
    rnd = random.Random(args.seed)
    ok_total = ok_date = ok_merchant = ok_time = ok_address = ok_vat = ok_type = with_vat = 0
    conf_ok, conf_bad, engine, secs = [], [], None, 0.0
    for i in range(args.n):
        img, label, _ = make_receipt(rnd, i)
        if args.hard:
            img = degrade(img, rnd)
        buf = io.BytesIO()
        img.save(buf, "JPEG", quality=90)
        t0 = time.perf_counter()
        res = ocr_image(buf.getvalue())
        secs += time.perf_counter() - t0
        if res is None and not available_engines():
            raise SystemExit("Không có engine OCR nào khả dụng.")
        # đọc không ra chữ thì tính là sai, không dừng cả bài đánh giá
        text, engine = res or ("", engine)
        r = parse_receipt_text(text)
        good = r.total == label.total
        ok_total += good
        (conf_ok if good else conf_bad).append(r.confidence)
        ok_date += bool(r.date and r.date.date().isoformat() == label.date)
        ok_merchant += bool(r.merchant and fold(label.merchant)[:6] in fold(r.merchant))
        ok_time += bool(r.date and r.date.strftime("%H:%M") == label.time)
        ok_address += bool(r.address and fold(label.address.split(",")[0]) in fold(r.address))
        with_vat += bool(label.vat)
        ok_vat += bool(label.vat) and r.vat == label.vat
        ok_type += r.receipt_type == label.type
        if args.show_errors and not good and r.confidence >= 0.8:
            print(f"--- #{i} cần {label.total}, đọc {r.total} (tin cậy {r.confidence})\n{text}\n")
    n = args.n
    report = {
        "engine": engine,
        "images": "hard" if args.hard else "normal",
        "receipts": n,
        "total_accuracy": round(ok_total / n, 3),
        "date_accuracy": round(ok_date / n, 3),
        "merchant_accuracy": round(ok_merchant / n, 3),
        "time_accuracy": round(ok_time / n, 3),
        "address_accuracy": round(ok_address / n, 3),
        "vat_accuracy": round(ok_vat / max(1, with_vat), 3),
        "type_accuracy": round(ok_type / n, 3),
        "avg_seconds": round(secs / n, 2),
        "confidence_when_correct": round(sum(conf_ok) / max(1, len(conf_ok)), 2),
        "confidence_when_wrong": round(sum(conf_bad) / max(1, len(conf_bad)), 2),
        # sai mà vẫn từ 0.8 trở lên thì app nhận luôn, không hỏi lại người dùng
        "wrong_but_confident": sum(c >= 0.8 for c in conf_bad),
    }
    print(json.dumps(report, ensure_ascii=False, indent=2))
    out = (
        Path(__file__).resolve().parents[1] / "artifacts" / f"receipt_eval_{engine}{'_hard' if args.hard else ''}.json"
    )
    out.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
