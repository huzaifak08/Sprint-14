const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const { AccessToken } = require('livekit-server-sdk');
const { liveKit } = require('../src/calls/livekit');

const KEY = 'APItestkey';
const SECRET = 'a-test-secret-that-is-long-enough-123456';
const lk = liveKit({ url: 'wss://example.livekit.cloud', apiKey: KEY, apiSecret: SECRET });

const claims = (jwt) => JSON.parse(Buffer.from(jwt.split('.')[1], 'base64url').toString());

/** The Authorization header LiveKit sends: a JWT carrying the body's hash. */
async function signed(body, secret = SECRET) {
  const at = new AccessToken(KEY, secret);
  at.sha256 = crypto.createHash('sha256').update(body).digest('base64');
  return at.toJwt();
}

test('a join token: one room, the uid, microphone only, short-lived', async () => {
  const c = claims(await lk.token('uid1', 'call1', { name: 'Sara' }));
  assert.strictEqual(c.sub, 'uid1');
  assert.strictEqual(c.name, 'Sara');
  assert.strictEqual(c.video.room, 'call1');
  assert.strictEqual(c.video.roomJoin, true);
  assert.deepStrictEqual(c.video.canPublishSources, ['microphone']);
  assert.strictEqual(c.video.canPublishData, false);
  assert.ok(!c.video.roomAdmin && !c.video.roomCreate);
  assert.ok(c.exp - c.nbf <= 600);
});

test('webhook: only events signed with our secret, for this exact body', async () => {
  const body = JSON.stringify({
    event: 'participant_left', room: { name: 'call1' }, participant: { identity: 'uid1' },
  });
  const event = await lk.receive(body, await signed(body));
  assert.strictEqual(event.event, 'participant_left');
  assert.strictEqual(event.room.name, 'call1');
  assert.strictEqual(event.participant.identity, 'uid1');

  await assert.rejects(lk.receive(body, await signed(body, 'another-secret-that-is-long-enough-1')));
  await assert.rejects(lk.receive(body.replace('uid1', 'uid2'), await signed(body)), 'tampered body');
  await assert.rejects(lk.receive(body, undefined), 'no signature');
});

test('needs its configuration', () => {
  assert.throws(() => liveKit({ url: '', apiKey: KEY, apiSecret: SECRET }));
});
