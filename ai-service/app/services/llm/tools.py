from __future__ import annotations

import calendar
import re
import statistics
from collections.abc import Callable
from datetime import date, datetime, timedelta
from typing import Any

import httpx

from app.nlp.text import fold
from app.schemas.common import EXPENSE_KINDS, INCOME_KINDS, LabeledText
from app.schemas.finance import FinanceSnapshot
from app.services import anomaly, budget, forecaster
from app.services.parser import get_parser

from .datasource import MemorySource, TxSource

DAY_PARTS = [("sáng", 5, 11), ("trưa", 11, 14), ("chiều", 14, 18), ("tối", 18, 23), ("khuya", 23, 5)]
WEEKDAYS = ["Thứ 2", "Thứ 3", "Thứ 4", "Thứ 5", "Thứ 6", "Thứ 7", "Chủ nhật"]


GENERAL_SPENDING = {"", "tat ca", "chi tieu", "chi", "tieu", "moi thu", "tong chi", "tong chi tieu"}


def _vnd_text(x: float) -> str:
    return f"{round(x):,}đ".replace(",", ".")


def _thousand(x: float) -> int:
    # số tiết kiệm là ước tính nên làm tròn nghìn cho dễ đọc
    return int(round(x, -3))


DEBT_OUT = {"lend": 1, "collect": -1}
DEBT_IN = {"borrow": 1, "repay": -1}

TOOL_SPECS: list[dict[str, Any]] = [
    {
        "name": "get_overview",
        "description": "Tổng quan: số dư các ví, thu/chi tháng này và tháng trước, số giao dịch.",
        "input_schema": {"type": "object", "properties": {}},
    },
    {
        "name": "get_category_spending",
        "description": "Chi tiêu (hoặc thu nhập) theo danh mục trong một khoảng thời gian.",
        "input_schema": {
            "type": "object",
            "properties": {
                "period": {
                    "type": "string",
                    "enum": ["this_month", "last_month", "last_30_days", "this_year", "last_year", "custom"],
                },
                "start": {"type": "string", "description": "YYYY-MM-DD khi period=custom"},
                "end": {"type": "string", "description": "YYYY-MM-DD (bao gồm) khi period=custom"},
                "income": {"type": "boolean", "description": "true để xem thu nhập"},
                "category": {"type": "string", "description": "Tên danh mục cụ thể người dùng hỏi (tùy chọn)"},
            },
            "required": ["period"],
        },
    },
    {
        "name": "spending_trend",
        "description": "So sánh thu chi các tháng gần nhất theo từng danh mục, kèm nhận xét so sánh, đánh giá và dự "
        "đoán đã tính sẵn. Bảng và biểu đồ được hiển thị cho người dùng dưới câu trả lời.",
        "input_schema": {
            "type": "object",
            "properties": {
                "months": {"type": "integer", "description": "Số tháng tính cả tháng này, 3..12, mặc định 3"},
                "year": {"type": "integer", "description": "Xem 12 tháng của một năm cụ thể, ví dụ 2020 (tùy chọn)"},
            },
        },
    },
    {
        "name": "get_period_summary",
        "description": "Tổng hợp thu chi trong một khoảng thời gian bất kỳ (kể cả nhiều năm trước): tổng thu, tổng chi, số "
        "giao dịch, chi theo danh mục, các khoản chi lớn nhất. Dùng cho câu hỏi về một năm, tháng, quý hay khoảng ngày cụ thể.",
        "input_schema": {
            "type": "object",
            "properties": {
                "start": {"type": "string", "description": "YYYY-MM-DD, ngày đầu (bao gồm)"},
                "end": {"type": "string", "description": "YYYY-MM-DD, ngày cuối (bao gồm)"},
            },
            "required": ["start", "end"],
        },
    },
    {
        "name": "recurring_expenses",
        "description": "Các khoản chi lặp lại đều đặn tự nhận ra từ lịch sử (tiền nhà, Netflix, 4G, học phí...): số tiền, "
        "hằng tuần hay hằng tháng, ngày đến hạn lần tới, tổng phải chi mỗi tháng. Kèm đề xuất nhắc trước 1 ngày.",
        "input_schema": {"type": "object", "properties": {}},
    },
    {
        "name": "spending_alerts",
        "description": "Các cảnh báo chi tiêu đã tính sẵn: ngân sách vượt hoặc sắp vượt, dự kiến vượt ngân sách tổng hay "
        "thu nhập, danh mục tăng đột biến, khoản chi lạ, hôm nay chi quá mức nên chi.",
        "input_schema": {"type": "object", "properties": {}},
    },
    {
        "name": "forecast_month",
        "description": "Dự báo tổng chi cuối tháng này (kèm khoảng tin cậy) và tháng sau.",
        "input_schema": {"type": "object", "properties": {}},
    },
    {
        "name": "get_spending_allowance",
        "description": "Gợi ý mức được chi mỗi ngày từ nay đến cuối tháng để giữ ngân sách / mục tiêu tiết kiệm, "
        "kèm số đã chi hôm nay và các ngân sách danh mục sắp hết.",
        "input_schema": {"type": "object", "properties": {}},
    },
    {
        "name": "find_transactions",
        "description": "Tìm giao dịch theo từ khóa và/hoặc khoảng thời gian. Danh sách kết quả được hiển thị "
        "cho người dùng dưới câu trả lời.",
        "input_schema": {
            "type": "object",
            "properties": {
                "query": {"type": "string"},
                "days": {"type": "integer", "description": "Số ngày gần nhất, mặc định 30"},
                "start": {"type": "string", "description": "YYYY-MM-DD, tìm từ ngày này (tùy chọn)"},
                "end": {"type": "string", "description": "YYYY-MM-DD, tìm đến hết ngày này (tùy chọn)"},
                "limit": {"type": "integer"},
            },
        },
    },
    {
        "name": "get_budget_status",
        "description": "Tình trạng các ngân sách tháng này: hạn mức, đã dùng, còn lại, dự kiến dùng đến cuối tháng "
        "theo tốc độ chi hiện tại và có sẽ vượt không.",
        "input_schema": {"type": "object", "properties": {}},
    },
    {
        "name": "get_debts",
        "description": "Các khoản cho vay / đi vay còn dư nợ theo từng người, kèm ngày vay và hạn trả.",
        "input_schema": {"type": "object", "properties": {}},
    },
    {
        "name": "get_anomalies",
        "description": "Giao dịch bất thường và danh mục tăng đột biến trong 30 ngày.",
        "input_schema": {"type": "object", "properties": {}},
    },
    {
        "name": "recommend_budgets",
        "description": "Gợi ý ngân sách tháng cho từng danh mục dựa trên lịch sử.",
        "input_schema": {
            "type": "object",
            "properties": {
                "savings_rate": {"type": "number", "description": "Tỷ lệ tiết kiệm mục tiêu 0..0.6, mặc định 0.2"}
            },
        },
    },
    {
        "name": "spending_habits",
        "description": "Thói quen chi tiêu theo buổi trong ngày và thứ trong tuần (sáng/trưa/chiều/tối, ngày thường so với "
        "cuối tuần), có thể lọc theo từ khóa hoặc danh mục. Trả về số liệu và các nhận xét đã tính sẵn.",
        "input_schema": {
            "type": "object",
            "properties": {
                "query": {"type": "string", "description": "Từ khóa hoặc tên danh mục, ví dụ 'cà phê' (tùy chọn)"},
                "days": {"type": "integer", "description": "Số ngày gần nhất để xét, mặc định 90"},
            },
        },
    },
    {
        "name": "simulate_saving",
        "description": "Mô phỏng tiền tiết kiệm tiềm năng khi bớt một khoản chi (theo từ khóa như 'trà sữa' hoặc tên "
        "danh mục): giảm theo phần trăm và giảm số lần mua mỗi tháng. Số liệu do hệ thống tính từ lịch sử 30 ngày; "
        "đây là khoản tiềm năng, không phải tiền đã tiết kiệm.",
        "input_schema": {
            "type": "object",
            "properties": {
                "query": {"type": "string", "description": "Từ khóa khoản chi, ví dụ 'trà sữa', 'cà phê', 'Ăn uống'"},
                "reduce_percent": {"type": "number", "description": "Mức giảm muốn thử, 1..90 (tùy chọn)"},
                "target_times": {"type": "integer", "description": "Số lần mua mỗi tháng muốn giữ lại (tùy chọn)"},
                "stop": {"type": "boolean", "description": "true khi người dùng muốn bỏ hẳn khoản này"},
            },
            "required": ["query"],
        },
    },
    {
        "name": "recent_expenses",
        "description": "Các khoản chi vừa ghi gần nhất (mới nhất trước). Có after_amount thì lấy các khoản ghi sau "
        "khoản có số tiền đó, ví dụ 'sau khoản 100k tôi chi gì'.",
        "input_schema": {
            "type": "object",
            "properties": {
                "limit": {"type": "integer", "description": "Số khoản, mặc định 5"},
                "after_amount": {"type": "number", "description": "Số tiền của khoản làm mốc (tùy chọn)"},
            },
        },
    },
    {
        "name": "compare_with_last_month",
        "description": "So chi tiêu từ đầu tháng đến nay với cùng số ngày của tháng trước, kèm các danh mục tăng / "
        "giảm nhiều nhất (lý do chênh lệch).",
        "input_schema": {"type": "object", "properties": {}},
    },
    {
        "name": "savings_goal",
        "description": "Lập kế hoạch để dành một số tiền mỗi tháng: mức đang để dành trung bình 3 tháng gần đây, "
        "còn thiếu bao nhiêu và nên bớt danh mục nào, bao nhiêu.",
        "input_schema": {
            "type": "object",
            "properties": {"monthly_target": {"type": "number", "description": "Số tiền muốn để dành mỗi tháng"}},
            "required": ["monthly_target"],
        },
    },
    {
        "name": "propose_transaction",
        "description": "Đề xuất ghi một giao dịch từ mô tả tự nhiên (ví dụ 'ăn phở 45k sáng nay'). Người dùng sẽ xác nhận.",
        "input_schema": {"type": "object", "properties": {"text": {"type": "string"}}, "required": ["text"]},
    },
    {
        "name": "propose_budget",
        "description": "Đề xuất đặt ngân sách tháng cho một danh mục. Người dùng sẽ xác nhận.",
        "input_schema": {
            "type": "object",
            "properties": {"category_id": {"type": "string"}, "amount": {"type": "number"}},
            "required": ["category_id", "amount"],
        },
    },
]


