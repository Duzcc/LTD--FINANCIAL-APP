from __future__ import annotations

import calendar as _cal
import re
import unicodedata
from datetime import date, timedelta

from app.nlp.entities import find_amount
from app.nlp.text import fold

from .tools import FinanceToolkit


def _month_end(y: int, m: int) -> date:
    return date(y, m, _cal.monthrange(y, m)[1])


def parse_period(question: str, now) -> dict | None:
    """Khoảng thời gian người dùng nhắc tới trong câu hỏi: năm 2016, tháng 2/2020, quý 1, từ ngày... đến ngày..."""
    f = fold(question)
    today = now.date() if hasattr(now, "date") else now

    def d(day, month, year):
        try:
            return date(int(year), int(month), int(day))
        except ValueError:
            return None

    def out(s, e, label):
        if s is None or e is None or s > e:
            return None
        return {"start": s.isoformat(), "end": e.isoformat(), "label": label}

    dm = r"(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{4})"
    if m := re.search(rf"tu\s*(?:ngay\s*)?{dm}\s*(?:den|toi|-)\s*(?:ngay\s*)?{dm}", f):
        a, b = d(*m.groups()[:3]), d(*m.groups()[3:])
        return out(a, b, f"từ {a:%d/%m/%Y} đến {b:%d/%m/%Y}" if a and b else "")
    if m := re.search(
        r"tu\s*(?:thang\s*)?(\d{1,2})[/\-](\d{4})\s*(?:den|toi|-)\s*(?:thang\s*)?(\d{1,2})[/\-](\d{4})", f
    ):
        a1, y1, a2, y2 = map(int, m.groups())
        if 1 <= a1 <= 12 and 1 <= a2 <= 12:
            return out(date(y1, a1, 1), _month_end(y2, a2), f"từ tháng {a1}/{y1} đến tháng {a2}/{y2}")
    if m := re.search(rf"\bngay\s*{dm}", f) or re.search(rf"(?<![\d/]){dm}(?![\d/])", f):
        x = d(*m.groups())
        return out(x, x, f"ngày {x:%d/%m/%Y}" if x else "")
    if m := re.search(r"\bquy\s*([1-4])(?:\s*(?:nam|/|-)?\s*(\d{4}))?", f):
        qn = int(m.group(1))
        y = int(m.group(2)) if m.group(2) else today.year
        return out(date(y, 3 * qn - 2, 1), _month_end(y, 3 * qn), f"quý {qn}/{y}")
    if m := re.search(r"\bthang\s*(\d{1,2})\s*(?:nam|/|-)\s*(\d{4})", f):
        mo, y = int(m.group(1)), int(m.group(2))
        if 1 <= mo <= 12:
            return out(date(y, mo, 1), _month_end(y, mo), f"tháng {mo}/{y}")
    if m := re.search(r"(?<![\d/])(\d{1,2})/(\d{4})(?![\d/])", f):
        mo, y = int(m.group(1)), int(m.group(2))
        if 1 <= mo <= 12:
            return out(date(y, mo, 1), _month_end(y, mo), f"tháng {mo}/{y}")
    if m := re.search(
        r"\bnam\s*(19\d{2}|20\d{2})\b|(?<![\d/.,])(20\d{2}|19\d{2})(?![\d/.,])(?!\s*(?:k|d|dong|nghin|ngan|tr|trieu|vnd)\b)",
        f,
    ):
        y = int(m.group(1) or m.group(2))
        return out(date(y, 1, 1), date(y, 12, 31), f"năm {y}")
    if m := re.search(r"\b(\d{1,2})\s*thang\s*(?:gan day|gan nhat|qua|vua qua|truoc)\b", f):
        n = max(1, min(int(m.group(1)), 120))
        y, mo = today.year, today.month - n + 1
        while mo <= 0:
            mo += 12
            y -= 1
        return out(date(y, mo, 1), today, f"{n} tháng gần đây")
    if m := re.search(r"\bthang\s*(\d{1,2})\b(?!\s*(?:lan|ngay|nam|/))", f):
        mo = int(m.group(1))
        if 1 <= mo <= 12:
            y = today.year if mo <= today.month else today.year - 1
            return out(date(y, mo, 1), _month_end(y, mo), f"tháng {mo}/{y}")
    # "so với tháng trước" là phép so sánh, không phải hỏi riêng tháng trước
    if re.search(r"\bthang (truoc|roi|vua roi)\b", f) and not re.search(r"\b(so voi|voi|hon|bang)\s+thang", f):
        y, mo = (today.year, today.month - 1) if today.month > 1 else (today.year - 1, 12)
        return out(date(y, mo, 1), _month_end(y, mo), f"tháng {mo}/{y}")
    if re.search(r"\b(nam ngoai|nam truoc|nam roi)\b", f):
        y = today.year - 1
        return out(date(y, 1, 1), date(y, 12, 31), f"năm {y}")
    if re.search(r"\bhom qua\b", f):
        x = today - timedelta(days=1)
        return out(x, x, "hôm qua")
    if re.search(r"\btuan truoc\b", f):
        s = today - timedelta(days=today.weekday() + 7)
        return out(s, s + timedelta(days=6), "tuần trước")
    if re.search(r"\btuan nay\b", f):
        s = today - timedelta(days=today.weekday())
        return out(s, today, "tuần này")
    return None


