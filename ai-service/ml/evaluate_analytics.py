"""Kiểm tra phân tích và đề xuất trên nhiều kiểu người dùng có đáp án biết trước.

python -m ml.evaluate_analytics
"""

from __future__ import annotations

import calendar
import itertools
import json
import random
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

from app.schemas.common import Category, Transaction, Wallet
from app.schemas.finance import FinanceSnapshot
from app.services import anomaly, budget, forecaster
from app.services.llm.tools import FinanceToolkit

TZ = ZoneInfo("Asia/Ho_Chi_Minh")
NOW = datetime(2026, 11, 20, 21, 0, tzinfo=TZ)
CATEGORIES = [
    Category(id="food", name="Ăn uống"),
    Category(id="transport", name="Đi lại"),
    Category(id="house", name="Nhà cửa"),
    Category(id="self", name="Bản thân"),
    Category(id="life", name="Sinh hoạt"),
    Category(id="child", name="Con cái"),
    Category(id="health", name="Sức khỏe"),
    Category(id="salary", name="Lương", income=True),
    Category(id="other_income", name="Thu nhập khác", income=True),
]

# (danh mục, ghi chú, tiền thấp, tiền cao, xác suất mỗi ngày, giờ)
DAILY = {
    "sinh_vien": [
        ("food", "cơm trưa", 25_000, 40_000, 0.9, 12),
        ("food", "trà sữa", 30_000, 45_000, 0.35, 15),
        ("transport", "xe buýt", 7_000, 7_000, 0.6, 7),
    ],
    "gia_dinh": [
        ("food", "đi chợ", 150_000, 300_000, 0.8, 18),
        ("food", "cà phê sáng", 25_000, 35_000, 0.9, 8),
        ("transport", "đổ xăng", 80_000, 120_000, 0.25, 7),
        ("life", "đồ dùng gia đình", 100_000, 400_000, 0.1, 19),
    ],
    "tu_do": [
        ("food", "ăn uống", 60_000, 150_000, 0.95, 12),
        ("transport", "grab", 40_000, 90_000, 0.4, 9),
        ("self", "mua sắm", 200_000, 600_000, 0.07, 20),
    ],
}
# (ngày trong tháng, danh mục, ghi chú, số tiền)
MONTHLY = {
    "sinh_vien": [(5, "house", "tiền phòng trọ", 1_500_000)],
    "gia_dinh": [
        (3, "house", "tiền nhà", 6_000_000),
        (10, "child", "học phí con", 2_500_000),
        (15, "life", "tiền điện nước", 1_200_000),
    ],
    "tu_do": [(1, "house", "tiền nhà", 5_000_000)],
}
INCOME = {"sinh_vien": (1, 4_000_000), "gia_dinh": (5, 25_000_000), "tu_do": None}


def simulate(persona: str, start: datetime, end: datetime, seed: int) -> list[Transaction]:
    rnd = random.Random(seed)
    ids = itertools.count()
    out: list[Transaction] = []

    def add(kind: str, amount: float, when: datetime, cat: str, note: str) -> None:
        out.append(
            Transaction(
                id=f"{persona}{next(ids)}",
                kind=kind,
                amount=amount,
                date=when,
                categoryId=cat,
                walletId="cash",
                note=note,
            )
        )

    day = start
    while day <= end:
        weekend = day.weekday() >= 5
        for cat, note, lo, hi, p, hour in DAILY[persona]:
            if rnd.random() < p:
                amount = round(rnd.uniform(lo, hi) * (1.4 if weekend and cat == "food" else 1), -3)
                add("expense", amount, day.replace(hour=hour, minute=rnd.randint(0, 50)), cat, note)
        for d, cat, note, amount in MONTHLY[persona]:
            if day.day == d:
                add("expense", amount, day.replace(hour=10), cat, note)
        inc = INCOME[persona]
        if inc and day.day == inc[0]:
            add("income", inc[1], day.replace(hour=9), "salary", "lương")
        if inc is None and day.day == 25 and rnd.random() < 0.6:
            add(
                "income", rnd.choice([12_000_000, 20_000_000, 35_000_000]), day.replace(hour=9), "other_income", "dự án"
            )
        day += timedelta(days=1)
    return out


