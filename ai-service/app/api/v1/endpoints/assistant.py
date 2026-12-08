from __future__ import annotations

import asyncio
import json
import re
from collections.abc import AsyncIterator

from fastapi import APIRouter, Depends
from fastapi.responses import StreamingResponse

from app.api.deps import get_assistant
from app.schemas.api import ChatRequest, ChatResponse
from app.services.llm.assistant import Assistant, AssistantReply

router = APIRouter(tags=["assistant"])

# hiện cho người dùng biết trợ lý đang làm gì trong lúc chờ
STEPS = {
    "get_overview": "Đang xem tổng quan thu chi",
    "get_category_spending": "Đang xem chi theo danh mục",
    "get_period_summary": "Đang tổng hợp số liệu khoảng thời gian",
    "spending_trend": "Đang so sánh các tháng",
    "spending_alerts": "Đang kiểm tra cảnh báo",
    "forecast_month": "Đang dự báo cuối tháng",
    "find_transactions": "Đang tìm giao dịch",
    "get_budget_status": "Đang xem ngân sách",
    "recurring_expenses": "Đang tìm khoản chi định kỳ",
    "recommend_budgets": "Đang tính ngân sách gợi ý",
    "get_spending_allowance": "Đang tính mức nên chi",
}


def _response(r: AssistantReply) -> ChatResponse:
    return ChatResponse(
        reply=r.reply,
        provider=r.provider,
        tools_used=r.tools_used,
        actions=r.actions,
        fallback_reason=r.fallback_reason,
    )


def _sse(data: dict) -> str:
    return f"data: {json.dumps(data, ensure_ascii=False, default=str)}\n\n"


@router.post("/chat", response_model=ChatResponse, summary="Hỏi đáp tài chính")
async def chat(body: ChatRequest, assistant: Assistant = Depends(get_assistant)) -> ChatResponse:
    return _response(
        await assistant.chat(
            body.snapshot, [m.model_dump() for m in body.messages], data=body.data, share_data=body.share_data
        )
    )


@router.post("/chat/stream", summary="Hỏi đáp tài chính, trả lời hiện dần (SSE)")
async def chat_stream(body: ChatRequest, assistant: Assistant = Depends(get_assistant)) -> StreamingResponse:
    steps: asyncio.Queue[str] = asyncio.Queue()
    task = asyncio.create_task(
        assistant.chat(
            body.snapshot,
            [m.model_dump() for m in body.messages],
            on_step=steps.put_nowait,
            data=body.data,
            share_data=body.share_data,
        )
    )

    async def events() -> AsyncIterator[str]:
        while not task.done() or not steps.empty():
            try:
                name = await asyncio.wait_for(steps.get(), 0.2)
            except TimeoutError:
                continue
            yield _sse({"type": "step", "text": STEPS.get(name, "Đang tra dữ liệu")})
        r = task.result()
        # câu trả lời đã kiểm tra số liệu xong mới gửi, chia từng chữ cho hiện dần
        for piece in re.findall(r"\s*\S+", r.reply):
            yield _sse({"type": "delta", "text": piece})
            await asyncio.sleep(0.02)
        yield _sse({"type": "done", **_response(r).model_dump(by_alias=True)})

    return StreamingResponse(
        events(), media_type="text/event-stream", headers={"cache-control": "no-cache", "x-accel-buffering": "no"}
    )
