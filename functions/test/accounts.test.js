const test = require('node:test');
const assert = require('node:assert');
const { emailKey } = require('../src/accounts');

test('emailKey: trimmed and lowercased, like the app', () => {
  assert.strictEqual(emailKey('  Sam.Khan@Example.COM '), 'sam.khan@example.com');
});

test('emailKey: nothing usable gives null', () => {
  assert.strictEqual(emailKey(undefined), null);
  assert.strictEqual(emailKey(''), null);
  assert.strictEqual(emailKey('   '), null);
  assert.strictEqual(emailKey('a/b@example.com'), null); // not a valid doc id
});