class FinanceToolkit:
    def __init__(self, snapshot: FinanceSnapshot, source: TxSource | None = None):
        self.s = snapshot
        self.src = source or MemorySource(snapshot)
        self.now = snapshot.resolved_now()
        self.names = snapshot.category_names()
        self.spend_names = [c.name for c in snapshot.categories if not c.income]
        self.actions: list[dict[str, Any]] = []
        self.handlers: dict[str, Callable[..., Any]] = {
            spec["name"]: getattr(self, spec["name"]) for spec in TOOL_SPECS
        }

    def call(self, name: str, args: dict[str, Any] | None) -> Any:
        handler = self.handlers.get(name)
        if handler is None:
            return {"error": f"Không có công cụ {name}"}
        # tham số sai thì báo lại để AI tự sửa
        try:
            return handler(**(args or {}))
        except (TypeError, ValueError) as exc:
            return {"error": f"Tham số không hợp lệ: {exc}"}
        except httpx.HTTPError:
            return {"error": "Chưa tra được dữ liệu, thử lại sau."}

    def _show(self, key: str, title: str, chart: dict, **extra: Any) -> None:
        # mỗi công cụ một thẻ biểu đồ, gọi lại thì thay thẻ cũ
        self.actions = [a for a in self.actions if a.get("data", {}).get("key") != key]
        self.actions.append(
            {
                "type": "show_report",
                "data": {
                    "key": key,
                    "title": title,
                    "chart": chart,
                    **{k: v for k, v in extra.items() if v is not None},
                },
            }
        )

    def _local(self, d: datetime) -> datetime:
        if d.tzinfo is None and self.now.tzinfo is not None:
            return d.replace(tzinfo=self.now.tzinfo)
        return d.astimezone(self.now.tzinfo) if self.now.tzinfo else d

    def _range(self, period: str, start: str | None = None, end: str | None = None) -> tuple[datetime, datetime]:
        today = self.now.replace(hour=0, minute=0, second=0, microsecond=0)
        ms = today.replace(day=1)
        if period == "last_month":
            pe = ms
            return (ms - timedelta(days=1)).replace(day=1), pe
        if period == "last_30_days":
            return today - timedelta(days=29), today + timedelta(days=1)
        if period == "this_year":
            return today.replace(month=1, day=1), today + timedelta(days=1)
        if period == "last_year":
            return today.replace(year=today.year - 1, month=1, day=1), today.replace(month=1, day=1)
        if period == "custom" and start:
            s = datetime.fromisoformat(start).replace(tzinfo=self.now.tzinfo)
            e = (
                datetime.fromisoformat(end).replace(tzinfo=self.now.tzinfo) + timedelta(days=1)
                if end
                else today + timedelta(days=1)
            )
            return s, e
        return ms, today + timedelta(days=1)

    def _sum(self, s: datetime, e: datetime, kinds: set[str]) -> float:
        return sum(r["amount"] for r in self.src.totals(s, e, kinds))

    def _since(self, days: int, kinds: set[str] | None = None, query: str | None = None) -> list:
        # công cụ phân tích chỉ lấy đúng khoảng ngày nó xét, không tải cả lịch sử
        return self.src.fetch(self.now - timedelta(days=days), None, kinds, query=query)

    def data_range(self) -> dict:
        return self.src.span()

    def get_period_summary(self, start: str, end: str) -> dict:
        s, e = self._range("custom", start, end)
        c = self._categories(s, e)
        income = round(self._sum(s, e, INCOME_KINDS))
        count = sum(r["count"] for r in self.src.totals(s, e))
        big = self.src.fetch(s, e, EXPENSE_KINDS, order="amount_desc", limit=5)
        out = {
            "from": c["from"],
            "to": c["to"],
            "income": income,
            "expense": c["total"],
            "net": income - c["total"],
            "count": count,
            "categories": c["categories"][:8],
            "largest_expenses": [
                {
                    "date": self._local(t.date).date().isoformat(),
                    "amount": round(t.amount),
                    "category": self.names.get(t.categoryId or "", "Khác"),
                    "note": t.note[:60],
                }
                for t in big
            ],
            # để AI biết người dùng có dữ liệu từ khi nào, không trả lời bừa là "không có dữ liệu"
            "data_range": self.data_range(),
        }
        rows = [(x["name"], x["amount"]) for x in c["categories"]]
        if rows:
            top = rows[:5] + ([("Khác", sum(v for _, v in rows[5:]))] if len(rows) > 5 else [])
            self._show(
                "period",
                f"Cơ cấu chi {s:%d/%m/%Y} - {(e - timedelta(days=1)):%d/%m/%Y}",
                {"type": "pie", "labels": [k for k, _ in top], "values": [v for _, v in top]},
                note=f"Thu {_vnd_text(income)}, chi {_vnd_text(c['total'])}, {count} giao dịch.",
            )
        return out

    def get_overview(self) -> dict:
        ms, me = self._range("this_month")
        ls, le = self._range("last_month")
        expense = self._sum(ms, me, EXPENSE_KINDS)
        return {
            "today": self.now.date().isoformat(),
            "currency": self.s.currency,
            "wallets": [{"name": w.name, "balance": round(w.balance), "savings": w.savings} for w in self.s.wallets],
            "total_balance": round(sum(w.balance for w in self.s.wallets)),
            "this_month": {
                "income": round(self._sum(ms, me, INCOME_KINDS)),
                "expense": round(expense),
                # số đã chi thật, khác với mức nên chi của get_spending_allowance
                "days_passed": self.now.day,
                "daily_average_spent": round(expense / self.now.day),
            },
            "last_month": {
                "income": round(self._sum(ls, le, INCOME_KINDS)),
                "expense": round(self._sum(ls, le, EXPENSE_KINDS)),
            },
            "transaction_count": self.data_range()["transaction_count"],
            "data_range": self.data_range(),
        }

    def get_category_spending(
        self,
        period: str = "this_month",
        start: str | None = None,
        end: str | None = None,
        income: bool = False,
        category: str | None = None,
    ) -> dict:
        s, e = self._range(period, start, end)
        out = self._categories(s, e, income)
        rows = [(c["name"], c["amount"]) for c in out["categories"]]
        if category and category.strip():
            q = fold(category).strip()
            matched = [(k, v) for k, v in rows if q in fold(k) or fold(k) in q]
            out["requested_category"] = category.strip()
            out["requested_amount"] = round(sum(v for _, v in matched))
            out["requested_found"] = bool(matched)
        elif rows:
            top = rows[:5] + ([("Khác", sum(v for _, v in rows[5:]))] if len(rows) > 5 else [])
            self._show(
                "categories",
                f"Cơ cấu {'thu' if income else 'chi'} {out['from'][8:10]}/{out['from'][5:7]} - {out['to'][8:10]}/{out['to'][5:7]}",
                {"type": "pie", "labels": [k for k, _ in top], "values": [v for _, v in top]},
            )
        return out

    def _categories(self, s: datetime, e: datetime, income: bool = False) -> dict:
        kinds = INCOME_KINDS if income else EXPENSE_KINDS
        totals: dict[str, float] = {}
        items: dict[str, dict[str, float]] = {}
        for r in self.src.totals(s, e, kinds, by=("categoryId", "note")):
            key = self.names.get(r["categoryId"] or "", "Khác")
            totals[key] = totals.get(key, 0.0) + r["amount"]
            if r["note"]:
                items.setdefault(key, {})[r["note"]] = items.get(key, {}).get(r["note"], 0.0) + r["amount"]
        total = sum(totals.values())
        rows = sorted(totals.items(), key=lambda x: -x[1])
        return {
            "from": s.date().isoformat(),
            "to": (e - timedelta(days=1)).date().isoformat(),
            "total": round(total),
            "categories": [
                {
                    "name": k,
                    "amount": round(v),
                    "share": round(v / total, 3) if total else 0,
                    # để trả lời "chi cho những gì" mà không phải tìm thêm
                    "top_items": [
                        {"note": n, "amount": round(a)}
                        for n, a in sorted(items.get(k, {}).items(), key=lambda x: -x[1])[:3]
                    ],
                }
                for k, v in rows
            ],
        }

    def spending_trend(self, months: int = 3, year: int | None = None) -> dict:
        n = max(3, min(int(months), 12))
        today = self.now.replace(hour=0, minute=0, second=0, microsecond=0)
        past = bool(year) and int(year) < today.year
        if past:
            # năm đã qua: đủ 12 tháng, tháng cuối là tháng 12 trọn vẹn
            n = 12
            today = today.replace(year=int(year), month=12, day=31)
        elif year and int(year) == today.year:
            n = max(3, today.month)
        starts = [today.replace(day=1)]
        while len(starts) < n:
            starts.insert(0, (starts[0] - timedelta(days=1)).replace(day=1))
        # cả bảng chỉ cần một truy vấn cộng theo tháng và danh mục
        agg = self.src.totals(
            starts[0], today + timedelta(days=1), EXPENSE_KINDS | INCOME_KINDS, by=("month", "kind", "categoryId")
        )
        rows = []
        for s in starts:
            cats: dict[str, float] = {}
            income = 0.0
            for r in agg:
                if r["month"] != f"{s:%Y-%m}":
                    continue
                if r["kind"] in INCOME_KINDS:
                    income += r["amount"]
                else:
                    name = self.names.get(r["categoryId"] or "", "Khác")
                    cats[name] = cats.get(name, 0.0) + r["amount"]
            rows.append(
                {
                    "month": f"T{s.month}/{s.year}",
                    "income": round(income),
                    "expense": round(sum(cats.values())),
                    "categories": {k: round(v) for k, v in sorted(cats.items(), key=lambda x: -x[1])},
                }
            )
        if not any(r["expense"] or r["income"] for r in rows):
            where = f"năm {year}" if year else f"{n} tháng gần đây"
            return {"note": f"Chưa có giao dịch nào trong {where} để so sánh.", "data_range": self.data_range()}

        full = rows if past else rows[:-1]
        prev, last, cur = full[-2], full[-1], rows[-1]
        projected = 0 if past else _thousand(self._forecast().projected)
        average = _thousand(sum(r["expense"] for r in full) / len(full))

        def pct(a: float, b: float) -> int | None:
            return round((a - b) / b * 100) if b else None

        def change(a: float, b: float) -> str:
            p = pct(a, b)
            return "mới" if p is None and a else "—" if p is None else f"{p:+d}%"

        names = set(prev["categories"]) | set(last["categories"])
        moves = sorted(
            ((k, prev["categories"].get(k, 0), last["categories"].get(k, 0)) for k in names), key=lambda x: x[2] - x[1]
        )
        compare = [
            f"{last['month']} chi {_vnd_text(last['expense'])}, "
            + (
                f"{'tăng' if last['expense'] >= prev['expense'] else 'giảm'} "
                f"{abs(pct(last['expense'], prev['expense']))}% so với {prev['month']} ({_vnd_text(prev['expense'])})."
                if prev["expense"]
                else f"{prev['month']} chưa có khoản chi nào."
            ),
        ]
        if past:
            hi = max(rows, key=lambda r: r["expense"])
            compare.append(
                f"Cả năm {year} thu {_vnd_text(sum(r['income'] for r in rows))}, "
                f"chi {_vnd_text(sum(r['expense'] for r in rows))}; chi nhiều nhất {hi['month']} ({_vnd_text(hi['expense'])})."
            )
        else:
            compare.append(f"{cur['month']} đến hôm nay đã chi {_vnd_text(cur['expense'])}.")
        if moves and moves[-1][2] > moves[-1][1]:
            k, a, b = moves[-1]
            compare.append(f"{k} tăng nhiều nhất: {_vnd_text(a)} → {_vnd_text(b)}.")
        if moves and moves[0][2] < moves[0][1]:
            k, a, b = moves[0]
            compare.append(f"{k} giảm nhiều nhất: {_vnd_text(a)} → {_vnd_text(b)}.")

        assess = []
        p = pct(last["expense"], prev["expense"])
        if p is not None:
            assess.append(
                "Chi tiêu ổn định (lệch dưới 10%)."
                if abs(p) < 10
                else f"Chi tiêu đang {'tăng' if p > 0 else 'giảm'} rõ ({p:+d}%)."
            )
        if last["income"]:
            rate = (last["income"] - last["expense"]) / last["income"]
            assess.append(
                f"{last['month']} chi vượt thu {_vnd_text(last['expense'] - last['income'])}, cần cắt giảm."
                if rate < 0
                else f"{last['month']} để dành được {round(rate * 100)}% thu nhập"
                + (", tốt." if rate >= 0.2 else ", nên cố đạt 20%.")
            )
        spikes = [(k, a, b) for k, a, b in moves if a and b > a * 1.3 and b - a >= 100_000]
        if spikes:
            assess.append("Cần xem lại: " + ", ".join(k for k, _, _ in spikes[-3:]) + " tăng trên 30%.")

        predict = (
            []
            if past
            else [
                f"Dự kiến {cur['month']} chi khoảng {_vnd_text(projected)}"
                + (
                    f", {'cao' if projected > average else 'thấp'} hơn trung bình các tháng trước "
                    f"({_vnd_text(average)}) {abs(pct(projected, average))}%."
                    if average
                    else "."
                )
            ]
        )

        top = sorted(
            {k for r in rows for k in r["categories"]}, key=lambda k: -sum(r["categories"].get(k, 0) for r in rows)
        )
        labels = [r["month"].split("/")[0] for r in rows]
        self._show(
            "trend",
            f"Thu chi năm {year}" if year else f"Thu chi {n} tháng gần nhất",
            {
                "type": "bar",
                "labels": labels,
                "series": [
                    {"name": "Thu", "values": [r["income"] for r in rows]},
                    {"name": "Chi", "values": [r["expense"] for r in rows]},
                ],
            },
            columns=["Danh mục", *labels, f"{last['month'].split('/')[0]} so {prev['month'].split('/')[0]}"],
            rows=[
                [
                    k,
                    *[r["categories"].get(k, 0) for r in rows],
                    change(last["categories"].get(k, 0), prev["categories"].get(k, 0)),
                ]
                for k in top[:5]
            ]
            + [
                ["Tổng chi", *[r["expense"] for r in rows], change(last["expense"], prev["expense"])],
                ["Thu nhập", *[r["income"] for r in rows], change(last["income"], prev["income"])],
            ],
            note=None if past else f"{labels[-1]} tính đến {today:%d/%m}, dự kiến cả tháng {_vnd_text(projected)}.",
        )
        return {
            "months": rows,
            "average_full_month_expense": average,
            "projected_this_month": projected,
            "compare": compare,
            "assess": assess,
            "predict": predict,
        }

    def spending_alerts(self) -> dict:
        alerts: list[dict[str, str]] = []
        b = self.get_budget_status()
        for x in b["budgets"]:
            if x["status"] == "over":
                alerts.append(
                    {"level": "danger", "text": f"{x['category']} đã vượt ngân sách {_vnd_text(-x['remaining'])}."}
                )
            elif x["status"] == "at_risk" or x["will_exceed"]:
                alerts.append(
                    {
                        "level": "warning",
                        "text": f"{x['category']} đã dùng {round(x['used'] / x['limit'] * 100)}% ngân sách "
                        f"khi tháng mới qua {round(b['month_progress'] * 100)}%.",
                    }
                )
        f = self._forecast()
        total = next((x for x in b["budgets"] if x["category"] == "Tổng"), None)
        ms, me = self._range("this_month")
        income = self._sum(ms, me, INCOME_KINDS)
        if total and f.projected > total["limit"]:
            alerts.append(
                {
                    "level": "danger",
                    "text": f"Dự kiến cả tháng chi {_vnd_text(f.projected)}, vượt ngân sách tổng {_vnd_text(total['limit'])}.",
                }
            )
        elif income and f.projected > income:
            alerts.append(
                {
                    "level": "danger",
                    "text": f"Dự kiến cả tháng chi {_vnd_text(f.projected)}, vượt thu nhập tháng này {_vnd_text(income)}.",
                }
            )
        a = self.get_anomalies()
        for sp in a["category_spikes"][:2]:
            alerts.append(
                {
                    "level": "warning",
                    "text": f"{sp['category']} 30 ngày qua chi {_vnd_text(sp['last_30_days'])}, "
                    f"gấp {str(sp['ratio']).replace('.', ',')} lần mức thường.",
                }
            )
        for x in a["anomalies"][:2]:
            alerts.append(
                {"level": "info", "text": f"Khoản lạ ngày {x['date']}: {_vnd_text(x['amount'])} {x['note']}."}
            )
        al = self.get_spending_allowance()
        if al["left_today"] is not None and al["left_today"] < 0:
            alerts.append(
                {
                    "level": "warning",
                    "text": f"Hôm nay đã chi {_vnd_text(al['spent_today'])}, quá mức nên chi "
                    f"{_vnd_text(al['daily_allowance'])}/ngày.",
                }
            )
        for x in self._recurring():
            if x["days_until"] <= 3:
                when = "hôm nay" if x["days_until"] == 0 else f"còn {x['days_until']} ngày"
                alerts.append({"level": "info", "text": f"Sắp đến hạn {x['name']} {_vnd_text(x['amount'])} ({when})."})
        today = self.now.date()
        d = self.get_debts()
        for mine, rows in ((True, d["others_owe_me"]), (False, d["i_owe_others"])):
            for p in rows:
                for x in p["loans"]:
                    if not x["due_date"]:
                        continue
                    days = (date.fromisoformat(x["due_date"]) - today).days
                    if days > 3:
                        continue
                    when = f"quá hạn {-days} ngày" if days < 0 else "hôm nay" if days == 0 else f"còn {days} ngày"
                    what = f"thu nợ {p['person']}" if mine else f"trả nợ {p['person']}"
                    alerts.append(
                        {
                            "level": "warning" if days < 0 else "info",
                            "text": f"Đến hạn {what} {_vnd_text(x['remaining'])} ({when}).",
                        }
                    )
        order = {"danger": 0, "warning": 1, "info": 2}
        alerts.sort(key=lambda x: order[x["level"]])
        return {"count": len(alerts), "alerts": alerts}

    def _forecast(self):
        # dự báo xét 90 ngày và 3 tháng trước, lấy dư một chút
        return forecaster.forecast_month(self._since(130), self.now)

    def _recurring(self) -> list[dict]:
        groups: dict[str, list] = {}
        for t in self._since(400, EXPENSE_KINDS):
            key = " ".join(fold(t.note).split())[:40] or f"#{t.categoryId}"
            groups.setdefault(key, []).append(t)
        today = self.now.date()
        out = []
        for txs in groups.values():
            if len(txs) < 3:
                continue
            txs.sort(key=lambda t: t.date)
            days = [self._local(t.date).date() for t in txs]
            gaps = [(b - a).days for a, b in zip(days, days[1:], strict=False)]
            gap = statistics.median(gaps)
            monthly = 26 <= gap <= 35
            if not monthly and not 6 <= gap <= 8:
                continue
            # khoảng cách hay số tiền thất thường thì là chi tiêu thường ngày, không phải khoản cố định
            if sum(abs(g - gap) <= (5 if monthly else 1) for g in gaps) < 0.75 * len(gaps):
                continue
            amounts = [t.amount for t in txs[-6:]]
            amount = statistics.median(amounts)
            if amount <= 0 or max(abs(a - amount) for a in amounts) > 0.2 * amount:
                continue
            period = 31 if monthly else 7
            # lâu rồi không thấy nữa thì coi như đã ngừng (hủy gói, chuyển nhà...)
            if (today - days[-1]).days > period * 1.5:
                continue
            nxt, k = days[-1], 0
            while nxt < today:
                k += 1
                if monthly:
                    m = days[-1].month - 1 + k
                    y = days[-1].year + m // 12
                    nxt = days[-1].replace(
                        year=y, month=m % 12 + 1, day=min(days[-1].day, calendar.monthrange(y, m % 12 + 1)[1])
                    )
                else:
                    nxt = days[-1] + timedelta(days=7 * k)
            last = txs[-1]
            out.append(
                {
                    "name": last.note.strip() or self.names.get(last.categoryId or "", "Khác"),
                    "category": self.names.get(last.categoryId or "", "Khác"),
                    "amount": _thousand(amount),
                    "repeat": "hằng tháng" if monthly else "hằng tuần",
                    "times": len(txs),
                    "last": days[-1].isoformat(),
                    "next": nxt.isoformat(),
                    "days_until": (nxt - today).days,
                    "per_month": _thousand(amount if monthly else amount * 52 / 12),
                }
            )
        return sorted(out, key=lambda x: x["next"])

    def recurring_expenses(self) -> dict:
        items = self._recurring()
        if not items:
            return {"note": "Chưa thấy khoản chi nào lặp lại đều đặn (cần ít nhất 3 lần cùng số tiền, cách đều nhau)."}
        total = sum(x["per_month"] for x in items)
        self._show(
            "recurring",
            "Khoản chi định kỳ mỗi tháng",
            {
                "type": "bar",
                "labels": [x["name"] for x in items],
                "series": [{"name": "Mỗi tháng", "values": [x["per_month"] for x in items]}],
            },
            columns=["Khoản", "Số tiền", "Lặp lại", "Lần tới"],
            rows=[[x["name"], x["amount"], x["repeat"], x["next"][8:10] + "/" + x["next"][5:7]] for x in items],
            note=f"Tổng khoảng {_vnd_text(total)} mỗi tháng.",
        )
        # nhắc trước một ngày cho các khoản sắp đến hạn, người dùng bấm Xác nhận mới tạo
        for x in [x for x in items if x["days_until"] <= 10][:3]:
            due = datetime.fromisoformat(x["next"]).replace(hour=9, tzinfo=self.now.tzinfo)
            at = due - timedelta(days=1)
            if at <= self.now:
                at = due if due > self.now else None
            if at:
                self.actions.append(
                    {
                        "type": "create_reminder",
                        "data": {
                            "title": f"Sắp đến hạn {x['name']} {_vnd_text(x['amount'])}",
                            "at": at.isoformat(),
                            "repeat": "monthly" if x["repeat"] == "hằng tháng" else "weekly",
                        },
                    }
                )
        return {
            "items": items,
            "total_per_month": total,
            "due_within_7_days": [x["name"] for x in items if x["days_until"] <= 7],
        }

    def forecast_month(self) -> dict:
        f = self._forecast()
        ms, me = self._range("this_month")
        ls, le = self._range("last_month")
        days = calendar.monthrange(self.now.year, self.now.month)[1]
        spent = self.src.fetch(ls, me, EXPENSE_KINDS)

        def running(start: datetime, end: datetime, n: int) -> list[float]:
            daily = [0.0] * n
            for t in spent:
                d = self._local(t.date)
                if start <= d < end and d.day <= n:
                    daily[d.day - 1] += t.amount
            out, acc = [], 0.0
            for v in daily:
                acc += v
                out.append(round(acc))
            return out

        today = self.now.day
        now_line = running(ms, me, days)[:today]
        last_line = running(ls, le, (le - ls).days)
        step = (f.projected - now_line[-1]) / max(1, days - today)
        self._show(
            "forecast",
            "Chi tiêu cộng dồn trong tháng",
            {
                "type": "line",
                "labels": [str(d) for d in range(1, days + 1)],
                "series": [
                    {"name": "Tháng này", "values": now_line + [None] * (days - today)},
                    {
                        "name": "Dự kiến",
                        "values": [None] * (today - 1)
                        + [round(now_line[-1] + step * i) for i in range(days - today + 1)],
                        "dashed": True,
                    },
                    {"name": "Tháng trước", "values": (last_line + [None] * days)[:days], "dashed": True},
                ],
            },
            note=f"Dự kiến cả tháng {_vnd_text(_thousand(f.projected))}, 80% khả năng trong "
            f"{_vnd_text(_thousand(f.lower))} - {_vnd_text(_thousand(f.upper))}.",
        )
        return {
            "spent_so_far": f.spent,
            # dự báo là ước tính nên làm tròn nghìn
            "projected_month_total": _thousand(f.projected),
            "range_80pct": [_thousand(f.lower), _thousand(f.upper)],
            "days_left": f.days_left,
            "allowed_daily_to_match_projection": f.daily_average,
            "next_month_estimate": _thousand(f.next_month) if f.next_month else f.next_month,
            "method": f.method,
        }

    def find_transactions(
        self, query: str = "", days: int = 30, limit: int = 15, start: str | None = None, end: str | None = None
    ) -> dict:
        if start:
            since, until = self._range("custom", start, end)
        else:
            since, until = self.now - timedelta(days=max(1, min(days, 36500))), self.now + timedelta(days=1)
        limit = max(1, min(limit, 50))
        hits = []
        for t in self.src.fetch(since, until, query=query, limit=limit, order="date_desc", include_excluded=True):
            hits.append(
                {
                    "id": t.id,
                    "date": self._local(t.date).date().isoformat(),
                    "kind": t.kind,
                    "amount": round(t.amount),
                    "category": self.names.get(t.categoryId or ""),
                    "note": t.note[:80],
                }
            )
        if hits:
            self.actions = [a for a in self.actions if a["type"] != "show_transactions"]
            self.actions.append({"type": "show_transactions", "data": {"ids": [h["id"] for h in hits]}})
        return {"count": len(hits), "transactions": hits}

    def recent_expenses(self, limit: int = 5, after_amount: float | None = None) -> dict:
        limit = max(1, min(int(limit or 5), 20))
        rows = self.src.fetch(self.now - timedelta(days=90), None, EXPENSE_KINDS, limit=200, order="date_desc")
        anchor = None
        if after_amount not in (None, ""):
            # mốc là lần gần nhất ghi đúng số tiền đó, các khoản đứng trước nó trong danh sách là ghi sau
            i = next((i for i, t in enumerate(rows) if abs(t.amount - float(after_amount)) < 1), None)
            if i is None:
                return {
                    "count": 0,
                    "note": f"Không thấy khoản chi {_vnd_text(float(after_amount))} nào trong 90 ngày qua.",
                }
            anchor, rows = rows[i], rows[:i]
        show = lambda t: {
            "id": t.id,
            "date": self._local(t.date).date().isoformat(),
            "amount": round(t.amount),
            "category": self.names.get(t.categoryId or "", "Khác"),
            "note": t.note[:80],
        }
        picked = [show(t) for t in rows[:limit]]
        if picked:
            self.actions = [a for a in self.actions if a["type"] != "show_transactions"]
            self.actions.append({"type": "show_transactions", "data": {"ids": [x["id"] for x in picked]}})
        return {
            "count": len(picked),
            "total": round(sum(x["amount"] for x in picked)),
            "after": show(anchor) if anchor else None,
            "expenses": picked,
        }

    def get_spending_allowance(self) -> dict:
        ms, me = self._range("this_month")
        today = self.now.replace(hour=0, minute=0, second=0, microsecond=0)
        days_in_month = calendar.monthrange(self.now.year, self.now.month)[1]
        days_left = days_in_month - self.now.day + 1
        spent = self._sum(ms, me, EXPENSE_KINDS)
        spent_today = self._sum(today, me, EXPENSE_KINDS)
        overall = next((b for b in self.s.budgets if b.categoryId is None and not b.income), None)
        if overall is not None:
            limit, basis = overall.amount, "budget"
        else:
            income = self._sum(ms, me, INCOME_KINDS)
            if not income:
                ls, le = self._range("last_month")
                income = self._sum(ls, le, INCOME_KINDS)
            limit, basis = (income * 0.8, "income_minus_20pct_savings") if income else (None, "none")
        spent_before_today = spent - spent_today
        daily = _thousand(max(0.0, limit - spent_before_today) / days_left) if limit is not None else None
        tight = [x for x in self.get_budget_status()["budgets"] if x["category"] != "Tổng" and x["status"] != "ok"]
        return {
            "basis": basis,
            "month_limit": round(limit) if limit is not None else None,
            "spent_this_month": round(spent),
            "spent_today": round(spent_today),
            "days_left_incl_today": days_left,
            "daily_allowance": daily,
            "left_today": None if daily is None else round(daily - spent_today),
            "tight_budgets": tight,
        }

    def get_budget_status(self) -> dict:
        ms, me = self._range("this_month")
        days_in_month = calendar.monthrange(self.now.year, self.now.month)[1]
        progress = self.now.day / days_in_month
        by_cat = {
            income: {r["categoryId"]: r["amount"] for r in self.src.totals(ms, me, kinds, by=("categoryId",))}
            for income, kinds in ((False, EXPENSE_KINDS), (True, INCOME_KINDS))
        }
        out = []
        for b in self.s.budgets:
            spent = by_cat[b.income]
            used = sum(spent.values()) if b.categoryId is None else spent.get(b.categoryId, 0.0)
            # giữ tốc độ chi như hiện tại thì cuối tháng dùng bao nhiêu; mới vài ngày đầu thì chưa đủ để đoán
            projected = _thousand(used / progress) if not b.income and self.now.day >= 5 else None
            out.append(
                {
                    "category": self.names.get(b.categoryId or "", "Tổng"),
                    "limit": round(b.amount),
                    "used": round(used),
                    "remaining": round(b.amount - used),
                    "status": "over"
                    if used > b.amount
                    else ("at_risk" if b.amount and used / b.amount > progress + 0.1 else "ok"),
                    "projected_month_end": projected,
                    "will_exceed": bool(projected and used <= b.amount < projected),
                }
            )
        spend = [x for x, b in zip(out, self.s.budgets, strict=True) if not b.income]
        if spend:
            self._show(
                "budgets",
                f"Ngân sách tháng {self.now.month} (đã qua {round(progress * 100)}% tháng)",
                {
                    "type": "progress",
                    "items": [{"label": x["category"], "used": x["used"], "limit": x["limit"]} for x in spend],
                },
            )
        return {"month_progress": round(progress, 2), "budgets": out}

    def get_debts(self) -> dict:
        people = {p.id: p.name for p in self.s.people}
        signs = DEBT_OUT | DEBT_IN
        loans: dict[tuple[bool, str], list[dict]] = {}
        for t in self.src.fetch(None, None, set(signs), include_excluded=True):
            book = loans.setdefault((t.kind in DEBT_OUT, t.personId or "_"), [])
            if signs[t.kind] > 0:
                due = self._local(t.dueDate).date().isoformat() if t.dueDate else None
                book.append({"date": self._local(t.date).date().isoformat(), "remaining": t.amount, "due_date": due})
                continue
            # trả dần thì trừ vào khoản vay cũ nhất, khoản còn lại cho biết nợ từ ngày nào
            pay = t.amount
            for x in book:
                take = min(pay, x["remaining"])
                x["remaining"] -= take
                pay -= take

        def fmt(out_side: bool) -> list[dict]:
            rows = []
            for (side, pid), book in loans.items():
                left = [x for x in book if x["remaining"] > 0.5]
                if side != out_side or not left:
                    continue
                rows.append(
                    {
                        "person": people.get(pid, "Không rõ"),
                        "amount": round(sum(x["remaining"] for x in left)),
                        "since": left[0]["date"],
                        "loans": [{**x, "remaining": round(x["remaining"])} for x in left[:5]],
                    }
                )
            return sorted(rows, key=lambda x: -x["amount"])

        return {"others_owe_me": fmt(True), "i_owe_others": fmt(False)}

    def compare_with_last_month(self) -> dict:
        ms, me = self._range("this_month")
        ls, _ = self._range("last_month")
        # so cùng số ngày, so cả tháng trước với nửa tháng này thì lúc nào cũng thấy "ít hơn"
        le = min(ls + timedelta(days=self.now.day), ms)
        cur, prev = self._categories(ms, me), self._categories(ls, le)
        a = {c["name"]: c["amount"] for c in cur["categories"]}
        b = {c["name"]: c["amount"] for c in prev["categories"]}
        rows = sorted(
            (
                {
                    "category": k,
                    "this_month": a.get(k, 0),
                    "last_month": b.get(k, 0),
                    "change": a.get(k, 0) - b.get(k, 0),
                }
                for k in a | b
            ),
            key=lambda x: -abs(x["change"]),
        )
        diff = cur["total"] - prev["total"]
        return {
            "days_compared": self.now.day,
            "this_month_so_far": cur["total"],
            "last_month_same_days": prev["total"],
            "difference": diff,
            "change_percent": round(diff / prev["total"] * 100) if prev["total"] else None,
            "increased": [x for x in rows if x["change"] > 0][:3],
            "decreased": [x for x in rows if x["change"] < 0][:3],
            "last_month_full": round(self._sum(ls, ms, EXPENSE_KINDS)),
        }

    def savings_goal(self, monthly_target: float) -> dict:
        target = float(monthly_target)
        if target <= 0:
            raise ValueError("monthly_target phải lớn hơn 0")
        end, _ = self._range("this_month")
        start = end
        for _ in range(3):
            start = (start - timedelta(days=1)).replace(day=1)
        # 3 tháng trọn gần nhất, tháng này chưa hết nên không tính
        agg = self.src.totals(start, end, EXPENSE_KINDS | INCOME_KINDS, by=("month", "kind", "categoryId"))
        months = len({r["month"] for r in agg})
        if not months:
            return {"note": "Chưa đủ một tháng trọn dữ liệu để lập kế hoạch để dành."}
        income = sum(r["amount"] for r in agg if r["kind"] in INCOME_KINDS) / months
        cats: dict[str, float] = {}
        for r in agg:
            if r["kind"] not in INCOME_KINDS:
                name = self.names.get(r["categoryId"] or "", "Khác")
                cats[name] = cats.get(name, 0.0) + r["amount"] / months
        expense = sum(cats.values())
        saving = income - expense
        gap = target - saving
        out = {
            "months_used": months,
            "average_income": _thousand(income),
            "average_expense": _thousand(expense),
            "average_saving": _thousand(saving),
            "target": round(target),
            "reached": gap <= 0,
            "gap": _thousand(max(gap, 0)),
            "suggested_cuts": [],
        }
        if gap <= 0:
            return out
        # khoản cố định như tiền nhà khó bớt, chỉ gợi ý bớt các danh mục chi linh hoạt, mỗi mục tối đa 30%
        fixed: dict[str, float] = {}
        for x in self._recurring():
            fixed[x["category"]] = fixed.get(x["category"], 0.0) + x["per_month"]
        left = gap
        for name, avg in sorted(cats.items(), key=lambda x: -x[1]):
            flexible = avg - fixed.get(name, 0.0)
            if left <= 0 or flexible < 50_000:
                continue
            cut = _thousand(min(flexible * 0.3, left))
            if cut <= 0:
                continue
            left -= cut
            out["suggested_cuts"].append(
                {"category": name, "monthly_spending": _thousand(avg), "cut": cut, "new_limit": _thousand(avg - cut)}
            )
        out["still_missing"] = _thousand(max(left, 0))
        return out

    def get_anomalies(self) -> dict:
        # 30 ngày xét và 120 ngày làm mốc so sánh
        txs = self._since(180)
        found, spikes = anomaly.detect(txs, self.now, categories=self.names)
        by_id = {t.id: t for t in txs}
        return {
            "anomalies": [
                {
                    "date": self._local(by_id[a.transaction_id].date).date().isoformat(),
                    "amount": round(by_id[a.transaction_id].amount),
                    "note": by_id[a.transaction_id].note[:60],
                    "reasons": a.reasons,
                }
                for a in found[:8]
            ],
            "category_spikes": [
                {
                    "category": self.names.get(s.category_id, "Khác"),
                    "last_30_days": s.recent,
                    "monthly_baseline": s.baseline,
                    "ratio": s.ratio,
                }
                for s in spikes[:5]
            ],
        }

    def recommend_budgets(self, savings_rate: float = 0.2) -> dict:
        # gợi ý dựa trên 6 tháng trước, lấy thêm để biết tháng đầu có đủ dữ liệu không
        r = budget.recommend(
            self._since(250), self.s.categories, self.now, savings_rate=max(0.0, min(0.6, float(savings_rate)))
        )
        if r["suggestions"]:
            ls, le = self._range("last_month")
            last = {c["name"]: c["amount"] for c in self._categories(ls, le)["categories"]}
            names = [self.names.get(x.category_id, "Khác") for x in r["suggestions"][:6]]
            self._show(
                "recommend",
                "Ngân sách gợi ý so với tháng trước",
                {
                    "type": "bar",
                    "labels": names,
                    "series": [
                        {"name": "Tháng trước", "values": [last.get(k, 0) for k in names]},
                        {"name": "Gợi ý", "values": [round(x.amount) for x in r["suggestions"][:6]]},
                    ],
                },
            )
        return {
            "months_of_history": r["months"],
            "total": r["total"],
            "plan_50_30_20": r["plan"],
            "suggestions": [
                {
                    "category_id": s.category_id,
                    "category": self.names.get(s.category_id),
                    "amount": s.amount,
                    "group": s.group,
                    "note": s.note,
                }
                for s in r["suggestions"]
            ],
        }

    def spending_habits(self, query: str | None = None, days: int = 90) -> dict:
        days = max(7, min(int(days or 90), 365))
        since = self.now - timedelta(days=days)
        word = re.compile(rf"\b{re.escape(fold(query).strip())}\b") if query and fold(query).strip() else None
        txs = [
            (self._local(t.date), t)
            for t in self.src.fetch(since, None, EXPENSE_KINDS, query=query)
            if word is None or word.search(fold(f"{t.note} {self.names.get(t.categoryId or '', '')}"))
        ]
        if not txs:
            return {"query": query, "count": 0, "note": "Chưa đủ giao dịch để nhận ra thói quen."}
        total = sum(t.amount for _, t in txs)
        notes: list[str] = []

        # giao dịch nhập không kèm giờ đều nằm ở 00:00, khi đó không xét theo buổi
        timed = [(d, t) for d, t in txs if (d.hour, d.minute) != (0, 0)]
        by_part = []
        if len(timed) >= len(txs) / 2:
            slots = {}
            for d, t in timed:
                name = next(n for n, a, b in DAY_PARTS if a <= d.hour < b or (a > b and (d.hour >= a or d.hour < b)))
                c, s, cats = slots.get(name, (0, 0.0, {}))
                cats[t.categoryId] = cats.get(t.categoryId, 0.0) + t.amount
                slots[name] = (c + 1, s + t.amount, cats)
            timed_total = sum(t.amount for _, t in timed)
            for name, _, _ in DAY_PARTS:
                if name in slots:
                    c, s, cats = slots[name]
                    top = max(cats, key=cats.get)
                    by_part.append(
                        {
                            "part": name,
                            "count": c,
                            "total": round(s),
                            "share": round(s / timed_total, 3),
                            "top_category": self.names.get(top or "", "Khác"),
                        }
                    )
            peak = max(by_part, key=lambda x: x["total"])
            notes.append(
                f"Chi nhiều nhất vào buổi {peak['part']}: {peak['share'] * 100:.0f}% tổng chi, chủ yếu {peak['top_category']}."
            )
        else:
            notes.append("Phần lớn giao dịch không ghi giờ nên chưa xét được theo buổi trong ngày.")

        week = [0.0] * 7
        for d, t in txs:
            week[d.weekday()] += t.amount
        # số lần mỗi thứ xuất hiện trong khoảng xét, để so trung bình mỗi ngày cho công bằng
        seen = [0] * 7
        day = since.date()
        while day <= self.now.date():
            seen[day.weekday()] += 1
            day += timedelta(days=1)
        by_weekday = [
            {"weekday": WEEKDAYS[i], "total": round(week[i]), "per_day": round(week[i] / seen[i]) if seen[i] else 0}
            for i in range(7)
        ]
        weekday_avg = sum(week[:5]) / max(1, sum(seen[:5]))
        weekend_avg = sum(week[5:]) / max(1, sum(seen[5:]))
        top_day = max(by_weekday, key=lambda x: x["per_day"])
        notes.append(
            f"Ngày chi nhiều nhất trong tuần: {top_day['weekday']} (trung bình {top_day['per_day']:,}đ/ngày).".replace(
                ",", "."
            )
        )
        if weekday_avg and weekend_avg > weekday_avg * 1.2:
            notes.append(f"Cuối tuần chi gấp {weekend_avg / weekday_avg:.1f} lần ngày thường.".replace(".", ",", 1))
        elif weekend_avg and weekday_avg > weekend_avg * 1.2:
            notes.append(f"Ngày thường chi gấp {weekday_avg / weekend_avg:.1f} lần cuối tuần.".replace(".", ",", 1))
        self._show(
            "habits",
            f"Trung bình chi mỗi ngày theo thứ ({days} ngày qua)",
            {
                "type": "bar",
                "labels": ["T2", "T3", "T4", "T5", "T6", "T7", "CN"],
                "series": [{"name": "Chi/ngày", "values": [x["per_day"] for x in by_weekday]}],
            },
        )
        return {
            "query": query,
            "period_days": days,
            "count": len(txs),
            "total": round(total),
            "highlights": notes,
            "by_part_of_day": by_part,
            "by_weekday": by_weekday,
            "weekday_avg_per_day": round(weekday_avg),
            "weekend_avg_per_day": round(weekend_avg),
        }

    def simulate_saving(
        self,
        query: str = "",
        reduce_percent: float | None = None,
        target_times: int | None = None,
        days: int = 30,
        stop: bool = False,
    ) -> dict:
        # mô hình nhỏ đôi khi gửi số dạng chuỗi như "20"
        reduce_percent = float(reduce_percent) if reduce_percent not in (None, "") else None
        target_times = int(float(target_times)) if target_times not in (None, "") else None
        since = self.now - timedelta(days=days)
        q = fold(query or "").strip()
        # "giảm chi 20%" không nói khoản nào thì tính trên toàn bộ chi tiêu
        general = q in GENERAL_SPENDING
        # khớp cả từ để "phở" không dính "văn phòng"
        word = re.compile(rf"\b{re.escape(q)}\b")
        hits = [
            t
            for t in self.src.fetch(since, None, EXPENSE_KINDS, query=None if general else query)
            if general or word.search(fold(f"{t.note} {self.names.get(t.categoryId or '', '')}"))
        ]
        label = "tổng chi tiêu" if general else query
        if not hits:
            return {"query": label, "count": 0, "note": f"Không có khoản chi nào khớp '{label}' trong {days} ngày qua."}
        total = sum(t.amount for t in hits)
        times = len(hits)
        avg = total / times
        # quy về một tháng 30 ngày để các phương án so sánh được với nhau
        scale = 30 / days
        monthly, monthly_times = total * scale, times * scale
        # chỉ đưa phương án người dùng hỏi, mô hình nhỏ dễ lấy nhầm số khi có nhiều phương án
        stop = bool(stop) and not general
        if stop:
            percents = []
        elif reduce_percent:
            percents = [round(reduce_percent)]
        elif target_times is None:
            percents = [10, 20, 30]
        else:
            percents = []
        by_percent = [
            {
                "reduce_percent": p,
                "monthly_saving": _thousand(monthly * p / 100),
                "yearly_saving": _thousand(monthly * p / 100 * 12),
                "new_monthly_spending": _thousand(monthly * (100 - p) / 100),
            }
            for p in percents
            if 0 < p < 100
        ]
        by_frequency = None
        only_percent = bool(reduce_percent and by_percent and target_times is None)
        # bớt số lần chỉ có nghĩa với một khoản cụ thể; người dùng hỏi theo % thì không đưa thêm để khỏi lẫn
        if not general and not only_percent and not stop:
            keep = target_times if target_times is not None else int(monthly_times * 0.7)
            keep = max(0, min(keep, round(monthly_times)))
            by_frequency = {
                "current_times_per_month": round(monthly_times, 1),
                "suggested_times_per_month": keep,
                "average_price": round(avg),
                "monthly_saving": _thousand(max(0.0, monthly_times - keep) * avg),
                "yearly_saving": _thousand(max(0.0, monthly_times - keep) * avg * 12),
            }
        stop_entirely = (
            {"monthly_saving": _thousand(monthly), "yearly_saving": _thousand(monthly * 12)} if stop else None
        )
        summary = (
            [
                f"Bỏ hẳn: tiết kiệm khoảng {_vnd_text(stop_entirely['monthly_saving'])}/tháng, "
                f"{_vnd_text(stop_entirely['yearly_saving'])}/năm"
            ]
            if stop_entirely
            else []
        )
        if by_frequency:
            summary.append(
                f"Giảm còn {by_frequency['suggested_times_per_month']} lần/tháng: tiết kiệm khoảng "
                f"{_vnd_text(by_frequency['monthly_saving'])}/tháng ({_vnd_text(by_frequency['yearly_saving'])}/năm)"
            )
        summary += [
            f"Giảm {x['reduce_percent']}%: tiết kiệm khoảng {_vnd_text(x['monthly_saving'])}/tháng "
            f"({_vnd_text(x['yearly_saving'])}/năm)"
            for x in by_percent
        ]
        return {
            "summary": summary,
            "query": label,
            "period_days": days,
            "count": times,
            "total_spent": round(total),
            "average_price": round(avg),
            "monthly_spending": round(monthly),
            "stop_entirely": stop_entirely,
            "by_frequency": by_frequency,
            "by_percent": by_percent,
            "note": "Đây là tiền tiết kiệm tiềm năng nếu thay đổi thói quen, chưa phải tiền đã tiết kiệm.",
        }

    def propose_transaction(self, text: str) -> dict:
        p = get_parser().parse(
            text,
            now=self.now,
            categories=self.s.categories,
            people=self.s.people,
            wallets=self.s.wallets,
            history=[
                LabeledText(text=t.note[:500], categoryId=t.categoryId)
                for t in reversed(self.src.fetch(labeled=True, limit=2000, order="date_desc"))
            ],
        )
        if not p.amount:
            return {"error": "Không đọc được số tiền, hãy hỏi lại người dùng số tiền."}
        action = {
            "type": "create_transaction",
            "data": {
                "kind": p.kind,
                "amount": p.amount,
                "date": p.date.isoformat(),
                "note": p.note,
                "categoryId": p.category_id,
                "personId": p.person_id,
                "newPersonName": p.new_person_name,
                "walletId": p.wallet_id,
                "toWalletId": p.destination_id,
            },
            "confidence": p.confidence,
        }
        self.actions.append(action)
        return {
            "proposed": action["data"] | {"category": self.names.get(p.category_id or "")},
            "note": "Đã tạo đề xuất; người dùng cần bấm xác nhận trên ứng dụng.",
        }

    def propose_budget(self, category_id: str, amount: float) -> dict:
        if category_id not in self.names:
            return {"error": "Không có danh mục này", "valid_ids": list(self.names)[:40]}
        if amount <= 0:
            return {"error": "Số tiền phải dương"}
        month = self.now.date().replace(day=1).isoformat()
        action = {"type": "set_budget", "data": {"categoryId": category_id, "amount": round(amount), "month": month}}
        self.actions.append(action)
        return {
            "proposed": action["data"] | {"category": self.names[category_id]},
            "note": "Đã tạo đề xuất; người dùng cần bấm xác nhận.",
        }
