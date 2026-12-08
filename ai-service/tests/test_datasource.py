from __future__ import annotations

import json
from datetime import datetime

import httpx

from app.schemas.finance import DataAccess, FinanceSnapshot
from app.services.llm.datasource import MemorySource, RemoteSource
from app.services.llm.tools import FinanceToolkit

from .conftest import CATEGORIES, NOW, PEOPLE, WALLETS, make_transactions


def full() -> FinanceSnapshot:
    return FinanceSnapshot(
        now=NOW, wallets=WALLETS, categories=CATEGORIES, people=PEOPLE, transactions=make_transactions()
    )


def fake_backend(snapshot: FinanceSnapshot, seen: list):
    # trả lời như Backend: lọc, cộng trên dữ liệu thật rồi chỉ gửi phần được hỏi
    mem = MemorySource(snapshot)

    def when(v):
        return datetime.fromisoformat(v) if v else None

    def handle(req: httpx.Request) -> httpx.Response:
        seen.append(req)
        body = json.loads(req.content or b"{}")
        if req.url.path.endswith("/span"):
            return httpx.Response(200, json=mem.span())
        if req.url.path.endswith("/transactions"):
            rows = mem.fetch(
                when(body["from"]),
                when(body["to"]),
                body["kinds"],
                query=body["query"],
                limit=body["limit"],
                order=body["order"],
                include_excluded=body["includeExcluded"],
                labeled=body["labeled"],
            )
            return httpx.Response(200, json={"transactions": [t.model_dump(mode="json") for t in rows]})
        rows = mem.totals(
            when(body["from"]), when(body["to"]), body["kinds"], tuple(body["by"]), body["includeExcluded"]
        )
        return httpx.Response(200, json={"rows": rows})

    return httpx.MockTransport(handle)


def remote_kit(seen: list) -> FinanceToolkit:
    lite = full().model_copy(update={"transactions": []})
    src = RemoteSource(
        DataAccess(url="http://backend/api/ai-data/", token="t"),
        lite.resolved_now().tzinfo,
        api_key="k",
        transport=fake_backend(full(), seen),
    )
    return FinanceToolkit(lite, src)


def test_cong_cu_tra_csdl_cho_ket_qua_nhu_khi_co_ca_lich_su():
    seen: list = []
    local, remote = FinanceToolkit(full()), remote_kit(seen)
    calls = [
        ("get_overview", {}),
        ("get_period_summary", {"start": "2026-01-01", "end": "2026-12-31"}),
        ("get_category_spending", {"period": "last_month"}),
        ("spending_trend", {"months": 6}),
        ("forecast_month", {}),
        ("find_transactions", {"query": "cà phê", "days": 60}),
        ("get_budget_status", {}),
        ("get_debts", {}),
        ("get_anomalies", {}),
        ("recommend_budgets", {}),
        ("spending_habits", {"query": "cà phê"}),
        ("simulate_saving", {"query": "cà phê", "reduce_percent": 20}),
        ("recurring_expenses", {}),
        ("spending_alerts", {}),
        ("propose_transaction", {"text": "cà phê 35k sáng nay"}),
    ]
    for name, args in calls:
        assert remote.call(name, args) == local.call(name, args), name
    assert remote.actions == local.actions
    assert all(r.headers["authorization"] == "Bearer t" and r.headers["x-api-key"] == "k" for r in seen)


def test_moi_truy_van_chi_goi_mot_lan_trong_mot_luot_hoi():
    seen: list = []
    kit = remote_kit(seen)
    kit.get_overview()
    n = len(seen)
    kit.get_overview()
    assert len(seen) == n
