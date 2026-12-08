const jwt = require('jsonwebtoken');
const config = require('../config');
const repo = require('../repositories/ai-data.repository');
const users = require('../repositories/user.repository');
const L = require('../domain/ledger');
const { KINDS, isIncome, isExpense } = require('../domain/constants');
const { buildSnapshot, converter } = require('../domain/snapshot');
const { unauthorized } = require('../utils/errors');

const MAX_ROWS = 5000;
const GROUP_KEYS = ['kind', 'categoryId', 'personId', 'month', 'note'];
// khóa riêng cho quyền đọc dữ liệu của AI, không dùng thay phiên đăng nhập được
const secret = () => `${config.jwtSecret}:ai-data`;

const signToken = (user) =>
  jwt.sign({ sub: String(user._id) }, secret(), { algorithm: 'HS256', expiresIn: '2m', audience: 'ai-data' });

async function userFromToken(token) {
  let sub;
  try {
    ({ sub } = jwt.verify(token, secret(), { algorithms: ['HS256'], audience: 'ai-data' }));
  } catch {
    throw unauthorized();
  }
  const user = await users.findById(sub);
  if (!user) throw unauthorized();
  return user;
}

const VARIANTS = {
  a: 'aàáảãạăằắẳẵặâầấẩẫậ',
  e: 'eèéẻẽẹêềếểễệ',
  i: 'iìíỉĩị',
  o: 'oòóỏõọôồốổỗộơờớởỡợ',
  u: 'uùúủũụưừứửữự',
  y: 'yỳýỷỹỵ',
  d: 'dđ',
};
const fold = (s) =>
  String(s || '')
    .toLowerCase()
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/đ/g, 'd');
// "pho" phải khớp cả "Phở" trong CSDL nên mỗi nguyên âm thành một nhóm có dấu và không dấu
const foldPattern = (q) =>
  [...fold(q)]
    .map((ch) =>
      VARIANTS[ch] ? `[${VARIANTS[ch]}${VARIANTS[ch].toUpperCase()}]` : ch.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'),
    )
    .join('');

const shortNote = (note) =>
  String(note || '')
    .toLowerCase()
    .split(/\s+/)
    .filter(Boolean)
    .join(' ')
    .slice(0, 40);
const when = (v) => {
  const d = v ? new Date(v) : null;
  return d && !Number.isNaN(d.getTime()) ? d : null;
};
const tzOf = (v) => (/^[+-]\d{2}:\d{2}$/.test(v || '') ? v : process.env.TZ);

function baseMatch(user, body) {
  const m = { user: user._id };
  if (!body.includeExcluded) m.excluded = { $ne: true };
  if (Array.isArray(body.kinds)) m.kind = { $in: body.kinds.filter((k) => KINDS[k]) };
  const from = when(body.from);
  const to = when(body.to);
  if (from || to) m.date = { ...(from && { $gte: from }), ...(to && { $lt: to }) };
  return m;
}

// đổi số tiền mỗi ví về đơn vị tiền tệ của người dùng, ví không đổi được thì bỏ như snapshot cũ
function currencyOf(user, wallets) {
  const convert = converter(user);
  const cur = Object.fromEntries(wallets.map((w) => [w.id, w.currency]));
  return (amount, walletId) => convert(amount, cur[walletId]);
}

function budgetUsed(user, b, wallets) {
  const { start, end } = L.budgetBounds(b);
  const match = {
    user: user._id,
    excluded: { $ne: true },
    kind: { $in: Object.keys(KINDS).filter((k) => (b.income ? isIncome(k) : isExpense(k))) },
    date: { $gte: start, $lt: new Date(end.getFullYear(), end.getMonth(), end.getDate() + 1) },
    walletId: b.walletId || { $in: wallets.filter((w) => w.currency === b.currency).map((w) => w.id) },
  };
  if (b.categoryId) match.categoryId = b.categoryId;
  return repo.sumOf(match);
}

