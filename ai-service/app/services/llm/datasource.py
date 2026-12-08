from __future__ import annotations

import json
from collections.abc import Iterable
from datetime import datetime, tzinfo
from typing import Any, Protocol

import httpx

from app.nlp.text import fold
from app.schemas.common import Transaction
from app.schemas.finance import DataAccess, FinanceSnapshot

GROUP_KEYS = ("kind", "categoryId", "personId", "month", "note")


def short_note(note: str) -> str:
    return " ".join(note.lower().split())[:40]


class TxSource(Protocol):
    def fetch(
        self,
        start: datetime | None = None,
        end: datetime | None = None,
        kinds: Iterable[str] | None = None,
        *,
        query: str | None = None,
        limit: int | None = None,
        order: str = "date_asc",
        include_excluded: bool = False,
        labeled: bool = False,
    ) -> list[Transaction]: ...

    def totals(
        self,
        start: datetime | None = None,
        end: datetime | None = None,
        kinds: Iterable[str] | None = None,
        by: tuple[str, ...] = (),
        include_excluded: bool = False,
    ) -> list[dict[str, Any]]: ...

    def span(self) -> dict[str, Any]: ...


# dữ liệu gửi kèm snapshot, dùng cho kiểm thử và các API phân tích
class MemorySource:
    def __init__(self, snapshot: FinanceSnapshot):
        self.txs = snapshot.transactions
        self.names = snapshot.category_names()

    def _pick(self, start, end, kinds, query=None, include_excluded=False, labeled=False) -> list[Transaction]:
        kinds = set(kinds) if kinds is not None else None
        q = fold(query or "").strip()
        out = []
        for t in self.txs:
            if (t.excluded and not include_excluded) or (kinds is not None and t.kind not in kinds):
                continue
            if (start is not None and t.date < start) or (end is not None and t.date >= end):
                continue
            if labeled and not (t.categoryId and t.note.strip()):
                continue
            if q and q not in fold(f"{t.note} {self.names.get(t.categoryId or '', '')}"):
                continue
            out.append(t)
        return out

    def fetch(
        self,
        start=None,
        end=None,
        kinds=None,
        *,
        query=None,
        limit=None,
        order="date_asc",
        include_excluded=False,
        labeled=False,
    ):
        rows = self._pick(start, end, kinds, query, include_excluded, labeled)
        if order == "amount_desc":
            rows.sort(key=lambda t: -t.amount)
        else:
            rows.sort(key=lambda t: t.date, reverse=order == "date_desc")
        return rows[:limit] if limit else rows

    def totals(self, start=None, end=None, kinds=None, by=(), include_excluded=False):
        groups: dict[tuple, dict[str, Any]] = {}
        for t in self._pick(start, end, kinds, include_excluded=include_excluded):
            row = {
                "kind": t.kind,
                "categoryId": t.categoryId,
                "personId": t.personId,
                "month": f"{t.date:%Y-%m}",
                "note": short_note(t.note),
            }
            key = tuple(row[k] for k in by)
            g = groups.setdefault(key, {**{k: row[k] for k in by}, "amount": 0.0, "count": 0})
            g["amount"] += t.amount
            g["count"] += 1
        return list(groups.values())

    def span(self):
        dates = [t.date.date() for t in self.txs]
        return {
            "from": min(dates).isoformat() if dates else None,
            "to": max(dates).isoformat() if dates else None,
            "transaction_count": len(dates),
        }


# hỏi Backend đúng phần dữ liệu công cụ cần, lọc và cộng ngay trong CSDL
class RemoteSource:
    def __init__(
        self,
        access: DataAccess,
        tz: tzinfo | None,
        api_key: str = "",
        timeout: float = 10.0,
        transport: httpx.BaseTransport | None = None,
    ):
        headers = {"authorization": f"Bearer {access.token}"}
        if api_key:
            headers["x-api-key"] = api_key
        self.http = httpx.Client(base_url=access.url.rstrip("/"), headers=headers, timeout=timeout, transport=transport)
        self.tz = tz
        self.offset = datetime.now(tz).strftime("%z") if tz else "+0000"
        self.cache: dict[str, Any] = {}

    def close(self) -> None:
        self.http.close()

    def _post(self, path: str, body: dict[str, Any]) -> Any:
        # một lượt hỏi có thể gọi lại cùng truy vấn nhiều lần, chỉ tra CSDL một lần
        key = path + json.dumps(body, sort_keys=True, default=str)
        if key not in self.cache:
            r = self.http.post(path, json=body)
            r.raise_for_status()
            self.cache[key] = r.json()
        return self.cache[key]

    def _base(self, start, end, kinds, include_excluded) -> dict[str, Any]:
        return {
            "from": start.isoformat() if start else None,
            "to": end.isoformat() if end else None,
            "kinds": sorted(kinds) if kinds is not None else None,
            "includeExcluded": include_excluded,
            "tz": f"{self.offset[:3]}:{self.offset[3:]}",
        }

    def fetch(
        self,
        start=None,
        end=None,
        kinds=None,
        *,
        query=None,
        limit=None,
        order="date_asc",
        include_excluded=False,
        labeled=False,
    ):
        body = self._base(start, end, kinds, include_excluded) | {
            "query": query or None,
            "limit": limit,
            "order": order,
            "labeled": labeled,
        }
        out = []
        for raw in self._post("/transactions", body)["transactions"]:
            t = Transaction.model_validate(raw)
            t.date = t.date.astimezone(self.tz) if self.tz else t.date
            out.append(t)
        return out

    def totals(self, start=None, end=None, kinds=None, by=(), include_excluded=False):
        unknown = set(by) - set(GROUP_KEYS)
        if unknown:
            raise ValueError(f"Không nhóm được theo {unknown}")
        body = self._base(start, end, kinds, include_excluded) | {"by": list(by)}
        return self._post("/totals", body)["rows"]

    def span(self):
        return self._post("/span", {})
