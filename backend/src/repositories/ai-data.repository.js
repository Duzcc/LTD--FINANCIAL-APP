const { Transaction, Wallet, Category, Person, Budget } = require('../models');

const FIELDS = 'clientId kind amount date dueDate categoryId personId walletId note excluded';

// ví, danh mục, đối tượng, ngân sách ít nên lấy hết; giao dịch thì để công cụ AI hỏi đúng phần cần
async function smallLists(user) {
  const [wallets, categories, people, budgets] = await Promise.all(
    [Wallet, Category, Person, Budget].map((m) => m.find({ user })),
  );
  return {
    wallets: wallets.map((d) => d.toJSON()),
    categories: categories.map((d) => d.toJSON()),
    people: people.map((d) => d.toJSON()),
    budgets: budgets.map((d) => d.toJSON()),
  };
}

// số dư = số dư ban đầu + biến động, cộng ngay trong CSDL theo ví và loại giao dịch
function walletFlows(user) {
  return Promise.all([
    Transaction.aggregate([
      { $match: { user } },
      { $group: { _id: { walletId: '$walletId', kind: '$kind' }, amount: { $sum: '$amount' } } },
    ]),
    Transaction.aggregate([
      { $match: { user, kind: 'transfer', destinationId: { $ne: null } } },
      { $group: { _id: '$destinationId', amount: { $sum: '$amount' } } },
    ]),
  ]);
}

const sumOf = async (match) => {
  const [r] = await Transaction.aggregate([{ $match: match }, { $group: { _id: null, amount: { $sum: '$amount' } } }]);
  return r ? r.amount : 0;
};

async function find(match, { sort, limit }) {
  const docs = await Transaction.find(match, FIELDS).sort(sort).limit(limit).lean();
  return docs.map(({ clientId, _id, ...rest }) => ({ id: clientId, ...rest }));
}

const group = (match, id) =>
  Transaction.aggregate([{ $match: match }, { $group: { _id: id, amount: { $sum: '$amount' }, count: { $sum: 1 } } }]);

async function span(user) {
  const [r] = await Transaction.aggregate([
    { $match: { user } },
    { $group: { _id: null, from: { $min: '$date' }, to: { $max: '$date' }, count: { $sum: 1 } } },
  ]);
  return r || { from: null, to: null, count: 0 };
}

module.exports = { smallLists, walletFlows, sumOf, find, group, span };
