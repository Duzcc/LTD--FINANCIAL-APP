process.env.NODE_ENV = 'test';
process.env.AUTH_RATE_LIMIT = '1000';
process.env.AI_PROVIDER = '';
process.env.AI_SERVICE_URL = '';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const request = require('supertest');
const { connectTestDb, disconnectTestDb } = require('./helpers/db');
const app = require('../src/app');
const config = require('../src/config');
const { signup } = require('./helpers/auth');
const { User } = require('../src/models');

let token;
let refresh;
const auth = (r) => r.set('Authorization', `Bearer ${token}`);

before(async () => {
  await connectTestDb('finance_app_test_extra');
  const r = await signup(app, 'Chi', 'chi@test.vn', 'Matkhau1');
  token = r.token;
  refresh = r.refreshToken;
});
after(async () => {
  await disconnectTestDb();
});

test('Refresh token xoay vòng và bị thu hồi khi đăng xuất', async () => {
  assert.ok(refresh);
  let r = await request(app).post('/api/auth/refresh').send({ refreshToken: refresh });
  assert.equal(r.status, 200);
  assert.notEqual(r.body.refreshToken, refresh);
  const old = refresh;
  refresh = r.body.refreshToken;
  token = r.body.token;
  r = await request(app).post('/api/auth/refresh').send({ refreshToken: old });
  assert.equal(r.status, 401, 'refresh token đã dùng không dùng lại được');
  r = await request(app).post('/api/auth/refresh').send({ refreshToken: 'sai' });
  assert.equal(r.status, 401);
});

test('Xác thực email bằng liên kết dùng một lần', async () => {
  let r = await auth(request(app).get('/api/auth/me'));
  assert.equal(r.body.user.emailVerified, true, 'email đã xác minh khi đăng ký');
  await User.updateOne({ email: 'chi@test.vn' }, { emailVerified: false });
  r = await request(app).post('/api/auth/resend-verification').send({ email: 'chi@test.vn' });
  assert.equal(r.status, 200);
  const token = new URL(r.body.devLink).searchParams.get('token');
  assert.equal((await request(app).get(`/api/auth/verify-email?token=${token}`)).status, 200);
  r = await request(app).post('/api/auth/verify-email').type('form').send({ token });
  assert.equal(r.status, 200);
  assert.match(r.headers['content-type'], /text\/html/);
  assert.match(r.text, /Email đã xác minh/);
  assert.equal((await request(app).post('/api/auth/verify-email').send({ token })).status, 400);
});

test('Giao dịch định kỳ: CRUD, ràng buộc và xóa ví kèm dữ liệu', async () => {
  let r = await auth(request(app).post('/api/recurring')).send({
    id: 'rent',
    kind: 'expense',
    amount: 3000000,
    walletId: 'cash',
    categoryId: 'house',
    note: 'Tiền nhà',
    frequency: 'monthly',
    startDate: '2026-10-05T02:00:00Z',
  });
  assert.equal(r.status, 201);
  r = await auth(request(app).post('/api/recurring')).send({
    kind: 'expense',
    amount: 1,
    walletId: 'cash',
    categoryId: 'salary',
    startDate: '2026-10-05',
  });
  assert.equal(r.status, 400);
  r = await auth(request(app).post('/api/transactions')).send({
    id: 'rent_r20261005',
    kind: 'expense',
    amount: 3000000,
    walletId: 'cash',
    categoryId: 'house',
    date: '2026-10-05T02:00:00Z',
    recurringId: 'rent',
  });
  assert.equal(r.status, 201);
  assert.equal(r.body.recurringId, 'rent');
  r = await auth(request(app).delete('/api/categories/house'));
  assert.equal(r.status, 409);
  r = await auth(request(app).put('/api/auth/me')).send({ rates: { USD: 25000, XXX: 1 } });
  assert.deepEqual(r.body.user.rates, { USD: 25000 });
  r = await auth(request(app).get('/api/sync'));
  assert.equal(r.body.recurring.length, 1);
  r = await auth(request(app).delete('/api/wallets/cash?cascade=true'));
  assert.equal(r.status, 204);
  r = await auth(request(app).get('/api/recurring'));
  assert.equal(r.body.items.length, 0);
});