def snapshot(txs: list[Transaction]) -> FinanceSnapshot:
    return FinanceSnapshot(
        now=NOW,
        wallets=[Wallet(id="cash", name="Tiền mặt")],
        categories=CATEGORIES,
        transactions=[t for t in txs if t.date <= NOW],
    )


def personas() -> dict[str, tuple[list[Transaction], float]]:
    """Mỗi kiểu người dùng: giao dịch (cả phần sau hôm nay) và tổng chi thật của tháng này."""
    start = (NOW - timedelta(days=183)).replace(day=1, hour=0)
    month_end = NOW.replace(day=calendar.monthrange(NOW.year, NOW.month)[1], hour=23)
    out = {}
    for name, seed in [("sinh_vien", 1), ("gia_dinh", 2), ("tu_do", 3)]:
        out[name] = simulate(name, start, month_end, seed)
    out["moi_dung"] = simulate("sinh_vien", NOW - timedelta(days=25), month_end, 4)
    big = simulate("gia_dinh", start, month_end, 5)
    big += [
        Transaction(
            id="laptop",
            kind="expense",
            amount=25_000_000,
            date=NOW - timedelta(days=60),
            categoryId="self",
            note="mua laptop",
        ),
        Transaction(
            id="tiec",
            kind="expense",
            amount=3_000_000,
            date=NOW - timedelta(days=2, hours=1),
            categoryId="food",
            note="tiệc sinh nhật",
        ),
    ]
    dup = next(t for t in big if t.categoryId == "food" and NOW - timedelta(days=3) < t.date < NOW)
    big.append(dup.model_copy(update={"id": "trung", "date": dup.date + timedelta(minutes=2)}))
    out["mua_lon"] = big
    over = simulate("gia_dinh", start, month_end, 6)
    out["chi_vuot_thu"] = [t.model_copy(update={"amount": 9_000_000}) if t.kind == "income" else t for t in over]
    out["it_du_lieu"] = simulate("sinh_vien", NOW - timedelta(days=4), NOW, 7)
    month_start = NOW.replace(day=1, hour=0)
    return {k: (v, sum(t.amount for t in v if t.kind == "expense" and t.date >= month_start)) for k, v in out.items()}


def check(results: list, persona: str, name: str, ok: bool, detail: str = "") -> None:
    results.append({"persona": persona, "check": name, "ok": bool(ok), "detail": detail})


