import json

import httpx
import pytest

from app.core.config import get_settings
from app.services.llm.assistant import Assistant
from tests.conftest import CATEGORIES, NOW, PEOPLE, WALLETS, make_transactions


def snapshot_json():
    return {
        "now": NOW.isoformat(),
        "categories": [c.model_dump() for c in CATEGORIES],
        "people": [p.model_dump() for p in PEOPLE],
        "wallets": [w.model_dump() for w in WALLETS],
        "transactions": [json.loads(t.model_dump_json()) for t in make_transactions(120)],
    }


def test_health(client):
    r = client.get("/health")
    assert r.status_code == 200 and r.json()["modelsLoaded"] is True
    assert "x-request-id" in r.headers


def test_models(client):
    body = client.get("/v1/models").json()
    assert body["models"]["categorizer"]["handwritten_eval"]["accuracy"] > 0.85


def test_categorize(client):
    r = client.post(
        "/v1/categorize", json={"text": "phở bò", "categories": [c.model_dump() for c in CATEGORIES], "income": False}
    )
    assert r.status_code == 200
    assert r.json()["predictions"][0]["categoryId"] == "food"


def test_validation_error_shape(client):
    r = client.post("/v1/categorize", json={"text": "", "categories": []})
    assert r.status_code == 422 and r.json()["error"]["code"] == "VALIDATION_ERROR"


def test_parse(client):
    r = client.post(
        "/v1/parse",
        json={
            "text": "cho Minh mượn 500k",
            "now": NOW.isoformat(),
            "people": [p.model_dump() for p in PEOPLE],
            "wallets": [w.model_dump() for w in WALLETS],
        },
    )
    body = r.json()
    assert body["kind"] == "lend" and body["amount"] == 500_000 and body["newPersonName"] == "Minh"


@pytest.mark.parametrize(
    "path,key",
    [("/v1/forecast", "projected"), ("/v1/anomalies", "anomalies"), ("/v1/budgets/recommend", "suggestions")],
)
def test_analytics_endpoints(client, path, key):
    r = client.post(path, json={"snapshot": snapshot_json()})
    assert r.status_code == 200, r.text
    assert key in r.json()


def test_search_endpoint(client):
    r = client.post("/v1/search", json={"snapshot": snapshot_json(), "query": "grab tuần này"})
    assert r.status_code == 200 and "start" in r.json()["filters"]


def test_receipt_text_endpoint(client):
    from tests.test_analytics import RECEIPT

    r = client.post(
        "/v1/receipts/parse-text", json={"text": RECEIPT, "categories": [c.model_dump() for c in CATEGORIES]}
    )
    body = r.json()
    assert body["total"] == 46_000
    assert body["items"][0]["quantity"] == 2 and body["items"][0]["unitPrice"] == 6_000
    assert all(i["categoryId"] for i in body["items"])


def test_receipt_text_endpoint_detects_income(client):
    text = "PHIẾU LƯƠNG THÁNG 10\nLương cơ bản 12.000.000\nThực lĩnh 12.000.000"
    r = client.post("/v1/receipts/parse-text", json={"text": text, "categories": [c.model_dump() for c in CATEGORIES]})
    body = r.json()
    assert body["kind"] == "income"
    assert body["categoryId"] in (None, "salary", "bonus")


def test_receipt_scan_without_engines(client):
    r = client.post("/v1/receipts/scan", files={"image": ("r.jpg", b"\xff\xd8fake", "image/jpeg")})
    # có engine mà ảnh hỏng thì báo chụp lại, không báo nhầm là thiếu engine
    from app.services.receipt import available_engines

    assert r.status_code == (422 if available_engines() else 501)


def test_chat_rules(client):
    for q, expect in [
        ("tháng này mình chi bao nhiêu?", "chi"),
        ("dự báo cuối tháng", "Dự báo"),
        ("ai đang nợ mình?", "nợ"),
        ("ghi giúp ăn bún chả 50k", "Xác nhận"),
    ]:
        r = client.post("/v1/chat", json={"snapshot": snapshot_json(), "messages": [{"role": "user", "content": q}]})
        body = r.json()
        assert r.status_code == 200 and body["provider"] == "rules"
        assert expect.lower() in body["reply"].lower(), (q, body["reply"])
    assert body["actions"][0]["type"] == "create_transaction"
    assert body["actions"][0]["data"]["amount"] == 50_000


def test_chat_rules_allowance_and_search(client):
    snap = snapshot_json() | {"budgets": [{"categoryId": None, "amount": 9_000_000}]}
    r = client.post(
        "/v1/chat",
        json={"snapshot": snap, "messages": [{"role": "user", "content": "hôm nay mình được chi bao nhiêu?"}]},
    )
    body = r.json()
    assert "/ngày" in body["reply"] and body["toolsUsed"] == ["get_spending_allowance"]
    r = client.post(
        "/v1/chat",
        json={"snapshot": snapshot_json(), "messages": [{"role": "user", "content": "tìm giao dịch cà phê"}]},
    )
    action = r.json()["actions"][0]
    assert action["type"] == "show_transactions" and action["data"]["ids"]