test('Trợ lý AI: chế độ luật khi chưa cấu hình và gọi mô hình khi có cấu hình', async () => {
  let r = await auth(request(app).post('/api/ai/chat')).send({
    messages: [{ role: 'user', content: 'Tháng này tôi chi bao nhiêu?' }],
  });
  assert.equal(r.status, 200);
  assert.equal(r.body.source, 'rules');
  r = await auth(request(app).post('/api/ai/chat')).send({ messages: [] });
  assert.equal(r.status, 400);

  const saved = { ...config.ai };
  const realFetch = global.fetch;
  let sent;
  global.fetch = async (url, opts) => {
    sent = { url, body: JSON.parse(opts.body), headers: opts.headers };
    return { ok: true, status: 200, json: async () => ({ content: [{ type: 'text', text: 'Bạn đã chi 0 ₫.' }] }) };
  };
  Object.assign(config.ai, { provider: 'anthropic', apiKey: 'test-key', model: 'claude-test' });
  try {
    r = await auth(request(app).get('/api/ai/status'));
    assert.equal(r.body.enabled, true);
    r = await auth(request(app).post('/api/ai/chat')).send({
      messages: [
        { role: 'assistant', content: 'Xin chào' },
        { role: 'user', content: 'Tháng này tôi chi bao nhiêu?' },
      ],
    });
    assert.equal(r.body.source, 'llm');
    assert.equal(r.body.reply, 'Bạn đã chi 0 ₫.');
    assert.match(sent.url, /\/v1\/messages$/);
    assert.equal(sent.headers['x-api-key'], 'test-key');
    assert.equal(sent.body.model, 'claude-test');
    assert.equal(sent.body.messages[0].role, 'user', 'bỏ tin nhắn mở đầu của trợ lý');
    assert.match(sent.body.system, /Dữ liệu tài chính/);

    Object.assign(config.ai, {
      provider: 'openai',
      baseUrl: 'http://localhost:11434/v1',
      apiKey: '',
      model: 'llama3.1',
    });
    global.fetch = async (url, opts) => {
      sent = { url, body: JSON.parse(opts.body) };
      return {
        ok: true,
        status: 200,
        json: async () => ({ choices: [{ message: { content: 'Trả lời từ Ollama' } }] }),
      };
    };
    r = await auth(request(app).post('/api/ai/chat')).send({
      messages: [{ role: 'user', content: 'Gợi ý tiết kiệm' }],
    });
    assert.equal(r.body.reply, 'Trả lời từ Ollama');
    assert.equal(sent.url, 'http://localhost:11434/v1/chat/completions');
    assert.equal(sent.body.messages[0].role, 'system');

    global.fetch = async () => {
      throw new Error('mạng lỗi');
    };
    r = await auth(request(app).post('/api/ai/chat')).send({ messages: [{ role: 'user', content: 'Hỏi' }] });
    assert.equal(r.body.source, 'rules', 'lỗi mô hình thì trả lời dự phòng');
  } finally {
    global.fetch = realFetch;
    Object.assign(config.ai, saved);
  }
});

test('Không xóa được đối tượng đang có giao dịch, dữ liệu giữ nguyên', async () => {
  // Ví riêng: test giao dịch định kỳ ở trên đã xóa ví cash.
  let r = await auth(request(app).post('/api/wallets')).send({ id: 'w_person', name: 'Ví đối tượng', opening: 500000 });
  assert.equal(r.status, 201);
  r = await auth(request(app).post('/api/people')).send({ id: 'minh', name: 'Minh', group: 'Bạn bè' });
  assert.equal(r.status, 201);
  const person = r.body;
  r = await auth(request(app).post('/api/transactions')).send({
    id: 'lend_minh',
    kind: 'lend',
    amount: 200000,
    walletId: 'w_person',
    personId: 'minh',
    note: 'Cho Minh mượn',
    date: '2026-10-10T02:00:00Z',
  });
  assert.equal(r.status, 201);
  const entry = r.body;
  const balance = (await auth(request(app).get('/api/wallets/w_person'))).body.balance;
  assert.equal(balance, 300000);

  r = await auth(request(app).delete('/api/people/minh'));
  assert.equal(r.status, 409);
  assert.equal(r.body.error.code, 'HAS_REFERENCES');

  r = await auth(request(app).get('/api/people/minh'));
  assert.equal(r.status, 200, 'đối tượng vẫn còn');
  assert.deepEqual(r.body, person);
  r = await auth(request(app).get('/api/transactions/lend_minh'));
  assert.equal(r.status, 200, 'giao dịch vẫn còn');
  assert.deepEqual(r.body, entry, 'giao dịch không bị thay đổi');
  r = await auth(request(app).get('/api/transactions?personId=minh'));
  assert.equal(r.body.total, 1);
  assert.equal((await auth(request(app).get('/api/wallets/w_person'))).body.balance, balance);

  // Hết giao dịch tham chiếu thì xóa được: 409 ở trên đúng là do ràng buộc.
  assert.equal((await auth(request(app).delete('/api/transactions/lend_minh'))).status, 204);
  assert.equal((await auth(request(app).delete('/api/people/minh'))).status, 204);
  assert.equal((await auth(request(app).get('/api/people/minh'))).status, 404);
});

test('Khoản điều chỉnh số dư không cần danh mục, thu chi thường vẫn bắt buộc', async () => {
  let r = await auth(request(app).post('/api/wallets')).send({
    id: 'w_adjust',
    name: 'Ví điều chỉnh',
    opening: 100000,
  });
  assert.equal(r.status, 201);
  const base = { kind: 'income', amount: 50000, walletId: 'w_adjust', date: '2026-11-01T02:00:00Z' };

  r = await auth(request(app).post('/api/transactions')).send({ ...base, id: 'normal_no_cat' });
  assert.equal(r.status, 400, 'thu thường thiếu danh mục bị từ chối');

  r = await auth(request(app).post('/api/transactions')).send({
    ...base,
    id: 'adj_up',
    adjustment: true,
    categoryId: 'salary',
    note: 'Điều chỉnh số dư',
    excluded: true,
  });
  assert.equal(r.status, 201);
  assert.equal(r.body.adjustment, true);
  assert.equal(r.body.categoryId, null, 'khoản điều chỉnh không giữ danh mục');
  assert.equal((await auth(request(app).get('/api/wallets/w_adjust'))).body.balance, 150000);

  // Cờ adjustment chỉ có nghĩa với thu/chi.
  r = await auth(request(app).post('/api/wallets')).send({ id: 'w_adjust2', name: 'Ví phụ', opening: 0 });
  r = await auth(request(app).post('/api/transactions')).send({
    id: 'adj_transfer',
    kind: 'transfer',
    amount: 10000,
    walletId: 'w_adjust',
    destinationId: 'w_adjust2',
    adjustment: true,
    date: '2026-11-02T02:00:00Z',
  });
  assert.equal(r.status, 201);
  assert.equal(r.body.adjustment, false);
});
