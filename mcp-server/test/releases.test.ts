import assert from 'node:assert/strict';
import { test } from 'node:test';
import cases from '../../test/shared/release_cases.json' with { type: 'json' };
import { type Day, dayOf, startOf } from '../src/days.ts';
import {
  chooseSecondDay, planSecondRelease, recordRelease, RuleError, secondReleaseDay, setTestingDay, type Testing,
} from '../src/releases.ts';

const none: Testing = { start: null, reportedDay: null, reportedOn: null, done: [], secondDay: null, secondDayFor: null };

test('days are Pakistan days', () => {
  assert.equal(dayOf(new Date('2026-12-29T19:00:00Z')), '2026-12-30');
  assert.equal(dayOf(new Date('2026-12-29T18:59:59Z')), '2026-12-29');
  assert.equal(startOf('2026-12-30').toISOString(), '2026-12-29T19:00:00.000Z');
});

test('the 2nd release plan', () => {
  for (const c of cases.plans) assert.equal(planSecondRelease(c.day), c.second, `day ${c.day}`);
});

for (const c of cases.stored) {
  test(`planned day: ${c.name}`, () => assert.equal(secondReleaseDay({ ...none, ...c.project }), c.second));
}

interface Step {
  today: Day; testingDay?: number | null; choose?: number; record?: number; date?: Day;
  error?: string; second?: number | null; start?: Day | null; done?: string[];
}

for (const flow of cases.flows) {
  test(flow.name, () => {
    let t = none;
    for (const s of flow.steps as Step[]) {
      let error: string | undefined;
      try {
        if (s.testingDay !== undefined) t = setTestingDay(t, s.testingDay, s.today);
        else if (s.choose !== undefined) t = chooseSecondDay(t, s.choose, s.today);
        else t = recordRelease(t, { number: s.record!, date: s.date!, versionName: '', versionCode: null }, s.today);
      } catch (e) {
        if (!(e instanceof RuleError)) throw e;
        error = e.code;
      }
      const at = JSON.stringify(s);
      assert.equal(error, s.error, at);
      if (s.second !== undefined) assert.equal(secondReleaseDay(t), s.second, at);
      if (s.start !== undefined) assert.equal(t.start, s.start, at);
      if (s.done) assert.deepEqual(t.done.map((r) => `${r.number}:${r.date}`), s.done, at);
    }
  });
}