def _day(iso: str) -> str:
    return f"{iso[8:10]}/{iso[5:7]}/{iso[:4]}"


def _debt(x: dict) -> str:
    due = next((y["due_date"] for y in x["loans"] if y["due_date"]), None)
    return f"{x['person']} {_vnd(x['amount'])} (từ {_day(x['since'])}" + (f", hạn {_day(due)})" if due else ")")


def _vnd(x: float | None) -> str:
    if x is None:
        return "—"
    return f"{round(x):,}".replace(",", ".") + "đ"


OFF_TOPIC = (
    "Mình chỉ hỗ trợ về thu chi, ngân sách, tiết kiệm và cách dùng ứng dụng nên không trả lời câu này. "
    'Bạn thử hỏi: "Tháng này mục nào tốn nhiều nhất?"'
)

GENERAL_OFFLINE = (
    "Câu này cần trợ lý AI trực tuyến để trả lời bằng kiến thức chung, hiện trợ lý đang chạy ngoại tuyến. "
    "Mình vẫn trả lời được các câu về thu chi, ví, ngân sách của bạn."
)

HELP = (
    "Mình giúp được:\n"
    "• Xem thu chi, số dư ví, mục tốn nhiều nhất\n"
    "• So sánh chi tiêu các tháng kèm bảng, biểu đồ và dự đoán\n"
    "• Kiểm tra ngân sách, gợi ý mức nên chi mỗi ngày\n"
    "• Tìm giao dịch, xem các khoản nợ, khoản chi bất thường\n"
    '• Ghi nhanh giao dịch, ví dụ "ăn trưa 45k"'
)

# không có từ nào dính tới tiền bạc hay ứng dụng thì coi là ngoài phạm vi
_FINANCE_WORDS = re.compile(
    r"\b(tien|chi|thu|tieu|vi|ngan sach|tiet kiem|giao dich|danh muc|no|vay|muon|luong|mua|tra|gia|dong|trieu|"
    r"nghin|ngan|so du|tai san|tai chinh|bao cao|xu huong|du bao|muc|khoan|"
    r"ton|ngon|tong quan|thu nhap|hoa don|dau tu|lai suat|ngan hang|the|app|ung dung|an|uong|ca phe|xang|"
    r"nhieu nhat|it nhat|bao nhieu|so sanh|phan tich|tinh hinh)\b"
)
# việc sáng tác, làm bài hộ thì từ chối; còn câu hỏi thực tế để trợ lý AI trả lời bằng kiến thức chung
_OFF_TOPIC = re.compile(
    r"\b(bai hat|bai tho|lam tho|ke chuyen|truyen cuoi|viet code|lap trinh|python|javascript|"
    r"dich sang|giai toan|phuong trinh|lam bai tap|viet van|viet bai|choi game|nguoi yeu)\b"
)
# hỏi về bản thân người dùng hoặc dữ liệu đã ghi thì phải tra dữ liệu
_PERSONAL = re.compile(r"\b(tôi|mình|em|tớ|tao|ví của|giao dịch của)\b")
_PERSONAL_PLAIN = re.compile(r"\b(toi|minh|em|to|tao|vi cua|giao dich cua)\b")


def _personal(question: str) -> bool:
    # bỏ dấu thì "tới", "tối" cũng thành "toi", nên chỉ xét bản bỏ dấu khi người dùng gõ không dấu
    text = unicodedata.normalize("NFC", question).lower()
    return bool(_PERSONAL.search(text) or (fold(text) == text and _PERSONAL_PLAIN.search(text)))


