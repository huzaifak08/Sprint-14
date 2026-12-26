const { test } = require('node:test');
const assert = require('node:assert');
const p = require('../src/projects');

// Midnight in Pakistan (UTC+5) is 19:00 UTC the day before: phones store
// dates at local midnight.
const pkDay = (y, m, d) => new Date(Date.UTC(y, m - 1, d) - 5 * 3600 * 1000);
// 10:00 in Pakistan, when the reminders run.
const pkTen = (y, m, d) => new Date(Date.UTC(y, m - 1, d, 5));

const kinds = (list) => list.map((r) => r.kind);

test('days are counted in Pakistan time', () => {
  assert.strictEqual(p.dayKey(pkDay(2026, 12, 22)), '2026-12-22');
  assert.strictEqual(p.daysBetween(pkDay(2026, 12, 22), pkTen(2027, 1, 4)), 13);
});

test('current stage is the furthest one with a date', () => {
  assert.strictEqual(p.currentStage({}), 'accountCreated');
  assert.strictEqual(p.currentStage({
    stageDates: { appSubmitted: pkDay(2026, 1, 1), productionApplied: pkDay(2026, 2, 1), released: null },
  }), 'productionApplied');
});

test('testing day 13 and 14 remind once each', () => {
  const project = { id: 'a', appName: 'Tippora', stageDates: { closedTesting: pkDay(2026, 12, 22) } };
  assert.deepStrictEqual(kinds(p.remindersFor(project, pkTen(2027, 1, 2))), []); // day 12
  const day13 = p.remindersFor(project, pkTen(2027, 1, 3));
  assert.deepStrictEqual(kinds(day13), ['project.testingLastDayTomorrow']);
  assert.match(day13[0].body, /^Tippora: day 13 of 14/);
  assert.strictEqual(day13[0].key, 'project_a_project.testingLastDayTomorrow_2027-01-03');
  assert.deepStrictEqual(kinds(p.remindersFor(project, pkTen(2027, 1, 4))), ['project.applyForProduction']);
  assert.deepStrictEqual(kinds(p.remindersFor(project, pkTen(2027, 1, 5))), []); // day 15
});

test('no testing reminder once production was applied for', () => {
  const project = {
    id: 'a',
    stageDates: { closedTesting: pkDay(2026, 12, 22), productionApplied: pkDay(2027, 1, 3) },
  };
  assert.deepStrictEqual(p.remindersFor(project, pkTen(2027, 1, 4)), []);
});

test('IARC late: day 7 after release, then every 7 days, until it comes', () => {
  const released = { id: 'b', appName: 'X', stageDates: { released: pkDay(2026, 5, 1) } };
  assert.deepStrictEqual(kinds(p.remindersFor(released, pkTen(2026, 5, 7))), []);
  assert.deepStrictEqual(kinds(p.remindersFor(released, pkTen(2026, 5, 8))), ['project.iarcOverdue']);
  assert.deepStrictEqual(kinds(p.remindersFor(released, pkTen(2026, 5, 9))), []);
  assert.deepStrictEqual(kinds(p.remindersFor(released, pkTen(2026, 5, 15))), ['project.iarcOverdue']);
  const done = { ...released, stageDates: { ...released.stageDates, iarcReceived: pkDay(2026, 5, 6) } };
  assert.deepStrictEqual(p.remindersFor(done, pkTen(2026, 5, 8)), []);
});

test('waiting: production access needs a package name; IARC after access', () => {
  assert.deepStrictEqual(p.waitingFor({ packageName: 'com.a.b' }), ['productionAccess']);
  assert.deepStrictEqual(p.waitingFor({ packageName: '' }), []);
  assert.deepStrictEqual(p.waitingFor({ stageDates: { productionGranted: pkDay(2026, 1, 1) } }), ['iarc']);
  assert.deepStrictEqual(p.waitingFor({
    stageDates: { productionGranted: pkDay(2026, 1, 1), iarcReceived: pkDay(2026, 1, 9) },
  }), []);
});

test('the summary Claude sees never carries secrets', () => {
  const s = p.waitingSummary({
    id: 'a', appName: 'A', packageName: 'com.a', email: 'c@x.com',
    password: 'secret', keystorePassword: 'k', backupCodes: ['1'],
  });
  assert.deepStrictEqual(Object.keys(s).sort(), ['appName', 'clientEmail', 'packageName', 'projectId', 'stage', 'waitingFor']);
});

const all = [
  { id: '1', appName: 'Tippora', packageName: 'com.tippora.app', email: 'one@gmail.com' },
  { id: '2', appName: 'Raza Meet', packageName: 'com.raza.meet', email: 'two@gmail.com' },
  { id: '3', appName: 'Raza Meet', packageName: 'com.raza.meet2', email: 'three@gmail.com' },
];

test('production access matches the package name exactly', () => {
  assert.strictEqual(p.matchProject(all, { type: 'productionAccess', packageName: 'COM.TIPPORA.APP' }).project.id, '1');
  assert.deepStrictEqual(p.matchProject(all, { type: 'productionAccess', packageName: 'com.other' }), { error: 'no-match' });
  assert.deepStrictEqual(p.matchProject(all, { type: 'productionAccess' }), { error: 'bad-report' });
});

test('IARC counts only Google Play notices, matched by name and address', () => {
  assert.deepStrictEqual(
    p.matchProject(all, { type: 'iarc', appName: 'Tippora', storefront: 'Microsoft' }),
    { error: 'not-google-play' },
  );
  assert.strictEqual(p.matchProject(all, { type: 'iarc', appName: ' tippora ', storefront: 'Google Play' }).project.id, '1');
  assert.deepStrictEqual(
    p.matchProject(all, { type: 'iarc', appName: 'Raza Meet', storefront: 'Google Play' }),
    { error: 'ambiguous' },
  );
  assert.strictEqual(p.matchProject(all, {
    type: 'iarc', appName: 'Raza Meet', storefront: 'Google Play', to: 'Three@Gmail.com',
  }).project.id, '3');
});

test('a report moves the project on once', () => {
  const now = new Date('2026-12-26T10:00:00Z');
  const emailDate = '2026-12-25T16:42:00Z';
  const granted = p.applyReport({ id: '1' }, { type: 'productionAccess', emailDate }, now);
  assert.strictEqual(granted.status, 'updated');
  assert.strictEqual(granted.stage, 'productionGranted');
  assert.deepStrictEqual(granted.fields['stageDates.productionGranted'], new Date(emailDate));
  assert.strictEqual(granted.fields.updatedAt, now);

  const again = p.applyReport({ stageDates: { productionGranted: new Date(emailDate) } }, { type: 'productionAccess' }, now);
  assert.deepStrictEqual(again, { status: 'already' });
});

test('IARC before production access is not recorded; after, it ends the project', () => {
  const now = new Date('2026-12-26T10:00:00Z');
  assert.deepStrictEqual(p.applyReport({}, { type: 'iarc' }, now), { status: 'early' });
  const done = p.applyReport(
    { stageDates: { productionGranted: pkDay(2026, 12, 1), released: pkDay(2026, 12, 2) } },
    { type: 'iarc', emailDate: '2026-12-24T05:52:00Z' },
    now,
  );
  assert.strictEqual(done.stage, 'iarcReceived');
  assert.deepStrictEqual(done.fields.endDate, new Date('2026-12-24T05:52:00Z'));
});
