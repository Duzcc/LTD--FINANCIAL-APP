from __future__ import annotations

import json

import httpx
import pytest

from app.core.config import get_settings
from app.schemas.common import Person, Transaction
from app.services.llm.aliases import Aliases
from app.services.llm.assistant import Assistant

from .conftest import NOW
from .test_assistant import snap


def test_ten_nguoi_thay_bang_bi_danh_va_doi_lai():
    a = Aliases([Person(id="1", name="Minh"), Person(id="2", name="Minh Anh"), Person(id="3", name="Hà")])
    hidden = a.mask({"q": "Minh Anh và minh còn nợ, Hà Nội thì không", "n": 5})
    assert "Minh" not in hidden["q"] and "minh" not in hidden["q"] and hidden["n"] == 5
    assert hidden["q"].count("Người") == 3
    assert a.unmask(hidden["q"]) == "Minh Anh và Minh còn nợ, Hà Nội thì không"


@pytest.fixture
def anyio_backend():
    return "asyncio"


def _settings(monkeypatch):
    s = get_settings()
    for k, v in {"llm_provider": "openai", "llm_model": "m", "llm_base_url": "http://llm.test/v1"}.items():
        monkeypatch.setattr(s, k, v)


@pytest.mark.anyio
async def test_mo_hinh_ngoai_khong_thay_ten_that(monkeypatch):
    sent: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content)
        sent.append(json.dumps(body, ensure_ascii=False))
        if body["messages"][-1]["role"] != "tool":
            call = {"id": "c1", "type": "function", "function": {"name": "get_debts", "arguments": "{}"}}
            return httpx.Response(200, json={"choices": [{"message": {"content": None, "tool_calls": [call]}}]})
        debts = json.loads(body["messages"][-1]["content"])
        who = (debts["others_owe_me"] + debts["i_owe_others"])[0]["person"]
        return httpx.Response(200, json={"choices": [{"message": {"content": f"{who} còn nợ bạn."}}]})

    data = snap()
    data.transactions.append(
        Transaction(
            id="l1", kind="lend", amount=500_000, date=NOW, personId="p2", walletId="cash", note="cho Linh mượn"
        )
    )
    _settings(monkeypatch)
    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
        r = await Assistant(http).chat(data, [{"role": "user", "content": "Linh còn nợ mình bao nhiêu?"}])
    assert sent and not any("Linh" in s or "Hà" in s for s in sent)
    assert r.provider == "openai" and r.reply == "Linh còn nợ bạn."


@pytest.mark.anyio
async def test_tat_chia_se_thi_khong_goi_mo_hinh_ngoai(monkeypatch):
    def handler(request: httpx.Request) -> httpx.Response:
        raise AssertionError("không được gửi dữ liệu ra ngoài")

    _settings(monkeypatch)
    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
        r = await Assistant(http).chat(
            snap(), [{"role": "user", "content": "tháng này chi bao nhiêu"}], share_data=False
        )
    assert r.provider == "rules" and r.reply
