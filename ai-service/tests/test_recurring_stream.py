from __future__ import annotations

import json
from datetime import timedelta

from app.schemas.common import Transaction
from app.schemas.finance import FinanceSnapshot
from app.services.llm import rules
from app.services.llm.tools import FinanceToolkit

from .conftest import CATEGORIES, NOW, PEOPLE, WALLETS, make_transactions
from .test_api import snapshot_json


def kit_with(extra: list[Transaction] | None = None) -> FinanceToolkit:
    tx = make_transactions() + (extra or [])
    return FinanceToolkit(
        FinanceSnapshot(now=NOW, wallets=WALLETS, categories=CATEGORIES, people=PEOPLE, transactions=tx)
    )


def netflix(day: int) -> list[Transaction]:
    # trả Netflix ngày `day` hằng tháng trong 4 tháng gần đây
    out = []
    for back in range(4, 0, -1):
        m = NOW.month - back
        out.append(
            Transaction(
                id=f"nf{back}",
                kind="expense",
                amount=260_000,
                date=NOW.replace(month=m, day=day, hour=7),
                categoryId="self",
                note="Netflix",
            )
        )
    return out


def test_nhan_ra_khoan_dinh_ky():
    kit = kit_with(netflix(22))
    r = kit.recurring_expenses()
    names = {x["name"]: x for x in r["items"]}
    assert set(names) == {"Tiền nhà", "Netflix"}
    assert names["Tiền nhà"]["next"] == "2026-11-05" and names["Tiền nhà"]["repeat"] == "hằng tháng"
    assert names["Netflix"]["next"] == "2026-10-22" and names["Netflix"]["days_until"] == 2
    assert r["total_per_month"] == 5_260_000
    # Netflix sắp đến hạn thì có đề xuất nhắc trước 1 ngày lúc 9h
    remind = [a["data"] for a in kit.actions if a["type"] == "create_reminder"]
    assert remind == [{"title": "Sắp đến hạn Netflix 260.000đ", "at": "2026-10-21T09:00:00+07:00", "repeat": "monthly"}]
    assert any("Netflix" in a["text"] for a in kit.spending_alerts()["alerts"])


def test_chi_tieu_thuong_ngay_khong_phai_dinh_ky():
    # ăn uống, cà phê ngày nào cũng có nhưng không đều đặn thì không tính
    names = {x["name"] for x in kit_with().recurring_expenses()["items"]}
    assert "Phở bò" not in names and "highlands" not in names


def test_khoan_da_ngung_thi_bo_qua():
    old = [t.model_copy(update={"date": t.date - timedelta(days=150)}) for t in netflix(22)]
    assert "Netflix" not in {x["name"] for x in kit_with(old).recurring_expenses()["items"]}


def test_tro_ly_luat_tra_loi_khoan_dinh_ky():
    text, used = rules.answer("Tôi có những khoản chi định kỳ nào?", kit_with(netflix(22)))
    assert used == ["recurring_expenses"] and "Tiền nhà" in text and "5.260.000đ" in text


def test_chat_stream_tra_chu_dan(client):
    with client.stream(
        "POST",
        "/v1/chat/stream",
        json={"snapshot": snapshot_json(), "messages": [{"role": "user", "content": "mục nào tốn nhiều nhất"}]},
    ) as r:
        assert r.status_code == 200 and r.headers["content-type"].startswith("text/event-stream")
        events = [json.loads(line[6:]) for line in r.iter_lines() if line.startswith("data: ")]
    types = [e["type"] for e in events]
    assert types[0] == "step" and types[-1] == "done" and types.count("delta") > 3
    done = events[-1]
    assert "".join(e["text"] for e in events if e["type"] == "delta") == done["reply"]
    assert done["toolsUsed"] == ["get_category_spending"]