_GENERAL = re.compile(
    r"\b(la gi|nghia la|tai sao|vi sao|the nao la|y nghia|khai niem|gia vang|ty gia|lai suat|lam phat|chung khoan|"
    r"co phieu|bitcoin|tien ao|ngan hang nao|thoi tiet|tin tuc|gia xang|gia dien|thue thu nhap|bao hiem|"
    r"luong toi thieu|o dau|khi nao|ai la|bao nhieu nguoi)\b"
)
# nhắc tới dữ liệu đã ghi thì không phải câu hỏi chung, ví dụ "tại sao tháng này chi nhiều"
_MINE = re.compile(
    r"\b(thang nay|thang truoc|tuan nay|tuan truoc|nam nay|nam ngoai|ngan sach|giao dich|danh muc|so du|"
    r"da chi|chi nhieu|tieu nhieu|vi tien)\b"
)
# xét trên chữ có dấu: bỏ dấu thì "mùa thu" thành "mua thu"
_MONEY_WORDS = re.compile(
    r"\b(tiền|tien|chi tiêu|tiêu|ngân sách|giá|mua|trả|lương|số dư|giao dịch|đồng|triệu|nghìn|k)\b"
)

INTENTS: list[tuple[str, str]] = [
    (r"\b(lam duoc gi|giup duoc gi|ban la ai|huong dan|tinh nang|cach (them|tao|xoa|sua|dung|xuat|quet))\b", "help"),
    (
        r"\b(so voi|hon|bang) thang (truoc|roi)\b|\bthang (truoc|roi)\b.*\b(nhieu hon|it hon|tang|giam)\b|"
        r"\b(tang hay giam|nhieu hon hay it hon)\b",
        "compare",
    ),
    (r"\b(xu huong|so sanh|bien dong|qua cac thang|cac thang|phan tich chi tieu|bao cao)\b", "trend"),
    (r"\b(so du|con bao nhieu tien|tong tai san)\b", "balance"),
    (
        r"\b(vua chi|vua tieu|vua mua|vua ghi|vua tra|moi chi|moi ghi|gan nhat|moi nhat|lan cuoi|sau (cai|khoan|lan))\b",
        "recent",
    ),
    (
        r"\b(dinh ky|co dinh|thue bao|goi dang ky|subscription|lap lai|tra hang thang|dong hang thang|"
        r"hang thang phai)\b",
        "recurring",
    ),
    (r"\b(canh bao|can chu y|rui ro|nguy co|bao dong|co van de|dang lo)\b", "alerts"),
    (
        r"\b(duoc chi|nen chi|chi duoc|chi toi da|goi y chi tieu|de xuat chi tieu|ke hoach chi tieu|nen tieu|"
        r"moi ngay chi)\b",
        "allowance",
    ),
    (r"\b(bat thuong|dot bien|kha nghi)\b", "anomaly"),
    (r"\b(goi y|de xuat|nen dat|lap)\b.*\bngan sach\b|\bngan sach\b.*\b(goi y|nen)\b", "recommend"),
    (r"\bvuot\b.*\b(ngan sach|han muc)\b|\b(ngan sach|han muc)\b.*\bvuot\b", "budget"),
    (r"\b(du bao|cuoi thang|se tieu|het thang|thang sau)\b", "forecast"),
    (r"\bngan sach\b|\bvuot\b|\bhan muc\b", "budget"),
    (r"\b(so no|du no|tra no|thu no|di vay|cho vay|khoan vay|tien vay|muon tien|con no|dang no)\b", "debts"),
    (r"\b(trong vi|cac vi|so du vi)\b", "balance"),
    (r"\b(danh muc|nhieu nhat|nhieu tien nhat|ton nhieu|ngon nhieu|tieu vao|chi vao|co cau)\b", "categories"),
    (r"\b(tiet kiem|meo|loi khuyen|lam sao|bot tieu|lam gi de|nen lam gi)\b", "advice"),
    (r"\b(tim|giao dich|khoan|lan nao|nhung lan|mua o dau)\b", "find"),
    (r"\b(tong quan|thang nay|chi bao nhieu|thu bao nhieu|tinh hinh)\b", "overview"),
]


# xét trên chữ có dấu: bỏ dấu thì "thu nhập" thành "thu nhap", "phở bò" thành "pho bo" và dễ khớp nhầm
STRICT_INTENTS: list[tuple[str, str]] = [
    (r"\b(nếu|thử)\b.*\b(bớt|giảm|cắt|ít|hạn chế|bỏ)\b|tiết kiệm được bao nhiêu|mô phỏng", "simulate"),
    (r"(?<!thu )\b(ghi|thêm|nhập|lưu)\b.*\d", "record"),
    (r"(để dành|tiết kiệm|dành dụm|để ra|tích lũy)\b.*\d.*\btháng\b|mục tiêu tiết kiệm", "goal"),
    (
        r"thói quen|hành vi|khung giờ|buổi nào|lúc nào|thứ mấy|ngày nào trong tuần"
        r"|cuối tuần.*(nhiều hơn|ít hơn|so với|hay)|(nhiều hơn|ít hơn).*cuối tuần",
        "habits",
    ),
    (r"^\W*(xin chào|chào|hello|hi|hey|alo)\b(?!.*\d)", "greet"),
    (r"hướng dẫn|làm được gì|giúp được gì|bạn là ai|tính năng|cách (thêm|tạo|xóa|xoá|sửa|dùng|xuất|quét)", "help"),
    # "lạ", "trùng" bỏ dấu thành "la", "trung" sẽ khớp cả "là", "trung bình"
    (r"\b(lạ|trùng)\b", "anomaly"),
    # "nợ/vay/mượn" và "ví" cần giữ dấu để không khớp nhầm "nó", "vậy", "muốn", "vì"
    (r"\b(nợ|vay|mượn|cho vay)\b", "debts"),
    (r"\bví\b", "balance"),
]


