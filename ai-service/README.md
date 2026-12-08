# Finance AI Service

Dịch vụ AI/ML **độc lập** (Python · FastAPI · scikit-learn) của ứng dụng Quản lý chi tiêu cá nhân.
Ứng dụng di động **không gọi trực tiếp** dịch vụ này: mọi yêu cầu đi qua backend (xác thực người dùng, lấy dữ liệu),
backend gửi kèm *snapshot* dữ liệu cần thiết. Trợ lý chat không nhận cả lịch sử giao dịch: mỗi công cụ hỏi lại Backend (`data.url`, `data.token`) đúng khoảng ngày, loại giao dịch, từ khóa nó cần, xem `app/services/llm/datasource.py`. Dịch vụ **không lưu dữ liệu người dùng** (stateless) nên có thể nhân bản tự do.

```
Flutter app ──HTTPS/JWT──▶ Backend (Node/Express, MongoDB) ──X-API-Key──▶ AI service (FastAPI)
                                                                            ├─ mô hình scikit-learn (artifacts/)
                                                                            └─ LLM tùy chọn: Claude / Ollama (Qwen, Llama)
```

## Tính năng

| Endpoint | Chức năng | Kỹ thuật |
|---|---|---|
| `POST /v1/categorize` | Gợi ý danh mục từ ghi chú | TF-IDF (từ + ký tự) + Logistic Regression, cá nhân hóa bằng kNN trên lịch sử người dùng |
| `POST /v1/parse` | Nhập nhanh: "cho Minh mượn 500k hôm qua" → giao dịch | Mô hình ý định + luật ưu tiên + trích xuất số tiền/ngày/người/ví |
| `POST /v1/forecast` | Dự báo chi cuối tháng (khoảng 80%) và tháng sau | Hồ sơ thứ-trong-tuần, Holt, Holt-Winters, tách khoản định kỳ |
| `POST /v1/anomalies` | Giao dịch bất thường, nhập trùng, danh mục tăng đột biến | Robust z-score (MAD) + Isolation Forest |
| `POST /v1/budgets/recommend` | Gợi ý ngân sách theo danh mục | Trung vị/phân vị 6 tháng + khung 50/30/20 |
| `POST /v1/receipts/parse-text` · `/scan`, `GET /v1/receipts/engines` | Đọc hóa đơn | OCR Apple Vision (macOS) / Tesseract `vie` có khử nghiêng → dựng dòng → bỏ phiếu tổng tiền; mô hình thị giác khi OCR không chắc |
| `POST /v1/search` | "cafe tháng trước trên 50k" | Hiểu bộ lọc thời gian/số tiền + xếp hạng cosine TF-IDF + đồng nghĩa |
| `POST /v1/chat` | Trợ lý hội thoại | LLM gọi công cụ (function calling) trên dữ liệu thật; tự lùi về trợ lý luật |
| `GET /health`, `GET /v1/models` | Trạng thái, chỉ số mô hình | |

Tài liệu tương tác (OpenAPI): `http://localhost:8000/docs`.

## Chạy nhanh

```bash
make setup          # tạo .venv và cài thư viện (Python ≥ 3.11)
make train          # sinh dữ liệu + huấn luyện + đánh giá -> artifacts/ (≈ 1 phút)
cp .env.example .env
make dev            # http://localhost:8000
make test
python -m ml.evaluate_receipts --n 100   # đánh giá đọc hóa đơn (cần Tesseract hoặc macOS), thêm --hard cho ảnh chụp kém
python -m ml.evaluate_analytics          # dự báo, bất thường, gợi ý ngân sách trên 7 kiểu người dùng
```

Khi khởi động, nếu thiếu mô hình hoặc mô hình được huấn luyện bằng phiên bản thư viện khác, dịch vụ **tự huấn luyện lại**.

### Bật trợ lý LLM (tùy chọn)

Nguyên tắc: **dữ liệu nằm ở MongoDB, số liệu do code tính, LLM chỉ chọn công cụ và diễn giải.**
Không bật LLM, trợ lý vẫn trả lời bằng luật và các mô hình học máy nhẹ, nên chạy được trên máy chủ miễn phí.

