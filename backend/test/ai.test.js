process.env.NODE_ENV = 'test';
process.env.AUTH_RATE_LIMIT = '1000';
process.env.AI_PROVIDER = '';
process.env.AI_RATE_LIMIT = '1000';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const calls = [];
let stub;
let mode = 'ok';

function startStub() {
  const s = express();
  s.use(express.json({ limit: '20mb' }));
  s.use((req, res, next) => {
    calls.push({ path: req.path, key: req.get('x-api-key'), body: req.body, type: req.get('content-type') });
    if (mode === 'down' && req.path !== '/health') return res.status(503).json({ detail: 'down' });
    next();
  });
  s.get('/health', (_q, r) =>
    r.json({ status: mode === 'down' ? 'down' : 'ok', version: '1.0.0', assistant: 'rules' }),
  );
  // giống AI service thật: snapshot không có giao dịch, công cụ hỏi lại Backend phần cần
  s.post('/v1/chat', async (q, r) => {
    const d = q.body.data;
    const res = await fetch(`${d.url}/totals`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${d.token}`, 'x-api-key': 'stub-key' },
      body: JSON.stringify({ kinds: ['expense'], by: ['categoryId'] }),
    });
    const { rows } = await res.json();
    r.json({
      reply: `Có ${rows.reduce((n, x) => n + x.count, 0)} giao dịch`,
      provider: 'rules',
      toolsUsed: ['get_overview'],
      actions: [{ type: 'create_transaction', data: { amount: 1 } }],
    });
  });
  s.post('/v1/chat/stream', (_q, r) => {
    r.set('content-type', 'text/event-stream');
    const ev = (e) => r.write(`data: ${JSON.stringify(e)}\n\n`);
    ev({ type: 'step', text: 'Đang xem tổng quan thu chi' });
    for (const w of ['Tháng', ' này', ' ổn']) ev({ type: 'delta', text: w });
    ev({
      type: 'done',
      reply: 'Tháng này ổn',
      provider: 'rules',
      toolsUsed: ['get_overview'],
      actions: [
        { type: 'show_report', data: { key: 'x' } },
        { type: 'create_transaction', data: { amount: 1 } },
      ],
    });
    r.end();
  });
  s.post('/v1/categorize', (q, r) =>
    r.json({
      predictions: [{ categoryId: q.body.categories[0].id, probability: 0.9 }],
      personalWeight: q.body.history.length ? 0.5 : 0,
      modelVersion: 't',
    }),
  );
  s.post('/v1/forecast', (q, r) => r.json({ projected: 123, now: q.body.snapshot.now }));
  s.post('/v1/anomalies', (_q, r) => r.status(500).json({}));
  s.post('/v1/budgets/recommend', (q, r) => r.json({ suggestions: [], savingsRate: q.body.savingsRate }));
  s.post('/v1/search', (q, r) => r.json({ filters: {}, hits: [], query: q.body.query }));
  s.post('/v1/receipts/parse-text', (_q, r) => r.json({ total: 46000 }));
  s.post('/v1/receipts/scan', (_q, r) => r.status(501).json({ detail: 'Máy chủ chưa có mô hình thị giác' }));
  return new Promise((resolve) => {
    const srv = http.createServer(s).listen(0, () => resolve(srv));
  });
}

let app;
let api;
let token;
let backend;
const request = require('supertest');
const { connectTestDb, disconnectTestDb } = require('./helpers/db');
const { signup } = require('./helpers/auth');
const auth = (r) => r.set('Authorization', `Bearer ${token}`);

before(async () => {
  stub = await startStub();
  process.env.AI_SERVICE_URL = process.env.E2E_AI_URL || `http://127.0.0.1:${stub.address().port}`;
  process.env.AI_SERVICE_KEY = process.env.E2E_AI_KEY || 'stub-key';
  // AI service gọi ngược về Backend nên Backend phải nghe trên một cổng thật
  backend = await new Promise((resolve) => {
    const srv = http.createServer((req, res) => app(req, res)).listen(0, () => resolve(srv));
  });
  process.env.AI_CALLBACK_URL = `http://127.0.0.1:${backend.address().port}`;
  app = require('../src/app');
  api = () => request(app);
  await connectTestDb('finance_app_ai_test');
  token = (await signup(app, 'Trợ Lý', 'ai@test.vn', 'Matkhau1')).token;
  const now = new Date();
  const changes = [
    {
      entity: 'entries',
      action: 'upsert',
      id: 'tx1',
      data: {
        kind: 'expense',
        amount: 45000,
        date: now.toISOString(),
        walletId: 'cash',
        categoryId: 'food',
        note: 'Phở bò',
      },
    },
    {
      entity: 'entries',
      action: 'upsert',
      id: 'tx2',
      data: {
        kind: 'expense',
        amount: 30000,
        date: now.toISOString(),
        walletId: 'cash',
        categoryId: 'transport',
        note: 'Grab đi làm',
      },
    },
  ];
  const s = await auth(api().post('/api/sync/batch')).send({ ops: changes });
  assert.equal(s.status, 200, JSON.stringify(s.body));
});
after(async () => {
  await disconnectTestDb();
  stub.close();
  backend.close();
});

const e2e = Boolean(process.env.E2E_AI_URL);

test('status báo AI service sẵn sàng', async () => {
  const r = await auth(api().get('/api/ai/status'));
  assert.equal(r.status, 200);
  assert.equal(r.body.provider, 'ai-service');
  assert.ok(r.body.features.includes('forecast'));
});

test('chat gửi snapshot gọn, AI tự hỏi lại dữ liệu cần (không lộ thông tin tài khoản)', { skip: e2e }, async () => {
  calls.length = 0;
  const r = await auth(api().post('/api/ai/chat')).send({
    messages: [{ role: 'user', content: 'tháng này chi bao nhiêu' }],
  });
  assert.equal(r.status, 200);
  assert.equal(r.body.source, 'ai-service');
  assert.equal(r.body.reply, 'Có 2 giao dịch');
  assert.equal(r.body.actions[0].type, 'create_transaction');
  const c = calls.find((x) => x.path === '/v1/chat');
  assert.equal(c.key, 'stub-key');
  const snap = c.body.snapshot;
  assert.match(snap.now, /[+-]\d\d:\d\d$/);
  assert.ok(snap.wallets.length && snap.categories.length);
  assert.equal(snap.transactions.length, 0);
  assert.equal(snap.wallets.find((w) => w.id === 'cash').balance, -75000);
  assert.match(c.body.data.url, /\/api\/ai-data$/);
  assert.equal(c.body.shareData, true);
  assert.ok(!JSON.stringify(c.body).includes('ai@test.vn'));
  assert.ok(!JSON.stringify(c.body).includes('password'));
});

test('categorize gửi lịch sử cá nhân hóa', { skip: e2e }, async () => {
  calls.length = 0;
  const r = await auth(api().post('/api/ai/categorize')).send({ text: 'phở', income: false });
  assert.equal(r.status, 200);
  assert.equal(r.body.personalWeight, 0.5);
  assert.equal(calls[0].body.history.length, 2);
  assert.equal((await auth(api().post('/api/ai/categorize')).send({})).status, 400);
});

test('các API phân tích và lỗi dịch vụ', { skip: e2e }, async () => {
  assert.equal((await auth(api().get('/api/ai/forecast'))).body.projected, 123);
  const a = await auth(api().get('/api/ai/anomalies'));
  assert.equal(a.status, 503);
  assert.equal(a.body.error.code, 'AI_UNAVAILABLE');
  const ins = await auth(api().get('/api/ai/insights'));
  assert.equal(ins.status, 200);
  assert.equal(ins.body.anomalies, null);
  assert.equal(ins.body.forecast.projected, 123);
  assert.equal((await auth(api().get('/api/ai/budgets/recommend?savingsRate=0.3'))).body.savingsRate, 0.3);
  assert.equal((await auth(api().get('/api/ai/budgets/recommend?savingsRate=2'))).status, 400);
  assert.equal((await auth(api().post('/api/ai/search')).send({ query: 'cafe' })).body.query, 'cafe');
  assert.equal((await auth(api().post('/api/ai/receipts/text')).send({ text: 'TỔNG 46.000' })).body.total, 46000);
});

test('đọc ảnh hóa đơn: chuyển multipart, 501 khi máy chủ không hỗ trợ', { skip: e2e }, async () => {
  calls.length = 0;
  const image = Buffer.from('fake-jpeg').toString('base64');
  const r = await auth(api().post('/api/ai/receipts/scan')).send({ image, mediaType: 'image/jpeg' });
  assert.equal(r.status, 501);
  assert.equal(r.body.error.code, 'AI_NOT_SUPPORTED');
  assert.match(calls[0].type, /multipart\/form-data/);
  assert.equal((await auth(api().post('/api/ai/receipts/scan')).send({ image, mediaType: 'image/gif' })).status, 400);
});

test('chat lùi về trợ lý luật khi AI service sập', { skip: e2e }, async () => {
  mode = 'down';
  const r = await auth(api().post('/api/ai/chat')).send({ messages: [{ role: 'user', content: 'tổng quan' }] });
  mode = 'ok';
  assert.equal(r.status, 200);
  assert.equal(r.body.source, 'rules');
  assert.ok(r.body.reply.length > 0);
});

const sse = (r) =>
  r.buffer(true).parse((res, cb) => {
    let text = '';
    res.on('data', (c) => (text += c));
    res.on('end', () => cb(null, text));
  });
const eventsOf = (body) =>
  body
    .split('\n\n')
    .filter((p) => p.startsWith('data: '))
    .map((p) => JSON.parse(p.slice(6)));

test('chat stream gửi từng bước, từng chữ và lưu lịch sử', { skip: e2e }, async () => {
  await auth(api().delete('/api/ai/history'));
  const r = await sse(
    auth(api().post('/api/ai/chat/stream')).send({ messages: [{ role: 'user', content: 'tổng quan' }] }),
  );
  assert.equal(r.status, 200);
  assert.match(r.headers['content-type'], /text\/event-stream/);
  const events = eventsOf(r.body);
  assert.deepEqual(
    events.map((e) => e.type),
    ['step', 'delta', 'delta', 'delta', 'done'],
  );
  assert.equal(events.at(-1).reply, 'Tháng này ổn');
  const h = await auth(api().get('/api/ai/history'));
  assert.deepEqual(
    h.body.messages.map((m) => [m.role, m.text]),
    [
      ['user', 'tổng quan'],
      ['assistant', 'Tháng này ổn'],
    ],
  );
  // đề xuất ghi giao dịch đã qua thì không lưu lại
  assert.deepEqual(
    h.body.messages[1].actions.map((a) => a.type),
    ['show_report'],
  );
  await auth(api().delete('/api/ai/history'));
  assert.equal((await auth(api().get('/api/ai/history'))).body.messages.length, 0);
});

test('chat stream lùi về trợ lý luật khi AI service sập', { skip: e2e }, async () => {
  mode = 'down';
  const r = await sse(
    auth(api().post('/api/ai/chat/stream')).send({ messages: [{ role: 'user', content: 'tổng quan' }] }),
  );
  mode = 'ok';
  const events = eventsOf(r.body);
  assert.equal(events.at(-1).type, 'done');
  assert.equal(events.at(-1).source, 'rules');
  assert.equal((await auth(api().post('/api/ai/chat/stream')).send({ messages: [] })).status, 400);
});

test('AI hỏi dữ liệu: chỉ trả đúng phần lọc, cộng trong CSDL', { skip: e2e }, async () => {
  const aiData = require('../src/services/ai-data.service');
  const users = require('../src/repositories/user.repository');
  const user = await users.findById(JSON.parse(Buffer.from(token.split('.')[1], 'base64url')).sub);
  const ask = (path, body, t = aiData.signToken(user), key = 'stub-key') =>
    api().post(`/api/ai-data${path}`).set('Authorization', `Bearer ${t}`).set('x-api-key', key).send(body);

  assert.equal((await ask('/totals', {}, token)).status, 401, 'token đăng nhập không dùng thay được');
  assert.equal((await ask('/totals', {}, undefined, 'sai')).status, 401);

  const pho = await ask('/transactions', { query: 'pho' });
  assert.deepEqual(
    pho.body.transactions.map((t) => t.note),
    ['Phở bò'],
  );
  const byCategory = await ask('/transactions', { query: 'đi lại', limit: 5 });
  assert.deepEqual(
    byCategory.body.transactions.map((t) => t.id),
    ['tx2'],
  );
  const later = await ask('/transactions', { from: new Date(Date.now() + 86400000).toISOString() });
  assert.equal(later.body.transactions.length, 0);

  const t = await ask('/totals', { kinds: ['expense'], by: ['categoryId'] });
  const sums = Object.fromEntries(t.body.rows.map((r) => [r.categoryId, r.amount]));
  assert.deepEqual(sums, { food: 45000, transport: 30000 });
  const month = await ask('/totals', { by: ['month', 'note'], tz: '+07:00' });
  assert.ok(month.body.rows.some((r) => r.note === 'phở bò' && /^\d{4}-\d{2}$/.test(r.month)));

  const span = await ask('/span', {});
  assert.equal(span.body.transaction_count, 2);
});

test('tắt cho AI đọc dữ liệu thì AI service được báo không gửi ra ngoài', { skip: e2e }, async () => {
  const off = await auth(api().put('/api/auth/me')).send({ aiDataSharing: false });
  assert.equal(off.status, 200, JSON.stringify(off.body));
  assert.equal((await auth(api().get('/api/auth/me'))).body.user.aiDataSharing, false);
  calls.length = 0;
  await auth(api().post('/api/ai/chat')).send({ messages: [{ role: 'user', content: 'tháng này chi bao nhiêu' }] });
  assert.equal(calls.find((x) => x.path === '/v1/chat').body.shareData, false);
  await auth(api().put('/api/auth/me')).send({ aiDataSharing: true });
});

test('E2E với AI service thật', { skip: !e2e }, async () => {
  const c = await auth(api().post('/api/ai/chat')).send({ messages: [{ role: 'user', content: 'ghi giúp grab 30k' }] });
  assert.equal(c.body.source, 'ai-service');
  assert.equal(c.body.actions[0].data.amount, 30000);
  // số liệu do công cụ của AI tra lại Backend, không có sẵn trong snapshot
  const q = await auth(api().post('/api/ai/chat')).send({
    messages: [{ role: 'user', content: 'tháng này tôi chi bao nhiêu' }],
  });
  assert.match(q.body.reply, /75[.,]000/, q.body.reply);
  for (const path of ['/api/ai/forecast', '/api/ai/anomalies', '/api/ai/budgets/recommend', '/api/ai/insights']) {
    const r = await auth(api().get(path));
    assert.equal(r.status, 200, `${path}: ${JSON.stringify(r.body)}`);
  }
  const s = await auth(api().post('/api/ai/search')).send({ query: 'phở hôm nay' });
  assert.equal(s.body.hits[0].transactionId, 'tx1');
});