def goal_amount(question: str) -> float | None:
    a = find_amount(question)
    return float(a.value) if a and a.value >= 10_000 else None


_FOLLOW = re.compile(r"^(con|the con|vay con|con ve|con voi|the|vay)\b|\bthi sao\W*$|\bthi the nao\W*$")


# cách gõ tắt hay gặp của tên danh mục
_SHORT = {"cf": "ca phe", "cafe": "ca phe", "coffee": "ca phe"}


def mentioned_category(question: str, names) -> str | None:
    """Tên danh mục người dùng nhắc tới, ví dụ "cf tháng này hết bao nhiêu" là Cà phê."""
    f = " " + " ".join(_SHORT.get(w, w) for w in re.findall(r"\w+", fold(question))) + " "
    hits = [n for n in names if fold(n).strip() and f" {fold(n).strip()} " in f]
    return max(hits, key=len) if hits else None


def resolve(question: str, previous: str, now) -> tuple[str, dict | None]:
    """Ý định và khoảng thời gian; câu nối tiếp ngắn như "còn tháng trước thì sao?" mượn chủ đề của câu trước."""
    intent, period = detect_intent(question), parse_period(question, now)
    f = fold(question).strip()
    if previous and len(f.split()) <= 10 and _FOLLOW.search(f) and intent in ("general", "overview"):
        before = detect_intent(previous)
        if before not in ("general", "off_topic", "greet", "help"):
            intent, period = before, period or parse_period(previous, now)
    return intent, period


def detect_intent(question: str) -> str:
    text = unicodedata.normalize("NFC", question).lower()
    for pattern, intent in STRICT_INTENTS:
        # "nếu ít tiền thì..." có chữ "ít" nhưng không nói bớt khoản nào, để luật thường xử lý
        if intent == "simulate" and not _has_target(simulate_args(question)):
            continue
        # "để dành 3 triệu mỗi tháng" phải có số tiền thật, "tiết kiệm 2 tháng nay" thì không
        if intent == "goal" and not goal_amount(question):
            continue
        if re.search(pattern, text):
            return intent
    f = fold(question)
    if _OFF_TOPIC.search(f) and not _MONEY_WORDS.search(text):
        return "off_topic"
    if _GENERAL.search(f) and not _personal(question) and not _MINE.search(f):
        return "general"
    for pattern, intent in INTENTS:
        if re.search(pattern, f):
            return intent
    # có số (trừ số năm như "World Cup 2022") thường là số tiền
    if _FINANCE_WORDS.search(f) or re.search(r"\d", re.sub(r"\b(19|20)\d{2}\b", "", f)):
        return "overview"
    return "overview" if _personal(question) else "general"


_SIM_TARGET = re.compile(
    r"\b(?:bot|giam|cat|it|han che|bo)\s+(?:uong|mua|an|di|choi|tieu|chi|di an)?\s*(.+?)"
    r"(?:\s+(?:thi|xuong|con|di|moi|mot|duoc|lai|khoang|tu)\b.*|\s+\d.*|\s*[?.!]*)$"
)


def simulate_args(question: str) -> dict:
    text = unicodedata.normalize("NFC", question).lower()
    f = fold(text)
    m = _SIM_TARGET.search(f)
    # fold giữ nguyên độ dài chuỗi nên cắt lại được bản có dấu để hiển thị
    query = text[m.start(1) : m.end(1)] if m else ""
    query = re.sub(r"\b(tiền|khoản|các|những|việc)\b|\d+\s*%?", " ", query)
    # "giảm chi 20%" là bớt chung chung, không phải một khoản cụ thể
    query = re.sub(r"^((chi tiêu|chi|tiêu)\s*)?(cho|vào)\s+|^(chi tiêu|chi|tiêu)$", "", " ".join(query.split()))
    args: dict = {"query": query}
    if p := re.search(r"(\d{1,2})\s*%", f):
        args["reduce_percent"] = int(p.group(1))
    if t := re.search(r"(?:xuong|con|giu)\s*(\d{1,2})\s*lan", f):
        args["target_times"] = int(t.group(1))
    if (
        len(args) == 1
        and re.search(r"\b(bỏ|cai|ngừng|dừng)\b|không \w+ nữa", text)
        and not re.search(r"\b(bớt|giảm)\b", text)
    ):
        args["stop"] = True
    return args


