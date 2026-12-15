const { test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { once } = require('node:events');
const admin = require('firebase-admin');
const mongoose = require('mongoose');
const app = require('./server');

const Invoice = mongoose.model('Invoice');
const Expense = mongoose.model('Expense');
const User = mongoose.model('User');
let server;

before(async () => {
    admin.initializeApp({ projectId: 'kuberai-test' });
    server = app.listen(0, '127.0.0.1');
    await once(server, 'listening');
});
after(async () => {
    server.close();
    await admin.app().delete();
});

beforeEach(t => {
    t.mock.method(admin.auth(), 'verifyIdToken', async token => {
        if (token !== 'valid') throw new Error('Invalid token');
        return { uid: 'owner' };
    });
});

function request(path, method, body, token = 'valid') {
    return fetch(`http://127.0.0.1:${server.address().port}/api/${path}`, {
        method,
        headers: {
            'Content-Type': 'application/json',
            ...(token ? { Authorization: 'Bearer ' + token } : {})
        },
        body: JSON.stringify(body)
    });
}

test('rejects absent and invalid credentials', async () => {
    for (const token of ['', 'invalid']) {
        const response = await request('expenses', 'POST', {}, token);
        assert.equal(response.status, 401);
    }
});

test('budget updates target the signed-in account', async t => {
    const update = t.mock.method(User, 'findOneAndUpdate', async () => {});
    const response = await request('user/budget', 'PUT', { uid: 'other', monthlyBudget: 5000 });
    assert.equal(response.status, 200);
    assert.deepEqual(update.mock.calls[0].arguments.slice(0, 2),
        [{ uid: 'owner' }, { $set: { monthlyBudget: 5000 } }]);
});

test('expense validation rejects missing descriptions and nonpositive amounts', async t => {
    const save = t.mock.method(Expense.prototype, 'save', async () => {});
    for (const body of [{ amount: 1 }, { description: 'Tea', amount: -1 }, { description: 'Tea', amount: 0 }]) {
        assert.equal((await request('expenses', 'POST', body)).status, 400);
    }
    assert.equal(save.mock.callCount(), 0);
});

test('manual expenses normalize tags and take ownership from the token', async t => {
    t.mock.method(Expense.prototype, 'save', async () => {});
    const response = await request('expenses', 'POST', {
        description: 'Tea', amount: '15.50', tags: ' Food, ,Travel ', userId: 'other'
    });
    assert.equal(response.status, 201);
    const { data } = await response.json();
    assert.equal(data.userId, 'owner');
    assert.equal(data.amount, 15.5);
    assert.deepEqual(data.tags, ['food', 'travel']);
});

test('paying and undoing link the expense to the same invoice and user', async t => {
    const invoice = { _id: '123', vendor: 'Power', amount: 120, category: 'Utilities', isPaid: false, async save() {} };
    t.mock.method(Invoice, 'findOne', async () => invoice);
    const save = t.mock.method(Expense.prototype, 'save', async () => {});
    const remove = t.mock.method(Expense, 'findOneAndDelete', async () => {});
    const toggle = () => request('invoices/123/toggle-paid', 'PATCH', {});
    assert.equal((await toggle()).status, 200);
    assert.equal(invoice.isPaid, true);
    const entry = save.mock.calls[0].this;
    assert.equal(entry.linkedInvoiceId, '123');
    assert.equal(entry.userId, 'owner');
    assert.equal(entry.amount, 120);
    assert.equal((await toggle()).status, 200);
    assert.equal(invoice.isPaid, false);
    assert.equal(save.mock.callCount(), 1);
    assert.deepEqual(remove.mock.calls[0].arguments[0], { userId: 'owner', linkedInvoiceId: '123' });
});

test('unavailable invoice returns 404 and creates no expense', async t => {
    const find = t.mock.method(Invoice, 'findOne', async () => null);
    const save = t.mock.method(Expense.prototype, 'save', async () => {});
    const response = await request('invoices/123/toggle-paid', 'PATCH', {});
    assert.equal(response.status, 404);
    assert.deepEqual(find.mock.calls[0].arguments[0], { _id: '123', userId: 'owner' });
    assert.equal(save.mock.callCount(), 0);
});