- **Qwen2.5 chạy trên máy qua Ollama (miễn phí, dữ liệu không ra ngoài)**: cài [Ollama](https://ollama.com),
  `ollama pull qwen2.5:3b`, rồi đặt `LLM_PROVIDER=ollama` (mặc định dùng `qwen2.5:3b` tại `http://localhost:11434/v1`;
  máy mạnh có thể đổi `LLM_MODEL=qwen2.5:7b`).
- **Claude**: `LLM_PROVIDER=anthropic`, `LLM_API_KEY`, `LLM_MODEL`.
- **Máy chủ khác theo chuẩn OpenAI**: `LLM_PROVIDER=openai`, `LLM_BASE_URL`, `LLM_API_KEY`, `LLM_MODEL`.

LLM **không thấy toàn bộ dữ liệu**: nó gọi 13 công cụ (`get_overview`, `get_category_spending`, `find_transactions`,
`forecast_month`, `get_budget_status`, `get_debts`, `get_anomalies`, `recommend_budgets`, `simulate_saving`, `spending_habits`,
`propose_transaction`, `propose_budget`…) để lấy đúng con số cần thiết.

- `simulate_saving`: tính tiền tiết kiệm **tiềm năng** khi bớt một khoản (giảm 10/20/30%, giảm số lần mua mỗi tháng),
  hoặc bớt chung toàn bộ chi tiêu ("giảm chi 20%")
  từ lịch sử 30 ngày; LLM chỉ diễn giải kết quả. Số lần hoặc % người dùng nói trong câu hỏi được lấy thẳng từ câu hỏi,
  mô hình nhỏ không đổi được "xuống 5 lần" thành "giảm 50%".
- `spending_habits`: chi theo buổi trong ngày, theo thứ trong tuần, ngày thường so với cuối tuần (90 ngày).
- **Chặn số bịa**: mọi số tiền trong câu trả lời của LLM phải có trong kết quả công cụ (cho phép làm tròn).
  Có số lạ thì bỏ câu trả lời đó và trả lời bằng luật (`fallbackReason: unverified_numbers`).
- **Kiểm tra chéo công cụ**: câu hỏi có dấu hiệu rõ (mô phỏng, thói quen, ghi giao dịch có số tiền, danh mục, ngân sách,
  dự báo, bất thường, nợ) bắt buộc gọi đúng công cụ tương ứng;
  gọi nhầm thì lùi về luật (`wrong_tool`), không tra dữ liệu thì cũng lùi về luật (`no_tool_used`).
- Câu trả lời nhắc tên công cụ/tham số ("thiếu tham số end") bị bỏ (`leaked_internals`).
- Cả lượt hỏi LLM tối đa `LLM_TOTAL_SECONDS` (mặc định 25 giây, ngắn hơn 30 giây chờ của backend); quá thì trả lời bằng luật
  (`llm_timeout`), app không bị báo lỗi.
- Các công cụ `propose_*` chỉ tạo **đề xuất**, người dùng phải bấm *Xác nhận* trên ứng dụng.

### Đánh giá trợ lý

`ml/data/assistant_eval.py` có 55 câu hỏi tiếng Việt, gán nhãn công cụ cần gọi.

```bash
python -m ml.evaluate_assistant          # trợ lý luật: tỷ lệ chọn đúng việc
python -m ml.evaluate_assistant --llm    # mô hình đang cấu hình: chọn đúng công cụ, số lần lùi về luật, thời gian
```

Kết quả với Qwen2.5 3B qua Ollama (máy Mac, 55 câu):

| Chỉ số | Kết quả |
|---|---|
| Gọi đúng công cụ (kể cả lùi về luật) | 55/55 |
| Qwen tự trả lời | 40–45/55 tùy lần chạy |
| Lùi về luật (lần chạy cuối) | 9 câu Qwen không tra dữ liệu, 3 câu có số không khớp, 2 câu nhắc tên công cụ, 1 câu gọi nhầm |
| Thời gian trả lời (trung vị) | 2,2 giây |

Hai điều chỉnh giúp mô hình nhỏ đọc đúng số: đưa số tiền cho LLM dưới dạng chuỗi `18.000.000đ` thay vì số nguyên dài
(số câu bị chặn vì số sai giảm từ 13 xuống 2), và mỗi kết quả mô phỏng có sẵn câu tóm tắt chỉ chứa phương án người dùng hỏi.

### Đánh giá đọc hóa đơn

60 hóa đơn mỗi loại. Ảnh `--hard` giả lập chụp điện thoại kém: nghiêng tới 7°, chụp xéo, thiếu sáng, đổ bóng, rung, nén JPEG mạnh.

| Engine | Ảnh | Đúng tổng tiền | Đúng ngày | Sai mà vẫn tin cậy ≥ 0,8 |
|---|---|---|---|---|
| Apple Vision (iPhone, Mac) | thường | 100% | 100% | 0 |
| Apple Vision | kém | 100% | 95% | 0 |
| Tesseract (Docker trên Render) | thường | 100% | 95% | 0 |
| Tesseract | kém | 73% | 65% | 0 |

Ngoài tổng tiền còn đọc địa chỉ, giờ (kể cả in ở dòng riêng), thuế VAT nếu hóa đơn có in, và loại hóa đơn theo từ khóa
đặc trưng (nhà thuốc → Sức khỏe, cà phê → Ăn uống, siêu thị → Sinh hoạt...). Loại trùng tên danh mục thì gán luôn danh mục đó.
Bộ 40 ảnh mới (một nửa có VAT, ba phần mười in giờ ở dòng riêng), Apple Vision:

| Ảnh | Tổng tiền | Ngày | Giờ | Địa chỉ | VAT | Loại hóa đơn | Sai mà vẫn tin cậy ≥ 0,8 |
|---|---|---|---|---|---|---|---|
| thường | 100% | 100% | 100% | 100% | 100% | 97,5% | 0 |
| kém | 97,5% | 95% | 87,5% | 85% | 90,5% | 95% | 0 |

Tổng tiền được bỏ phiếu từ nhiều chỗ trên hóa đơn (dòng tổng, tiền khách đưa − tiền thừa, tổng tiền hàng − giảm giá,
cộng các dòng hàng). Chỉ một chỗ cho ra số đó, hoặc chưa thấy số thực trả, thì độ tin cậy dưới 0,8 để app hỏi lại người dùng.
Tesseract đọc ảnh theo ba cách (ngưỡng thường, xóa bóng rồi lấy ngưỡng, ảnh xám) và giữ bản chắc nhất.

### Đánh giá phân tích và đề xuất

`ml/evaluate_analytics.py` sinh 7 kiểu người dùng có đáp án biết trước (sinh viên, gia đình, thu nhập thất thường,
người mới 25 ngày, có khoản mua lớn và bữa chi bất thường, chi vượt thu, gần như chưa có dữ liệu) và kiểm 68 điều:
tổng chi khớp cộng tay, dự báo lệch ≤ 25% so với thực tế cả tháng, phát hiện đúng khoản bất thường và nhập trùng,
không báo nhầm tiền nhà/học phí lặp lại hằng tháng, không gợi ý ngân sách 0đ hay bị khoản mua một lần kéo lệch,
chưa đủ một tháng thì không gợi ý, chi cần thiết vượt thu nhập thì cảnh báo thay vì hứa tiết kiệm. Kết quả: 68/68.

## Cấu trúc

```
ai-service/
├── app/
│   ├── main.py                 # app factory, middleware (request-id, timing), xử lý lỗi
│   ├── core/                   # cấu hình (pydantic-settings), bảo mật X-API-Key
│   ├── api/v1/endpoints/       # nlp, analytics, receipts, assistant, system
│   ├── schemas/                # hợp đồng dữ liệu (pydantic, camelCase)
│   ├── nlp/                    # chuẩn hóa tiếng Việt, trích xuất thực thể
│   └── services/               # categorizer, parser, forecaster, anomaly, budget, receipt, search
│       └── llm/                # providers (Anthropic, OpenAI-compatible, Ollama), tools, rules, assistant
├── ml/
│   ├── data/                   # từ vựng, bộ sinh dữ liệu, tập đánh giá viết tay
│   ├── pipelines.py · train.py # huấn luyện + GridSearch + báo cáo
│   └── evaluate_forecaster.py  # kiểm định lùi bộ dự báo
├── artifacts/                  # mô hình đã huấn luyện + metrics.json + forecast_backtest.json
├── tests/                      # pytest: đơn vị + API + vòng lặp gọi công cụ với LLM giả lập
└── MODEL_CARD.md               # mô tả, số liệu đánh giá, giới hạn của mô hình
```
