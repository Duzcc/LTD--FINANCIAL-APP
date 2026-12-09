from __future__ import annotations

import re
from typing import Any

from app.schemas.common import Person


# tên người trong sổ nợ là dữ liệu cá nhân, gửi mô hình bên ngoài thì thay bằng "Người 1", "Người 2"...
class Aliases:
    def __init__(self, people: list[Person]):
        names = sorted({p.name.strip() for p in people if len(p.name.strip()) >= 2}, key=len, reverse=True)
        self.pairs = [(n, f"Người {i}") for i, n in enumerate(names, 1)]
        # tên dài thay trước để "Minh Anh" không bị thay mất phần "Minh"
        self._hide = [(re.compile(rf"(?<!\w){re.escape(n)}(?!\w)", re.I), a) for n, a in self.pairs]
        # "Người 12" phải thay trước "Người 1"
        self._show = [(re.compile(rf"(?<!\w){a}(?!\d)"), n) for n, a in sorted(self.pairs, key=lambda x: -len(x[1]))]
        # ghi chú hay có số điện thoại, số tài khoản, email: mô hình không cần nên giấu luôn, không trả lại
        self._hide += [
            (re.compile(r"[\w.+-]+@[\w-]+(\.[\w-]+)+"), "[email]"),
            (re.compile(r"(?<!\d)(?<!\d[.,])\+?\d(?:[ -]?\d){8,}(?!\d|[.,]\d)"), "[số đã ẩn]"),
        ]

    def mask(self, value: Any) -> Any:
        return self._walk(value, self._hide)

    def unmask(self, value: Any) -> Any:
        return self._walk(value, self._show)

    def _walk(self, value: Any, rules: list) -> Any:
        if isinstance(value, str):
            for pattern, repl in rules:
                value = pattern.sub(lambda _m, r=repl: r, value)
            return value
        if isinstance(value, list):
            return [self._walk(v, rules) for v in value]
        if isinstance(value, dict):
            return {k: self._walk(v, rules) for k, v in value.items()}
        return value