def test_service_key(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "service_api_key", "secret")
    assert client.post("/v1/parse", json={"text": "phở 45k"}).status_code == 401
    assert client.post("/v1/parse", json={"text": "phở 45k"}, headers={"X-API-Key": "secret"}).status_code == 200
    assert client.get("/health").status_code == 200


@pytest.mark.anyio
async def test_anthropic_tool_loop(monkeypatch):
    calls = []

    def handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content)
        calls.append(body)
        assert request.headers["x-api-key"] == "k" and request.headers["anthropic-version"] == "2023-06-01"
        if len(calls) == 1:
            assert any(t["name"] == "forecast_month" for t in body["tools"])
            return httpx.Response(
                200, json={"content": [{"type": "tool_use", "id": "tu1", "name": "forecast_month", "input": {}}]}
            )
        result = json.loads(body["messages"][-1]["content"][0]["content"])
        return httpx.Response(
            200, json={"content": [{"type": "text", "text": f"Dự kiến {result['projected_month_total']}"}]}
        )

    s = get_settings()
    for k, v in {"llm_provider": "anthropic", "llm_api_key": "k", "llm_model": "claude-test"}.items():
        monkeypatch.setattr(s, k, v)
    from app.schemas.finance import FinanceSnapshot

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
        reply = await Assistant(http).chat(
            FinanceSnapshot(**snapshot_json()), [{"role": "user", "content": "cuối tháng tiêu bao nhiêu"}]
        )
    assert reply.provider == "anthropic" and reply.tools_used == ["forecast_month"]
    assert reply.reply.startswith("Dự kiến ") and len(calls) == 2


@pytest.mark.anyio
async def test_openai_compat_propose_and_fallback(monkeypatch):
    step = {"n": 0}

    def handler(request: httpx.Request) -> httpx.Response:
        step["n"] += 1
        if step["n"] == 1:
            return httpx.Response(
                200,
                json={
                    "choices": [
                        {
                            "message": {
                                "content": None,
                                "tool_calls": [
                                    {
                                        "id": "c1",
                                        "type": "function",
                                        "function": {
                                            "name": "propose_transaction",
                                            "arguments": json.dumps({"text": "cà phê 35k"}),
                                        },
                                    }
                                ],
                            }
                        }
                    ]
                },
            )
        if step["n"] == 2:
            return httpx.Response(200, json={"choices": [{"message": {"content": "Đã tạo đề xuất."}}]})
        return httpx.Response(500, text="boom")

    s = get_settings()
    for k, v in {"llm_provider": "openai", "llm_base_url": "http://ollama:11434/v1", "llm_model": "qwen2.5"}.items():
        monkeypatch.setattr(s, k, v)
    from app.schemas.finance import FinanceSnapshot

    snap = FinanceSnapshot(**snapshot_json())
    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
        a = Assistant(http)
        r1 = await a.chat(snap, [{"role": "user", "content": "ghi cà phê 35k"}])
        r2 = await a.chat(snap, [{"role": "user", "content": "số dư bao nhiêu"}])
    assert r1.provider == "openai" and r1.actions[0]["data"]["amount"] == 35_000
    assert r2.provider == "rules" and r2.fallback_reason == "llm_error" and "số dư" in r2.reply.lower()


@pytest.fixture
def anyio_backend():
    return "asyncio"


def test_receipt_text_endpoint_maps_type_to_category(client):
    from tests.test_receipts import PHARMACY

    cats = [
        {"id": "food", "name": "Ăn uống"},
        {"id": "health", "name": "Sức khỏe"},
        {"id": "salary", "name": "Lương", "income": True},
    ]
    body = client.post("/v1/receipts/parse-text", json={"text": PHARMACY, "categories": cats}).json()
    assert body["receiptType"] == "Sức khỏe" and body["categoryId"] == "health"
    assert body["address"].startswith("25 Phố Huế") and body["vat"] == 17_000


def test_hoa_don_nha_hang_moi_mon_vao_an_uong(client):
    from tests.test_receipts import REAL_BILL

    cats = [
        {"id": "food", "name": "Ăn uống"},
        {"id": "life", "name": "Sinh hoạt"},
        {"id": "health", "name": "Sức khỏe"},
    ]
    body = client.post("/v1/receipts/parse-text", json={"text": REAL_BILL, "categories": cats}).json()
    assert body["categoryId"] == "food" and {i["categoryId"] for i in body["items"]} == {"food"}
