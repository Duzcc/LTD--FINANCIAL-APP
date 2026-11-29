from __future__ import annotations

import io
import logging
import math
import shutil
import sys
from functools import lru_cache
from importlib.util import find_spec
from typing import Protocol

from .layout import OcrBox, group_rows

log = logging.getLogger(__name__)


def _load_gray(data: bytes, color: bool = False):
    from PIL import Image, ImageOps

    img = ImageOps.exif_transpose(Image.open(io.BytesIO(data)))
    img = img.convert("RGB" if color else "L")
    if img.width < 1400:
        scale = 1400 / img.width
        img = img.resize((int(img.width * scale), int(img.height * scale)), Image.LANCZOS)
    return ImageOps.autocontrast(img, cutoff=1)


def flatten_light(img):
    # chia cho nền đã làm mờ để xóa vùng đổ bóng, ngưỡng chung mới tách được chữ ở cả chỗ tối
    import numpy as np
    from PIL import Image, ImageFilter

    small = img.resize((max(1, img.width // 8), max(1, img.height // 8))).filter(ImageFilter.MaxFilter(5))
    bg = np.asarray(small.filter(ImageFilter.GaussianBlur(4)).resize(img.size, Image.BILINEAR), dtype=np.float32)
    a = np.asarray(img, dtype=np.float32)
    return Image.fromarray(np.clip(a / np.maximum(bg, 1) * 255, 0, 255).astype(np.uint8))


def skew_angle(img) -> float:
    import numpy as np
    from PIL import Image

    small = img.convert("L").resize((max(1, img.width // 4), max(1, img.height // 4)))
    arr = np.asarray(small, dtype=np.float32)
    ink = Image.fromarray(((arr < arr.mean() - 25) * 255).astype(np.uint8))
    best, best_score = 0.0, -1.0
    for a in np.arange(-10, 10.01, 0.25):
        prof = np.asarray(ink.rotate(a, resample=Image.BILINEAR), dtype=np.float32).sum(axis=1)
        score = float(np.var(prof))
        if score > best_score:
            best, best_score = float(a), score
    return best


def deskew(img):
    from PIL import Image

    a = skew_angle(img)
    if abs(a) <= 0.2:
        return img
    fill = 255 if img.mode == "L" else (255, 255, 255)
    return img.rotate(a, resample=Image.BICUBIC, expand=True, fillcolor=fill)


class OcrEngine(Protocol):
    name: str

    def available(self) -> bool: ...

    def recognize(self, data: bytes) -> list[str]: ...


class AppleVisionOcr:
    name = "apple-vision"

    def available(self) -> bool:
        if sys.platform != "darwin":
            return False
        return find_spec("Vision") is not None

    def recognize(self, data: bytes) -> list[str]:
        import Vision  # type: ignore
        from Foundation import NSData  # type: ignore

        img = deskew(_load_gray(data, color=True))
        buf = io.BytesIO()
        img.save(buf, "JPEG", quality=92)
        payload, (W, H) = buf.getvalue(), img.size
        handler = Vision.VNImageRequestHandler.alloc().initWithData_options_(
            NSData.dataWithBytes_length_(payload, len(payload)), None
        )
        req = Vision.VNRecognizeTextRequest.alloc().init()
        req.setRecognitionLevel_(Vision.VNRequestTextRecognitionLevelAccurate)
        req.setUsesLanguageCorrection_(True)
        supported, _ = req.supportedRecognitionLanguagesAndReturnError_(None)
        langs = [lang for lang in ("vi-VT", "vi-VN", "en-US") if supported and lang in supported]
        if langs:
            req.setRecognitionLanguages_(langs)
        ok, err = handler.performRequests_error_([req], None)
        if not ok:
            raise RuntimeError(f"Vision lỗi: {err}")
        boxes = []
        for obs in req.results() or []:
            cands = obs.topCandidates_(1)
            if not cands:
                continue
            c = cands[0]
            bb = obs.boundingBox()
            tl, tr = obs.topLeft(), obs.topRight()
            angle = math.atan2(-(tr.y - tl.y) * H, (tr.x - tl.x) * W)
            boxes.append(
                OcrBox(
                    str(c.string()),
                    bb.origin.x * W,
                    (1 - bb.origin.y - bb.size.height) * H,
                    bb.size.width * W,
                    bb.size.height * H,
                    float(c.confidence()),
                    angle,
                )
            )
        return group_rows(boxes)


class TesseractOcr:
    name = "tesseract"

    @lru_cache(maxsize=1)  # noqa: B019
    def _langs(self) -> str:
        import pytesseract  # type: ignore

        have = set(pytesseract.get_languages(config=""))
        return "+".join(lang for lang in ("vie", "eng") if lang in have) or "eng"

    def available(self) -> bool:
        return bool(shutil.which("tesseract")) and all(find_spec(m) is not None for m in ("pytesseract", "PIL"))

    @staticmethod
    def _binary(img):
        import numpy as np
        from PIL import Image

        a = np.asarray(img)
        hist = np.bincount(a.ravel(), minlength=256).astype(np.float64)
        w = np.cumsum(hist)
        mu = np.cumsum(hist * np.arange(256))
        between = (mu[-1] * w - mu * w[-1]) ** 2 / np.maximum(w * (w[-1] - w), 1)
        return Image.fromarray(((a > int(np.argmax(between))) * 255).astype(np.uint8))

    def variants(self, data: bytes):
        from PIL import Image

        gray = _load_gray(data)
        flat = flatten_light(gray)
        # đo độ nghiêng trên ảnh đã xóa bóng, vùng tối không làm lệch phép đo
        angle = skew_angle(flat)

        def straight(img):
            return img if abs(angle) <= 0.2 else img.rotate(angle, resample=Image.BICUBIC, expand=True, fillcolor=255)

        yield self._binary(straight(gray))
        yield self._binary(straight(flat))
        yield straight(gray)

    def _rows(self, img) -> list[str]:
        import pytesseract  # type: ignore

        d = pytesseract.image_to_data(
            img, lang=self._langs(), config="--psm 4 --oem 1", output_type=pytesseract.Output.DICT
        )
        groups: dict[tuple[int, int, int], list[int]] = {}
        for i, word in enumerate(d["text"]):
            if word.strip() and float(d["conf"][i]) > 10:
                groups.setdefault((d["block_num"][i], d["par_num"][i], d["line_num"][i]), []).append(i)
        boxes = []
        for idx in groups.values():
            x0 = min(d["left"][i] for i in idx)
            y0 = min(d["top"][i] for i in idx)
            x1 = max(d["left"][i] + d["width"][i] for i in idx)
            y1 = max(d["top"][i] + d["height"][i] for i in idx)
            text = " ".join(d["text"][i] for i in sorted(idx, key=lambda i: d["left"][i]))
            conf = sum(float(d["conf"][i]) for i in idx) / len(idx) / 100
            boxes.append(OcrBox(text, x0, y0, x1 - x0, y1 - y0, conf, 0.0))
        return group_rows(boxes, skew=0.0)

    def recognize(self, data: bytes) -> list[str]:
        from .parser import parse_receipt_text

        # ảnh đẹp đọc ngay lần đầu; ảnh tối, đổ bóng thì thử cách khác và giữ bản đọc được tổng tiền chắc nhất
        best, best_conf = [], -1.0
        for img in self.variants(data):
            rows = self._rows(img)
            r = parse_receipt_text("\n".join(rows))
            conf = r.confidence if r.total else 0.0
            if conf > best_conf:
                best, best_conf = rows, conf
            if conf >= 0.8:
                break
        return best


ENGINES: list[OcrEngine] = [AppleVisionOcr(), TesseractOcr()]


def available_engines() -> list[str]:
    return [e.name for e in ENGINES if e.available()]


def ocr_image(data: bytes) -> tuple[str, str] | None:
    for engine in ENGINES:
        if not engine.available():
            continue
        # công cụ này lỗi thì thử cái tiếp theo
        try:
            rows = engine.recognize(data)
        except Exception as exc:
            log.warning("OCR %s lỗi: %s", engine.name, exc)
            continue
        if rows:
            return "\n".join(rows), engine.name
    return None
