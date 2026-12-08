const L = require('./ledger');
const { localIso } = require('../utils/time');

function converter(user) {
  const cur = user.currency || 'VND';
  const rates = user.rates instanceof Map ? Object.fromEntries(user.rates) : user.rates || {};
  const toVnd = (amount, c) => (c === 'VND' ? amount : rates[c] ? amount * rates[c] : null);
  return (amount, c) => {
    if (c === cur) return amount;
    const v = toVnd(amount, c);
    if (v == null) return null;
    if (cur === 'VND') return v;
    return rates[cur] ? v / rates[cur] : null;
  };
}

function buildSnapshot(state, user, { maxTransactions = 15000, now = new Date(), balanceOf, usedOf } = {}) {
  const convert = converter(user);
  const balance = balanceOf || ((id) => L.balance(state, id));
  const used = usedOf || ((b) => L.used(state, b));
  const walletCur = Object.fromEntries(state.wallets.map((w) => [w.id, w.currency]));
  const transactions = [];
  const sorted = [...state.entries].sort((a, b) => new Date(a.date) - new Date(b.date)).slice(-maxTransactions);
  for (const e of sorted) {
    const amount = convert(e.amount, walletCur[e.walletId]);
    if (amount == null) continue;
    transactions.push({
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
  return {
    currency: user.currency || 'VND',
    now: localIso(now),
    wallets: state.wallets
      .filter((w) => !w.excluded)
      .map((w) => ({
        id: w.id,
        name: w.name,
        currency: w.currency,
        savings: Boolean(w.savings),
        target: w.target || 0,
        balance: convert(balance(w.id), w.currency) ?? 0,
      })),
    categories: state.categories.map((c) => ({ id: c.id, name: c.name, income: Boolean(c.income) })),
    people: state.people.map((p) => ({ id: p.id, name: p.name })),
    transactions,
    budgets: state.budgets
      .filter((b) => L.budgetCoversDate(b, now))
      .map((b) => ({
        id: b.id,
        categoryId: b.categoryId || null,
        amount: convert(b.amount, b.currency) ?? b.amount,
        used: convert(used(b), b.currency) ?? 0,
        income: Boolean(b.income),
      })),
  };
}

const labeledHistory = (state, limit = 2000) =>
  state.entries
    .filter((e) => e.categoryId && e.note && e.note.trim())
    .slice(-limit)
    .map((e) => ({ text: e.note.slice(0, 500), categoryId: e.categoryId }));

module.exports = { buildSnapshot, labeledHistory, converter };