def _has_target(args: dict) -> bool:
    # bớt một khoản cụ thể, hoặc bớt chung chung nhưng có nói bao nhiêu %
    return bool(args["query"] or "reduce_percent" in args)


def _answer_period(intent: str, question: str, period: dict, kit: FinanceToolkit):
    s, e, label = period["start"], period["end"], period["label"]
    if intent == "trend" and s[5:] == "01-01" and e[5:] == "12-31":
        t = kit.spending_trend(year=int(s[:4]))
        if "note" in t:
            return t["note"], ["spending_trend"]
        parts = [("So sánh", t["compare"]), ("Đánh giá", t["assess"]), ("Dự đoán", t["predict"])]
        return "\n".join(f"{h}:\n" + "\n".join(f"• {x}" for x in xs) for h, xs in parts if xs), ["spending_trend"]
    if intent == "find":
        r = kit.find_transactions(query="", start=s, end=e, limit=20)
        if not r["count"]:
            return f"Không có giao dịch nào trong {label}.", ["find_transactions"]
        lines = [f"• {t['date']}: {_vnd(t['amount'])} {t['note']}" for t in r["transactions"][:8]]
        return f"{label.capitalize()} có {r['count']} giao dịch, gần nhất:\n" + "\n".join(lines), ["find_transactions"]
    if intent in ("overview", "categories", "advice", "trend", "balance"):
        r = kit.get_period_summary(s, e)
        if not r["count"]:
            span = r["data_range"]
            hint = f" Dữ liệu của bạn có từ {span['from']} đến {span['to']}." if span["from"] else ""
            return f"Không có giao dịch nào trong {label}.{hint}", ["get_period_summary"]
        msg = f"{label.capitalize()} bạn thu {_vnd(r['income'])}, chi {_vnd(r['expense'])} ({r['count']} giao dịch)"
        if r["categories"]:
            top = r["categories"][0]
            msg += f", chi nhiều nhất cho {top['name']} {_vnd(top['amount'])} ({round(top['share'] * 100)}%)"
        return msg + ".", ["get_period_summary"]
    return None