// snapshot gửi AI chỉ còn ví, danh mục, đối tượng, ngân sách; số dư và số đã dùng tính bằng truy vấn cộng
async function liteSnapshot(user, now = new Date()) {
  const lists = await repo.smallLists(user._id);
  const [flows, inbound] = await repo.walletFlows(user._id);
  const balances = Object.fromEntries(lists.wallets.map((w) => [w.id, w.opening]));
  for (const f of flows) {
    if (f._id.walletId in balances) balances[f._id.walletId] += f.amount * KINDS[f._id.kind].sign;
  }
  for (const f of inbound) if (f._id in balances) balances[f._id] += f.amount;
  const covering = lists.budgets.filter((b) => L.budgetCoversDate(b, now));
  const used = await Promise.all(covering.map((b) => budgetUsed(user, b, lists.wallets)));
  const usedById = new Map(covering.map((b, i) => [b.id, used[i]]));
  return buildSnapshot({ ...lists, entries: [] }, user, {
    now,
    balanceOf: (id) => balances[id] ?? 0,
    usedOf: (b) => usedById.get(b.id) ?? 0,
  });
}

async function transactions(user, body) {
  const { wallets, categories } = await repo.smallLists(user._id);
  const match = baseMatch(user, body);
  if (body.labeled) {
    match.categoryId = { $ne: null };
    match.note = { $regex: /\S/ };
  }
  const q = fold(body.query).trim();
  if (q) {
    const ids = categories.filter((c) => fold(c.name).includes(q)).map((c) => c.id);
    match.$or = [{ note: { $regex: new RegExp(foldPattern(q), 'i') } }, { categoryId: { $in: ids } }];
  }
  const sort = { amount_desc: { amount: -1 }, date_desc: { date: -1 } }[body.order] || { date: 1 };
  const limit = Math.min(Math.max(Number(body.limit) || MAX_ROWS, 1), MAX_ROWS);
  const convert = currencyOf(user, wallets);
  const rows = [];
  for (const e of await repo.find(match, { sort, limit })) {
    const amount = convert(e.amount, e.walletId);
    if (amount == null) continue;
    rows.push({
      id: e.id,
      kind: e.kind,
      amount,
      date: new Date(e.date).toISOString(),
      dueDate: e.dueDate ? new Date(e.dueDate).toISOString() : null,
      categoryId: e.categoryId || null,
      personId: e.personId || null,
      walletId: e.walletId,
      note: (e.note || '').slice(0, 300),
      excluded: Boolean(e.excluded),
    });
  }
  return { transactions: rows };
}

async function totals(user, body) {
  const by = (Array.isArray(body.by) ? body.by : []).filter((k) => GROUP_KEYS.includes(k));
  const fields = {
    kind: '$kind',
    categoryId: '$categoryId',
    personId: '$personId',
    month: { $dateToString: { format: '%Y-%m', date: '$date', timezone: tzOf(body.tz) } },
    note: '$note',
  };
  const id = { walletId: '$walletId', ...Object.fromEntries(by.map((k) => [k, fields[k]])) };
  const { wallets } = await repo.smallLists(user._id);
  const convert = currencyOf(user, wallets);
  const merged = new Map();
  for (const g of await repo.group(baseMatch(user, body), id)) {
    const amount = convert(g.amount, g._id.walletId);
    if (amount == null) continue;
    const row = Object.fromEntries(by.map((k) => [k, k === 'note' ? shortNote(g._id.note) : (g._id[k] ?? null)]));
    const key = JSON.stringify(row);
    const prev = merged.get(key) || { ...row, amount: 0, count: 0 };
    prev.amount += amount;
    prev.count += g.count;
    merged.set(key, prev);
  }
  return { rows: [...merged.values()] };
}

async function span(user) {
  const r = await repo.span(user._id);
  const day = (d) => (d ? new Date(d).toLocaleDateString('en-CA') : null);
  return { from: day(r.from), to: day(r.to), transaction_count: r.count };
}

module.exports = { signToken, userFromToken, liteSnapshot, transactions, totals, span, foldPattern };
