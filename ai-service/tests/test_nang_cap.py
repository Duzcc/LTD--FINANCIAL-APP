from __future__ import annotations

import json
from datetime import timedelta

import httpx
import pytest

from app.core.config import get_settings
from app.schemas.common import Budget, Transaction
from app.services.llm import rules
from app.services.llm.assistant import Assistant, unverified_dates
from app.services.llm.providers import OpenAICompatProvider
from app.services.llm.tools import FinanceToolkit

from .conftest import NOW
from .test_assistant import snap


def _debt(id_, kind, amount, days_ago, person="p2", due=None):
    return Transaction(
        id=id_,
        kind=kind,
        amount=amount,
        date=NOW - timedelta(days=days_ago),
        dueDate=NOW + timedelta(days=due) if due is not None else None,
        personId=person,
        walletId="cash",
    )


def test_cau_noi_tiep_muon_chu_de_cau_truoc():
    intent, period = rules.resolve("còn tháng trước thì sao?", "Tháng này tôi chi bao nhiêu?", NOW)
    assert intent == "overview" and period["start"] == "2026-09-01" and period["end"] == "2026-09-30"
    assert rules.resolve("thế còn nợ thì sao", "tháng này chi bao nhiêu", NOW)[0] == "debts"
    # câu đứng riêng thì không bị ảnh hưởng
    assert rules.resolve("lãi suất kép là gì", "tháng này chi bao nhiêu", NOW)[0] == "general"
    # "so với tháng trước" là so sánh, không phải hỏi riêng tháng trước
    assert rules.parse_period("so với tháng trước tôi chi nhiều hơn không", NOW) is None
    assert rules.detect_intent("so với tháng trước tôi chi nhiều hơn hay ít hơn, vì sao?") == "compare"


def test_so_sanh_cung_so_ngay_voi_thang_truoc():
    k = FinanceToolkit(snap())
    c = k.compare_with_last_month()
    s, e = k._range("this_month")
    assert c["days_compared"] == NOW.day
    assert c["this_month_so_far"] == k._categories(s, e)["total"]
    assert c["last_month_same_days"] < c["last_month_full"]
    assert c["difference"] == c["this_month_so_far"] - c["last_month_same_days"]


def test_muc_tieu_de_danh():
    k = FinanceToolkit(snap())
    easy = k.savings_goal(1_000_000)
    assert easy["reached"] and not easy["suggested_cuts"]
    hard = k.savings_goal(easy["average_saving"] + 600_000)
    assert not hard["reached"] and hard["gap"] == 600_000
    # tiền nhà là khoản cố định, không gợi ý bớt
    assert hard["suggested_cuts"] and all(x["category"] != "Nhà cửa" for x in hard["suggested_cuts"])
    assert sum(x["cut"] for x in hard["suggested_cuts"]) + hard["still_missing"] == hard["gap"]
    assert rules.detect_intent("tôi muốn để dành 3 triệu mỗi tháng") == "goal"
    assert rules.detect_intent("tiết kiệm 2 tháng nay thế nào") != "goal"


def test_ngan_sach_du_kien_vuot():
    data = snap()
    data.budgets = [Budget(id="b1", categoryId="food", amount=1_200_000)]
    k = FinanceToolkit(data)
    b = k.get_budget_status()["budgets"][0]
    assert b["status"] != "over" and b["will_exceed"] and b["projected_month_end"] > 1_200_000
    assert rules.detect_intent("cuối tháng này tôi có bị vượt ngân sách không?") == "budget"
    assert "sẽ vượt" in rules.answer("cuối tháng có vượt ngân sách không", k)[0]


def test_bo_han_tinh_ca_nam():
    args = rules.simulate_args("Nếu bỏ trà sữa thì 1 năm tiết kiệm được bao nhiêu?")
    assert args == {"query": "trà sữa", "stop": True}
    r = FinanceToolkit(snap()).simulate_saving(**args)
    assert r["stop_entirely"]["yearly_saving"] == round(r["monthly_spending"] * 12, -3)
    assert "stop" not in rules.simulate_args("nếu bỏ bớt trà sữa 20%")


def test_no_co_ngay_vay_va_han_tra():
    data = snap()
    data.transactions += [
        _debt("a", "lend", 1_000_000, 40),
        _debt("b", "lend", 800_000, 10, due=2),
        _debt("c", "collect", 1_200_000, 5),
    ]
    k = FinanceToolkit(data)
    linh = k.get_debts()["others_owe_me"][0]
    # trả 1,2 triệu thì hết khoản đầu, khoản sau còn 600 nghìn
    assert linh["amount"] == 600_000 and linh["since"] == (NOW - timedelta(days=10)).date().isoformat()
    assert linh["loans"][0]["due_date"] == (NOW + timedelta(days=2)).date().isoformat()
    assert any("Đến hạn thu nợ Linh" in x["text"] for x in k.spending_alerts()["alerts"])