def evaluate() -> dict:
    results: list[dict] = []
    for persona, (all_txs, month_truth) in personas().items():
        snap = snapshot(all_txs)
        txs = snap.transactions
        kit = FinanceToolkit(snap)
        regular = persona not in ("moi_dung", "it_du_lieu")

        # tổng quan phải khớp cộng tay
        month_start = NOW.replace(day=1, hour=0)
        spent = sum(t.amount for t in txs if t.kind == "expense" and t.date >= month_start)
        o = kit.get_overview()["this_month"]
        check(
            results, persona, "tổng chi tháng khớp cộng tay", abs(o["expense"] - spent) < 1, f"{o['expense']} / {spent}"
        )

        # dự báo
        f = forecaster.forecast_month(txs, NOW)
        check(results, persona, "dự báo ≥ đã chi", f.projected >= f.spent - 1, f"{f.projected:.0f} ≥ {f.spent:.0f}")
        check(
            results,
            persona,
            "khoảng dự báo bao số dự báo",
            f.lower <= f.projected <= f.upper,
            f"{f.lower:.0f} ≤ {f.projected:.0f} ≤ {f.upper:.0f}",
        )
        err = abs(f.projected - month_truth) / max(month_truth, 1)
        if regular:
            check(
                results,
                persona,
                "dự báo lệch ≤ 25% so với thực tế",
                err <= 0.25,
                f"dự báo {f.projected:,.0f}, thực tế {month_truth:,.0f} (lệch {err:.0%})",
            )

        # bất thường
        found, spikes = anomaly.detect(txs, NOW, categories={c.id: c.name for c in CATEGORIES})
        flagged = {a.transaction_id for a in found}
        bills = {t.id for t in txs if t.note in ("tiền nhà", "tiền phòng trọ", "học phí con", "tiền điện nước")}
        check(
            results,
            persona,
            "không báo nhầm tiền nhà, học phí",
            not (flagged & bills),
            f"báo nhầm {len(flagged & bills)} khoản",
        )
        if persona == "mua_lon":
            check(results, persona, "phát hiện bữa tiệc 3 triệu", "tiec" in flagged)
            check(results, persona, "phát hiện giao dịch nhập trùng", "trung" in flagged)
        if regular and persona != "mua_lon":
            check(
                results,
                persona,
                "≤ 3 cảnh báo trong 30 ngày với người chi đều",
                len(flagged) <= 3,
                f"{len(flagged)} cảnh báo",
            )
        if persona == "moi_dung":
            check(
                results,
                persona,
                "người mới không bị báo chi tăng đột biến",
                not spikes,
                ", ".join(f"{s.category_id} x{s.ratio}" for s in spikes),
            )

        # gợi ý ngân sách
        rec = budget.recommend(txs, CATEGORIES, NOW)
        sug = rec["suggestions"]
        check(
            results,
            persona,
            "không gợi ý ngân sách 0đ",
            all(s.amount > 0 for s in sug),
            ", ".join(s.category_id for s in sug if s.amount <= 0),
        )
        check(results, persona, "số gợi ý làm tròn 50 nghìn", all(s.amount % 50_000 == 0 for s in sug))
        if persona == "mua_lon":
            self_sug = next((s.amount for s in sug if s.category_id == "self"), 0)
            check(
                results,
                persona,
                "laptop 25 triệu không đẩy ngân sách Bản thân",
                self_sug < 2_000_000,
                f"gợi ý {self_sug:,.0f}",
            )
        plan = rec["plan"]
        if plan:
            check(
                results,
                persona,
                "vượt thu nhập thì phải cảnh báo, không hứa tiết kiệm",
                rec["total"] <= plan["income"] or (plan.get("warning") and plan["savings"] == 0),
                f"{rec['total']:,.0f} / thu nhập {plan['income']:,.0f}",
            )
        if persona in ("moi_dung", "it_du_lieu"):
            check(results, persona, "chưa đủ một tháng thì không gợi ý", not sug, f"{len(sug)} gợi ý")
        if persona == "tu_do":
            check(
                results,
                persona,
                "thu nhập thất thường vẫn có kế hoạch",
                plan is not None and plan["income"] > 0,
                f"{plan}",
            )

        # thói quen theo buổi và cuối tuần
        h = kit.spending_habits(days=90)
        if regular and h["count"]:
            since = NOW - timedelta(days=90)
            last = [t for t in txs if t.kind == "expense" and t.date >= since]
            morning = sum(t.amount for t in last if 5 <= t.date.hour < 11) / sum(t.amount for t in last)
            got = next((x["share"] for x in h["by_part_of_day"] if x["part"] == "sáng"), 0)
            check(
                results,
                persona,
                "tỷ lệ chi buổi sáng khớp cộng tay",
                abs(got - morning) < 0.01,
                f"{got:.3f} / {morning:.3f}",
            )
    failed = [r for r in results if not r["ok"]]
    return {"checks": len(results), "passed": len(results) - len(failed), "failed": failed}


def main() -> None:
    report = evaluate()
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