def answer(question: str, kit: FinanceToolkit, previous: str = "") -> tuple[str, list[str]]:
    intent, period = resolve(question, previous, kit.now)
    if intent == "greet":
        return (
            "Chào bạn! Mình có thể xem tình hình thu chi, dự báo cuối tháng, gợi ý ngân sách, "
            'tìm giao dịch hay ghi nhanh một khoản như "ăn trưa 45k". Bạn muốn xem gì?'
        ), []
    if intent == "off_topic":
        return OFF_TOPIC, []
    if intent == "general":
        return GENERAL_OFFLINE, []
    if period:
        r = _answer_period(intent, question, period, kit)
        if r:
            return r
    if intent == "help":
        return HELP, []
    if intent == "trend":
        t = kit.spending_trend()
        if "note" in t:
            return t["note"], ["spending_trend"]
        parts = [("So sánh", t["compare"]), ("Đánh giá", t["assess"]), ("Dự đoán", t["predict"])]
        return "\n".join(f"{h}:\n" + "\n".join(f"• {x}" for x in xs) for h, xs in parts if xs), ["spending_trend"]
    if intent == "recent":
        amt = find_amount(question)
        r = kit.recent_expenses(after_amount=float(amt.value) if amt and amt.value >= 1000 else None)
        if "note" in r:
            return r["note"], ["recent_expenses"]
        if not r["count"]:
            after = r["after"]
            return (
                f"Sau khoản {_vnd(after['amount'])} ngày {_day(after['date'])} bạn chưa ghi khoản chi nào."
                if after
                else "90 ngày qua bạn chưa ghi khoản chi nào."
            ), ["recent_expenses"]
        item = lambda x: (
            f"{_vnd(x['amount'])} cho {x['category']}"
            + (f" ({x['note']})" if x["note"] else "")
            + f", ngày {_day(x['date'])}"
        )
        if r["after"]:
            head = (
                f"Sau khoản {_vnd(r['after']['amount'])} ({r['after']['category']}), bạn chi thêm {_vnd(r['total'])}:"
            )
            return head + "\n" + "\n".join(f"• {item(x)}" for x in r["expenses"]), ["recent_expenses"]
        first, rest = r["expenses"][0], r["expenses"][1:3]
        msg = f"Khoản bạn vừa chi: {item(first)}."
        if rest:
            msg += "\nTrước đó:\n" + "\n".join(f"• {item(x)}" for x in rest)
        return msg, ["recent_expenses"]
    if intent == "compare":
        c = kit.compare_with_last_month()
        if not c["last_month_same_days"]:
            return f"Tháng trước chưa có khoản chi nào trong {c['days_compared']} ngày đầu để so.", [
                "compare_with_last_month"
            ]
        more = c["difference"] >= 0
        lines = [
            f"{c['days_compared']} ngày đầu tháng này bạn chi {_vnd(c['this_month_so_far'])}, "
            f"{'nhiều' if more else 'ít'} hơn cùng kỳ tháng trước ({_vnd(c['last_month_same_days'])}) "
            f"{_vnd(abs(c['difference']))} ({abs(c['change_percent'])}%)."
        ]
        for key, word in (("increased", "Tăng"), ("decreased", "Giảm")):
            if c[key]:
                x = c[key][0]
                lines.append(f"• {word} nhiều nhất: {x['category']} {_vnd(x['last_month'])} → {_vnd(x['this_month'])}")
        return "\n".join(lines), ["compare_with_last_month"]
    if intent == "goal":
        g = kit.savings_goal(goal_amount(question))
        if "note" in g:
            return g["note"], ["savings_goal"]
        head = (
            f"{g['months_used']} tháng gần đây bạn thu trung bình {_vnd(g['average_income'])}, chi "
            f"{_vnd(g['average_expense'])}, để dành được {_vnd(g['average_saving'])}/tháng."
        )
        if g["reached"]:
            return head + f" Mục tiêu {_vnd(g['target'])}/tháng đã đạt, chỉ cần giữ mức chi như hiện tại.", [
                "savings_goal"
            ]
        lines = [head, f"Để dành {_vnd(g['target'])}/tháng cần bớt thêm {_vnd(g['gap'])}:"]
        lines += [
            f"• {x['category']}: bớt {_vnd(x['cut'])}, còn {_vnd(x['new_limit'])}/tháng" for x in g["suggested_cuts"]
        ]
        if g["still_missing"]:
            lines.append(f"Bớt như vậy vẫn thiếu {_vnd(g['still_missing'])}, cần tăng thu nhập hoặc hạ mục tiêu.")
        return "\n".join(lines), ["savings_goal"]
    if intent == "alerts":
        r = kit.spending_alerts()
        if not r["alerts"]:
            return "Hiện chưa có gì đáng lo: ngân sách trong mức, chưa thấy khoản chi lạ.", ["spending_alerts"]
        tag = {"danger": "Nguy cơ", "warning": "Chú ý", "info": "Lưu ý"}
        lines = [f"• {tag[x['level']]}: {x['text']}" for x in r["alerts"][:6]]
        return f"Có {r['count']} điểm cần chú ý:\n" + "\n".join(lines), ["spending_alerts"]
    if intent == "recurring":
        r = kit.recurring_expenses()
        if "note" in r:
            return r["note"], ["recurring_expenses"]
        lines = [
            f"• {x['name']}: {_vnd(x['amount'])} {x['repeat']}, lần tới {x['next'][8:10]}/{x['next'][5:7]}"
            + (f" (còn {x['days_until']} ngày)" if x["days_until"] <= 7 else "")
            for x in r["items"][:6]
        ]
        return (
            f"Bạn có {len(r['items'])} khoản chi định kỳ, tổng khoảng {_vnd(r['total_per_month'])} mỗi tháng:\n"
            + "\n".join(lines)
        ), ["recurring_expenses"]
    if intent == "habits":
        r = kit.spending_habits()
        if not r["count"]:
            return r["note"], ["spending_habits"]
        lines = [f"Trong {r['period_days']} ngày qua (tổng chi {_vnd(r['total'])}):"]
        lines += [f"• {x}" for x in r["highlights"]]
        return "\n".join(lines), ["spending_habits"]
    if intent == "simulate":
        args = simulate_args(question)
        if not _has_target(args):
            return 'Bạn muốn bớt khoản nào? Ví dụ: "nếu bớt trà sữa thì tiết kiệm được bao nhiêu".', []
        r = kit.simulate_saving(**args)
        if not r["count"]:
            return r["note"], ["simulate_saving"]
        if args["query"]:
            head = (
                f"30 ngày qua bạn chi cho {r['query']} {r['count']} lần, tổng {_vnd(r['total_spent'])} "
                f"(trung bình {_vnd(r['average_price'])}/lần)."
            )
        else:
            head = f"30 ngày qua bạn chi tổng cộng {_vnd(r['total_spent'])}."
        lines = [head] + [f"• {x}." for x in r["summary"]]
        lines.append("Đây là khoản tiết kiệm tiềm năng, chưa phải tiền đã để dành.")
        return "\n".join(lines), ["simulate_saving"]
    if intent == "record" and find_amount(question):
        text = re.sub(
            r"^\s*(hãy\s+)?(ghi|thêm|nhập|lưu)(\s+giúp|\s+hộ)?(\s+(tôi|mình|em))?\s*(là|:)?\s*",
            "",
            question,
            flags=re.I,
        )
        r = kit.propose_transaction(text or question)
        if "error" in r:
            return r["error"], ["propose_transaction"]
        p = r["proposed"]
        return (
            f"Mình đã chuẩn bị giao dịch {_vnd(p['amount'])}"
            + (f" vào danh mục {p['category']}" if p.get("category") else "")
            + ". Bấm Xác nhận để lưu nhé."
        ), ["propose_transaction"]

    if intent == "allowance":
        a = kit.get_spending_allowance()
        if a["daily_allowance"] is None:
            return (
                "Mình chưa có ngân sách tổng hay thu nhập tháng này để tính mức chi mỗi ngày. "
                "Hãy đặt ngân sách tổng tháng nhé."
            ), ["get_spending_allowance"]
        basis = "ngân sách tổng" if a["basis"] == "budget" else "thu nhập sau khi để dành 20%"
        lines = [
            f"Theo {basis} ({_vnd(a['month_limit'])}), từ nay đến cuối tháng bạn nên chi tối đa "
            f"{_vnd(a['daily_allowance'])}/ngày.",
            f"Hôm nay đã chi {_vnd(a['spent_today'])}, "
            + (f"còn {_vnd(a['left_today'])}." if a["left_today"] >= 0 else f"vượt {_vnd(-a['left_today'])}."),
        ]
        lines += [f"• {b['category']}: còn {_vnd(b['remaining'])}" for b in a["tight_budgets"][:3]]
        return "\n".join(lines), ["get_spending_allowance"]

    if intent == "forecast":
        f = kit.forecast_month()
        if not f["spent_so_far"] and not f["next_month_estimate"]:
            return "Chưa có khoản chi nào để dự báo. Ghi thêm vài giao dịch rồi hỏi lại nhé.", ["forecast_month"]
        lines = [
            f"Đến nay bạn đã chi {_vnd(f['spent_so_far'])}.",
            f"Dự báo cả tháng khoảng {_vnd(f['projected_month_total'])} "
            f"(80% khả năng trong {_vnd(f['range_80pct'][0])} – {_vnd(f['range_80pct'][1])}).",
        ]
        if f["next_month_estimate"]:
            lines.append(f"Ước tính tháng sau: {_vnd(f['next_month_estimate'])}.")
        return " ".join(lines), ["forecast_month"]

    if intent == "anomaly":
        a = kit.get_anomalies()
        if not a["anomalies"] and not a["category_spikes"]:
            return "Mình chưa thấy giao dịch nào bất thường trong 30 ngày qua.", ["get_anomalies"]
        lines = [f"• {x['date']}: {_vnd(x['amount'])} {x['note']} — {x['reasons'][0]}" for x in a["anomalies"][:5]]
        lines += [f"• {s['category']} tăng gấp {s['ratio']} lần so với trung bình" for s in a["category_spikes"][:3]]
        return "Một số điểm đáng chú ý:\n" + "\n".join(lines), ["get_anomalies"]

    if intent == "recommend":
        r = kit.recommend_budgets()
        if not r["suggestions"]:
            return "Chưa đủ lịch sử chi tiêu (cần ít nhất một tháng trọn) để gợi ý ngân sách.", ["recommend_budgets"]
        lines = [f"• {s['category']}: {_vnd(s['amount'])}" for s in r["suggestions"]]
        warning = (r["plan_50_30_20"] or {}).get("warning")
        if warning:
            lines.append(f"⚠️ {warning}")
        return "Gợi ý ngân sách tháng dựa trên lịch sử của bạn:\n" + "\n".join(lines), ["recommend_budgets"]

    if intent == "budget":
        b = kit.get_budget_status()
        if not b["budgets"]:
            return 'Bạn chưa đặt ngân sách nào cho tháng này. Hỏi "gợi ý ngân sách" để mình đề xuất nhé.', [
                "get_budget_status"
            ]
        lines = []
        for x in b["budgets"]:
            tag = {"over": "đã vượt", "at_risk": "có nguy cơ vượt", "ok": "ổn"}[x["status"]]
            if x["status"] != "over" and x["will_exceed"]:
                tag = f"dự kiến cuối tháng {_vnd(x['projected_month_end'])}, sẽ vượt"
            lines.append(f"• {x['category']}: dùng {_vnd(x['used'])}/{_vnd(x['limit'])} ({tag})")
        return "Ngân sách tháng này:\n" + "\n".join(lines), ["get_budget_status"]

    if intent == "debts":
        d = kit.get_debts()
        if not d["others_owe_me"] and not d["i_owe_others"]:
            return "Hiện không có khoản vay hay cho vay nào còn dư nợ.", ["get_debts"]
        parts = []
        if d["others_owe_me"]:
            parts.append("Người khác nợ bạn: " + ", ".join(_debt(x) for x in d["others_owe_me"]))
        if d["i_owe_others"]:
            parts.append("Bạn đang nợ: " + ", ".join(_debt(x) for x in d["i_owe_others"]))
        return ". ".join(parts) + ".", ["get_debts"]

    named = mentioned_category(question, kit.spend_names)
    if intent in ("overview", "categories") and named and not period:
        c = kit.get_category_spending("this_month", category=named)
        top = next((x for x in c["categories"] if x["name"] == named), None)
        if not top:
            return f"Tháng này bạn chưa chi gì cho {named}.", ["get_category_spending"]
        msg = f"Tháng này bạn chi {_vnd(top['amount'])} cho {named} ({round(top['share'] * 100)}% tổng chi)"
        if top["top_items"]:
            msg += ", gồm " + ", ".join(f"{x['note']} {_vnd(x['amount'])}" for x in top["top_items"])
        return msg + ".", ["get_category_spending"]
    if intent == "categories":
        c = kit.get_category_spending("this_month")
        if not c["categories"]:
            return "Tháng này chưa có khoản chi nào.", ["get_category_spending"]
        top, rest = c["categories"][0], c["categories"][1:3]
        msg = f"Tháng này bạn chi nhiều nhất cho {top['name']}: {_vnd(top['amount'])} ({round(top['share'] * 100)}% tổng chi)"
        if top["top_items"]:
            msg += ", chủ yếu là " + ", ".join(f"{x['note']} ({_vnd(x['amount'])})" for x in top["top_items"])
        msg += "."
        if rest:
            msg += " Tiếp theo: " + ", ".join(f"{x['name']} ({_vnd(x['amount'])})" for x in rest) + "."
        return msg, ["get_category_spending"]

    if intent == "find":
        query = re.sub(r"\b(tim|tìm|giao dịch|khoản|các|những)\b", " ", question, flags=re.I).strip()
        r = kit.find_transactions(query=query, days=90)
        if not r["count"]:
            return "Không tìm thấy giao dịch phù hợp trong 90 ngày qua.", ["find_transactions"]
        lines = [f"• {t['date']}: {_vnd(t['amount'])} {t['note']}" for t in r["transactions"][:8]]
        return f"Tìm thấy {r['count']} giao dịch:\n" + "\n".join(lines), ["find_transactions"]

    o = kit.get_overview()
    if intent == "balance":
        wallets = ", ".join(f"{w['name']}: {_vnd(w['balance'])}" for w in o["wallets"])
        return f"Tổng số dư các ví: {_vnd(o['total_balance'])}." + (f" {wallets}." if wallets else ""), ["get_overview"]

    tm, lm = o["this_month"], o["last_month"]
    msg = f"Tháng này bạn thu {_vnd(tm['income'])}, chi {_vnd(tm['expense'])}."
    f = fold(question)
    if re.search(r"\btrung binh\b", f):
        msg += f" Trung bình {_vnd(tm['daily_average_spent'])}/ngày trong {tm['days_passed']} ngày qua."
    if re.search(r"\bthu nhap\b", f):
        msg += f" Tháng trước bạn thu {_vnd(lm['income'])}."
    if lm["expense"]:
        ratio = tm["expense"] / lm["expense"]
        # tháng trước chi rất ít thì "1400%" khó hiểu, nói "gấp mấy lần" dễ đọc hơn
        if ratio >= 2:
            times = f"{ratio:.1f}".replace(".", ",")
            msg += f" Đã gấp {times} lần cả tháng trước ({_vnd(lm['expense'])})."
        else:
            msg += f" So với cả tháng trước ({_vnd(lm['expense'])}) bạn đã dùng {round(ratio * 100)}%."
    if intent == "advice":
        c = kit.get_category_spending("this_month")
        if c["categories"]:
            top = c["categories"][0]
            msg += (
                f" Danh mục lớn nhất là {top['name']} ({round(top['share'] * 100)}%): thử đặt ngân sách cho nó"
                " và chuyển tự động 10–20% thu nhập vào ví tiết kiệm ngay khi nhận lương."
            )
    return msg, ["get_overview"]
