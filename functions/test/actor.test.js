const test = require('node:test');
const assert = require('node:assert');
const { appUserId } = require('../src/actor');

test('app users are found whatever label the trigger sends', () => {
  assert.strictEqual(appUserId({ authType: 'app_user', authId: 'uid1' }), 'uid1');
  assert.strictEqual(appUserId({ authType: 'unknown', authId: 'uid1' }), 'uid1');
  assert.strictEqual(appUserId({ authId: 'uid1' }), 'uid1');
});

test('the server, service accounts and nobody are not app users', () => {
  assert.strictEqual(appUserId({ authType: 'system', authId: 'x' }), null);
  assert.strictEqual(appUserId({ authType: 'service_account', authId: 'x' }), null);
  assert.strictEqual(appUserId({ authType: 'unknown', authId: 'sa@proj.iam.gserviceaccount.com' }), null);
  assert.strictEqual(appUserId({ authType: 'unauthenticated' }), null);
  assert.strictEqual(appUserId({}), null);
});
