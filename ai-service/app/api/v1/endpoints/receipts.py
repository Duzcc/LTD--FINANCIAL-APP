from __future__ import annotations

import json

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile, status
from starlette.concurrency import run_in_threadpool

from app.api.deps import get_assistant
from app.nlp.text import fold
from app.schemas.api import ReceiptLine, ReceiptResponse, ReceiptTextRequest
from app.schemas.common import Category
from app.services import receipt
from app.services.categorizer import get_categorizer
from app.services.llm.assistant import Assistant
from app.services.llm.providers import LLMError

router = APIRouter(prefix="/receipts", tags=["receipts"])
MAX_IMAGE = 6 * 1024 * 1024


def _suggest(text: str, categories: list[Category], income: bool) -> str | None:
    if not categories or not text.strip():
        return None
    preds, _ = get_categorizer().predict(text, categories, income=income, top_k=1)
    return preds[0].category_id if preds and preds[0].probability >= 0.35 else None


def _by_type(name: str | None, categories: list[Category]) -> str | None:
    # loại hóa đơn trùng tên danh mục của người dùng thì dùng luôn, chắc hơn đoán bằng mô hình
    if not name:
        return None
    key = fold(name)
    return next((c.id for c in categories if fold(c.name) == key), None) or next(
        (c.id for c in categories if key in fold(c.name) or fold(c.name) in key), None
    )


def _to_response(r: receipt.ReceiptResult, categories: list[Category]) -> ReceiptResponse:
    income = r.kind == "income"
    matching = [c for c in categories if c.income == income]
    typed = _by_type(r.receipt_type, matching)
    category_id = typed or _suggest(r.note or r.merchant or "", matching, income)
    # siêu thị, cửa hàng tiện lợi bán lẫn đồ ăn và đồ dùng nên vẫn đoán từng món
    mixed = r.receipt_type == "Sinh hoạt"

    def item_category(name: str) -> str | None:
        # tên món có từ khóa riêng (ví dụ "thuốc" trong hóa đơn siêu thị) thì theo từ khóa đó;
        # còn lại đã biết loại hóa đơn thì theo loại, không để mô hình đoán lệch rồi tách lắt nhắt
        own = _by_type(receipt.receipt_type([name], None, r.kind), matching)
        return own or (typed if typed and not mixed else _suggest(name, matching, income)) or category_id

    items = [
        ReceiptLine(
            name=i.name,
            amount=i.amount,
            quantity=i.quantity,
            unit_price=i.unit_price,
            category_id=item_category(i.name),
        )
        for i in r.items
    ]
    return ReceiptResponse(
        merchant=r.merchant,
        address=r.address,
        total=r.total,
        vat=r.vat,
        vat_rate=r.vat_rate,
        receipt_type=r.receipt_type,
        date=r.date,
        note=r.note,
        source=r.source,
        items=items,
        category_id=category_id,
        kind=r.kind,
        confidence=r.confidence,
        checks=r.checks,
        raw_text=r.raw_text[:5000],
    )


@router.post("/parse-text", response_model=ReceiptResponse, summary="Trích xuất hóa đơn từ văn bản OCR")
async def parse_text(body: ReceiptTextRequest) -> ReceiptResponse:
    r = await run_in_threadpool(receipt.parse_receipt_text, body.text)
    return _to_response(r, body.categories)


@router.get("/engines", summary="Các engine OCR khả dụng trên máy chủ")
async def engines(assistant: Assistant = Depends(get_assistant)) -> dict:
    return {"ocr": receipt.available_engines(), "visionLlm": assistant.provider is not None}


@router.post("/scan", response_model=ReceiptResponse, summary="Đọc hóa đơn từ ảnh")
async def scan(
    image: UploadFile = File(...), categories: str = Form("[]"), assistant: Assistant = Depends(get_assistant)
) -> ReceiptResponse:
    data = await image.read()
    if len(data) > MAX_IMAGE:
        raise HTTPException(status.HTTP_413_REQUEST_ENTITY_TOO_LARGE, "Ảnh quá lớn (tối đa 6MB).")
    media = image.content_type or "image/jpeg"
    if media not in {"image/jpeg", "image/png", "image/webp", "image/heic"}:
        raise HTTPException(status.HTTP_415_UNSUPPORTED_MEDIA_TYPE, "Chỉ hỗ trợ ảnh JPEG/PNG/WebP.")
    # danh mục chỉ để gợi ý, gửi sai thì bỏ qua
    try:
        cats = [Category(**c) for c in json.loads(categories)]
    except (ValueError, TypeError):
        cats = []
    ocr_result = None
    ocr = await run_in_threadpool(receipt.ocr_image, data)
    if ocr:
        text, engine = ocr
        ocr_result = receipt.parse_receipt_text(text)
        ocr_result.source = engine
        if ocr_result.total and ocr_result.confidence >= 0.8:
            return _to_response(ocr_result, cats)
    if assistant.provider is not None:
        # AI đọc ảnh lỗi thì dùng kết quả OCR ở trên
        try:
            text = await assistant.provider.complete_vision(receipt.RECEIPT_PROMPT, receipt.b64(data), media)
            r = receipt.from_llm_json(text)
            if r and (r.total or r.items):
                return _to_response(r, cats)
        except LLMError:
            pass
    if ocr_result is not None:
        return _to_response(ocr_result, cats)
    if receipt.available_engines():
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_ENTITY,
            "Không đọc được chữ trên ảnh. Hãy chụp lại thẳng, đủ sáng và thấy rõ dòng tổng tiền.",
        )
    raise HTTPException(
        status.HTTP_501_NOT_IMPLEMENTED,
        "Máy chủ chưa có engine OCR (Apple Vision/Tesseract) hay mô hình thị giác. Hãy dùng nhận dạng chữ trên điện thoại.",
    )
