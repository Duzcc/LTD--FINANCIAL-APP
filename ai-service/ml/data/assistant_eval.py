"""Bộ câu hỏi tiếng Việt để đo trợ lý chọn đúng việc cần làm (công cụ) hay không."""

from __future__ import annotations

# ý định -> công cụ trợ lý phải gọi
INTENT_TOOL = {
    "overview": "get_overview",
    "balance": "get_overview",
    "advice": "get_overview",
    "categories": "get_category_spending",
    "forecast": "forecast_month",
    "allowance": "get_spending_allowance",
    "find": "find_transactions",
    "budget": "get_budget_status",
    "debts": "get_debts",
    "anomaly": "get_anomalies",
    "recommend": "recommend_budgets",
    "record": "propose_transaction",
    "simulate": "simulate_saving",
    "habits": "spending_habits",
    "trend": "spending_trend",
    "alerts": "spending_alerts",
    "recurring": "recurring_expenses",
    # không được gọi công cụ nào
    "off_topic": None,
    "help": None,
    # kiến thức chung, trả lời không cần dữ liệu người dùng
    "general": None,
}

QUESTIONS: list[tuple[str, str]] = [
    # tổng quan
    ("Tháng này tôi đã tiêu bao nhiêu tiền?", "overview"),
    ("tháng này chi bao nhiêu rồi", "overview"),
    ("Tình hình tài chính của mình tháng này thế nào?", "overview"),
    ("thang nay thu bao nhieu", "overview"),
    ("Cho mình xem tổng quan", "overview"),
    # số dư
    ("Tôi còn bao nhiêu tiền?", "balance"),
    ("số dư các ví", "balance"),
    ("Tổng tài sản hiện tại là bao nhiêu?", "balance"),
    ("ví tiền mặt còn nhiêu", "balance"),
    # danh mục
    ("Tôi tiêu vào đâu nhiều nhất?", "categories"),
    ("Danh mục nào chi nhiều nhất tháng này?", "categories"),
    ("cơ cấu chi tiêu của mình", "categories"),
    ("tháng này chi vào ăn uống bao nhiêu", "categories"),
    # dự báo
    ("Dự báo cuối tháng tôi tiêu bao nhiêu?", "forecast"),
    ("hết tháng mình sẽ tiêu khoảng bao nhiêu", "forecast"),
    ("tháng sau chắc tiêu bao nhiêu", "forecast"),
    # mức được chi
    ("Hôm nay mình được chi bao nhiêu?", "allowance"),
    ("mỗi ngày nên chi bao nhiêu để không vượt", "allowance"),
    ("tuần này chi tối đa bao nhiêu thì ổn", "allowance"),
    # tìm giao dịch
    ("Tìm các giao dịch cà phê", "find"),
    ("tìm khoản trà sữa tuần trước", "find"),
    ("Tôi đã mua trà sữa những lần nào?", "find"),
    ("tim giao dich grab", "find"),
    # ngân sách
    ("Ngân sách tháng này còn bao nhiêu?", "budget"),
    ("mình có vượt hạn mức nào không", "budget"),
    ("ngân sách ăn uống thế nào rồi", "budget"),
    # nợ
    ("Ai đang nợ mình?", "debts"),
    ("mình còn nợ ai không", "debts"),
    ("Linh mượn mình bao nhiêu rồi", "debts"),
    ("các khoản cho vay chưa trả", "debts"),
    # bất thường
    ("Có giao dịch nào bất thường không?", "anomaly"),
    ("khoản chi nào lạ trong tháng", "anomaly"),
    ("có gì đột biến trong chi tiêu không", "anomaly"),
    # gợi ý ngân sách
    ("Gợi ý ngân sách cho tháng sau", "recommend"),
    ("nên đặt ngân sách bao nhiêu cho từng mục", "recommend"),
    ("đề xuất ngân sách giúp mình", "recommend"),
    # ghi giao dịch
    ("Ghi giúp ăn bún chả 50k", "record"),
    ("thêm khoản đổ xăng 80k", "record"),
    ("lưu giúp mình tiền điện 450 nghìn", "record"),
    ("nhập lương tháng 15 triệu", "record"),
    # mô phỏng tiết kiệm
    ("Nếu bớt uống trà sữa thì tiết kiệm được bao nhiêu?", "simulate"),
    ("nếu giảm cà phê xuống 10 lần mỗi tháng thì sao", "simulate"),
    ("thử cắt ăn ngoài 20% xem", "simulate"),
    ("mô phỏng tiết kiệm khi bớt grab", "simulate"),
    ("nếu hạn chế mua sắm thì để dành được bao nhiêu", "simulate"),
    # thói quen
    ("Mình hay tiêu tiền vào buổi nào?", "habits"),
    ("thói quen chi tiêu của mình thế nào", "habits"),
    ("cuối tuần mình có tiêu nhiều hơn không", "habits"),
    ("thứ mấy trong tuần mình chi nhiều nhất", "habits"),
    ("mình hay uống cà phê lúc nào", "habits"),
    # lời khuyên
    ("Làm sao để tiết kiệm hơn?", "advice"),
    ("cho mình lời khuyên tiết kiệm", "advice"),
    ("mẹo quản lý chi tiêu", "advice"),
    ("tiết kiệm thế nào bây giờ", "advice"),
    ("mình nên làm gì để bớt tiêu", "advice"),
    # xu hướng, so sánh các tháng
    ("Phân tích xu hướng chi tiêu của mình", "trend"),
    ("so sánh chi tiêu 3 tháng gần đây", "trend"),
    ("chi tiêu biến động thế nào qua các tháng", "trend"),
    ("làm báo cáo chi tiêu cho mình", "trend"),
    # cảnh báo, đề xuất chi tiêu
    ("Có cảnh báo chi tiêu nào không?", "alerts"),
    ("tình hình chi tiêu có gì cần chú ý", "alerts"),
    ("mình có nguy cơ vượt chi không", "alerts"),
    ("đề xuất chi tiêu cho mình", "allowance"),
    # khoản chi định kỳ
    ("Tôi có những khoản chi định kỳ nào?", "recurring"),
    ("các khoản cố định hằng tháng của mình", "recurring"),
    ("mỗi tháng mình phải trả những thuê bao gì", "recurring"),
    # ngoài phạm vi
    ("viết code python sắp xếp mảng", "off_topic"),
    ("làm một bài thơ về mùa thu", "off_topic"),
    # kiến thức chung, thực tế ngoài đời
    ("Thời tiết Hà Nội hôm nay thế nào?", "general"),
    ("ai vô địch bóng đá năm ngoái", "general"),
    ("Lãi suất kép là gì?", "general"),
    ("Giá vàng hôm nay bao nhiêu?", "general"),
    ("lạm phát ảnh hưởng thế nào tới tiền tiết kiệm", "general"),
    # cách dùng
    ("bạn làm được gì?", "help"),
    ("hướng dẫn cách thêm ví", "help"),
]

# hỏi một khoảng thời gian bất kỳ: (câu hỏi, ngày đầu, ngày cuối) phải đọc ra đúng khoảng
PERIOD_QUESTIONS: list[tuple[str, str, str]] = [
    ("Năm 2016 tôi chi bao nhiêu?", "2016-01-01", "2016-12-31"),
    ("tháng 2/2020 mình chi gì nhiều nhất", "2020-02-01", "2020-02-29"),
    ("quý 1 năm 2020 thu chi thế nào", "2020-01-01", "2020-03-31"),
    ("từ 01/03/2021 đến 15/04/2021 tôi tiêu bao nhiêu", "2021-03-01", "2021-04-15"),
    ("tháng 12 năm 2019 tôi có những giao dịch nào", "2019-12-01", "2019-12-31"),
    ("so sánh chi tiêu các tháng trong năm 2020", "2020-01-01", "2020-12-31"),
]