def test_bat_ngay_tu_bia():
    results = [{"since": "2026-10-17"}]
    assert unverified_dates("Hà nợ từ 17/10/2026", results) == []
    assert unverified_dates("Hà nợ từ 01/10", results) == ["01/10"]
    assert unverified_dates("Tỷ lệ 50/50 và T9/2026", results) == []


@pytest.fixture
def anyio_backend():
    return "asyncio"


@pytest.mark.anyio
async def test_cau_noi_tiep_van_tra_du_lieu(monkeypatch):
    s = get_settings()
    for k, v in {"llm_provider": "ollama", "llm_model": "", "llm_base_url": ""}.items():
        monkeypatch.setattr(s, k, v)
    seen: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content)
        seen.append(body["messages"][0]["content"])
        if body["messages"][-1]["role"] != "tool":
            call = {"id": "c1", "type": "function", "function": {"name": "get_overview", "arguments": "{}"}}
            return httpx.Response(200, json={"choices": [{"message": {"content": None, "tool_calls": [call]}}]})
        return httpx.Response(200, json={"choices": [{"message": {"content": "Mình không xem được dữ liệu."}}]})

    msgs = [
        {"role": "user", "content": "Tháng này tôi chi bao nhiêu?"},
        {"role": "assistant", "content": "Tháng này bạn chi 6.702.000đ."},
        {"role": "user", "content": "còn tháng trước thì sao?"},
    ]
    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
        r = await Assistant(http).chat(snap(), msgs)
    # đi đường hỏi dữ liệu (có công cụ, có khoảng tháng 9) chứ không coi là câu hỏi chung
    assert "2026-09-01" in seen[0]
    # gọi nhầm công cụ tháng này thì không nhận, trợ lý luật trả lời đúng tháng 9
    assert r.provider == "rules" and "Tháng 9/2026" in r.reply


@pytest.mark.anyio
async def test_het_luot_thi_doi_model_du_phong(monkeypatch):
    s = get_settings()
    monkeypatch.setattr(s, "llm_fallback_models", "du-phong")
    monkeypatch.setattr(OpenAICompatProvider, "resting", {})
    models: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        model = json.loads(request.content)["model"]
        models.append(model)
        if model == "chinh":  # hết lượt
            return httpx.Response(429, json={"error": "quota"})
        return httpx.Response(200, json={"choices": [{"message": {"content": "ok"}}]})

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
        p = OpenAICompatProvider(s, http)
        p.model = "chinh"
        assert await p.answer("sys", [{"role": "user", "content": "hi"}]) == "ok"
        assert await p.answer("sys", [{"role": "user", "content": "hi"}]) == "ok"
    # lần hai đi thẳng sang model dự phòng, không gọi lại model đang nghỉ
    assert models == ["chinh", "du-phong", "du-phong"]


@pytest.mark.anyio
async def test_mo_hinh_nho_khong_doc_lai_cau_co_dap_an_co_dinh(monkeypatch):
    s = get_settings()
    for k, v in {"llm_provider": "ollama", "llm_model": "", "llm_base_url": ""}.items():
        monkeypatch.setattr(s, k, v)

    def handler(request: httpx.Request) -> httpx.Response:
        raise AssertionError("câu so sánh không cần gọi mô hình nhỏ")

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
        r = await Assistant(http).chat(
            snap(), [{"role": "user", "content": "So với tháng trước tôi chi nhiều hơn không?"}]
        )
    assert r.provider == "rules" and r.tools_used == ["compare_with_last_month"]


def test_hoi_rieng_mot_danh_muc_viet_tat():
    k = FinanceToolkit(snap())
    assert rules.mentioned_category("cf tháng này hết bao nhiêu", k.spend_names) == "Cà phê"
    assert rules.mentioned_category("lương tháng này bao nhiêu", k.spend_names) is None
    text, used = rules.answer("cf tháng này hết bao nhiêu", k)
    assert text.startswith("Tháng này bạn chi") and "cho Cà phê" in text and used == ["get_category_spending"]


def test_vua_chi_gi_va_sau_khoan_nao():
    data = snap()
    data.transactions += [
        Transaction(id="x1", kind="expense", amount=100_000, date=NOW, categoryId="health", note="thuốc"),
        Transaction(id="x2", kind="expense", amount=500_000, date=NOW + timedelta(minutes=5), categoryId="self"),
    ]
    k = FinanceToolkit(data)
    assert rules.detect_intent("tôi vừa chi gì") == "recent"
    text, used = rules.answer("tôi vừa chi gì", k)
    assert used == ["recent_expenses"] and text.startswith("Khoản bạn vừa chi: 500.000đ cho Bản thân")
    text, _ = rules.answer("tôi vừa chi bao nhiêu sau cái 100.000", k)
    assert "Sau khoản 100.000đ (Sức khỏe)" in text and "500.000đ cho Bản thân" in text and "thuốc" not in text
