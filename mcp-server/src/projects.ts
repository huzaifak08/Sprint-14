import { Timestamp } from 'firebase-admin/firestore';
import { addDays, type Day, dayOf, startOf } from './days.ts';
import {
  MAX_RELEASES, type Release, RuleError, secondReleaseDay, setTestingDay, type Testing, TESTING_DAYS, testingDayOn,
  THIRD_RELEASE_DAY,
} from './releases.ts';

/** In order. Must match lib/models/project_stage.dart. */
export const STAGES = [
  'accountCreated', 'appSubmitted', 'closedTesting', 'productionApplied', 'productionGranted', 'released',
  'iarcReceived',
] as const;
export type Stage = (typeof STAGES)[number];

/**
 * The only fields ever read. Passwords, keystore passwords, backup codes and
 * the client's address never leave Firestore.
 */
export const FIELDS = [
  'appName', 'packageName', 'createdAt', 'endDate', 'stageDates', 'testingDayAtUpdate', 'testingUpdateDate',
  'releases', 'updatedAt',
];

export interface Project {
  id: string;
  appName: string;
  packageName: string;
  created: Day | null;
  end: Day | null;
  /** Stages after the first; closed testing is `testing.start`. */
  stages: Partial<Record<Stage, Day>>;
  testing: Testing;
}

type Data = Record<string, unknown>;

const day = (value: unknown): Day | null => {
  const at = value instanceof Timestamp ? value.toDate() : typeof value === 'string' ? new Date(value) : null;
  return at && !Number.isNaN(at.getTime()) ? dayOf(at) : null;
};
const number = (value: unknown): number | null => (typeof value === 'number' ? value : null);
const text = (value: unknown): string => (typeof value === 'string' ? value.slice(0, 200) : '');
const map = (value: unknown): Data => (value && typeof value === 'object' && !Array.isArray(value) ? (value as Data) : {});

export function readProject(id: string, data: Data): Project {
  const dates = map(data.stageDates);
  const releases = map(data.releases);
  const reportedDay = number(data.testingDayAtUpdate);
  const reportedOn = day(data.testingUpdateDate);
  // Projects from before stages only have the testing day.
  const start = day(dates.closedTesting) ??
    (reportedDay !== null && reportedDay >= 1 && reportedOn ? addDays(reportedOn, 1 - reportedDay) : null);

  const done: Release[] = [];
  for (const entry of Array.isArray(releases.done) ? releases.done : []) {
    const r = map(entry);
    const date = day(r.date);
    if (!date || r.number !== done.length + 1 || done.length === MAX_RELEASES) break;
    done.push({ number: r.number, date, versionName: text(r.versionName), versionCode: number(r.versionCode) });
  }

  const stages: Project['stages'] = {};
  for (const stage of STAGES.slice(1)) {
    const at = stage === 'closedTesting' ? start : day(dates[stage]);
    if (at) stages[stage] = at;
  }
  return {
    id,
    appName: text(data.appName),
    packageName: text(data.packageName),
    created: day(data.createdAt),
    end: day(data.endDate),
    stages,
    testing: {
      start, reportedDay, reportedOn, done, secondDay: number(releases.secondDay), secondDayFor: day(releases.secondDayFor),
    },
  };
}

export const currentStage = (p: Project): Stage => STAGES.findLast((s) => p.stages[s]) ?? 'accountCreated';

export const withTesting = (p: Project, testing: Testing): Project => {
  const { closedTesting: _, ...others } = p.stages;
  return { ...p, testing, stages: testing.start ? { ...others, closedTesting: testing.start } : others };
};

/** Sets when [stage] was reached, or clears it (null), as the app does. */
export function setStage(p: Project, stage: Stage, date: Day | null, today: Day): Project {
  if (date && date > today) throw new RuleError('future', "The date can't be in the future.");
  if (stage === 'accountCreated') {
    if (!date) throw new RuleError('first', 'The first stage is always reached; only its date can change.');
    return { ...p, created: date };
  }
  if (stage === 'closedTesting') {
    if (date === p.testing.start) return p;
    const testingDay = date ? testingDayOn({ ...p.testing, start: date }, today) : null;
    return withTesting(p, setTestingDay(p.testing, testingDay, today));
  }
  const { [stage]: _, ...others } = p.stages;
  return {
    ...p,
    stages: date ? { ...others, [stage]: date } : others,
    // IARC's date is also the project's end.
    end: stage === 'iarcReceived' && date ? date : p.end,
  };
}

/** The Firestore fields that differ between [before] and [after]. */
export function changedFields(before: Project, after: Project, now: Date): Data {
  const at = (d: Day | null | undefined) => (d ? Timestamp.fromDate(startOf(d)) : null);
  const fields: Data = {};
  if (before.created !== after.created) fields.createdAt = at(after.created);
  if (before.end !== after.end) fields.endDate = at(after.end);
  for (const stage of STAGES.slice(1)) {
    if (before.stages[stage] !== after.stages[stage]) fields[`stageDates.${stage}`] = at(after.stages[stage]);
  }
  const [a, b] = [before.testing, after.testing];
  if (a.reportedDay !== b.reportedDay || a.reportedOn !== b.reportedOn) {
    fields.testingDayAtUpdate = b.reportedDay;
    fields.testingUpdateDate = b.reportedOn ? Timestamp.fromDate(now) : null;
  }
  const releases = (t: Testing) => JSON.stringify([t.done, t.secondDay, t.secondDayFor]);
  if (releases(a) !== releases(b)) {
    fields.releases = {
      done: b.done.map((r) => ({ ...r, date: at(r.date) })),
      secondDay: b.secondDay,
      secondDayFor: at(b.secondDayFor),
      updatedAt: Timestamp.fromDate(now),
    };
  }
  if (Object.keys(fields).length === 0) return fields;
  return { ...fields, stage: currentStage(after), updatedAt: Timestamp.fromDate(now) };
}

export interface Change {
  field: string;
  from: string | number | null;
  to: string | number | null;
}

/** Old and new values, as they are returned and logged. */
export function describeChanges(before: Project, after: Project): Change[] {
  const values = (p: Project): Record<string, string | number | null> => ({
    stage: currentStage(p),
    accountCreated: p.created,
    ...Object.fromEntries(STAGES.slice(1).map((s) => [s, p.stages[s] ?? null])),
    endDate: p.end,
    secondReleasePlannedDay: secondReleaseDay(p.testing),
    ...Object.fromEntries([1, 2, 3].map((n) => {
      const r = p.testing.done[n - 1];
      return [`release${n}`, r ? [r.date, r.versionName, r.versionCode].filter((v) => v !== null && v !== '').join(' / ') : null];
    })),
  });
  const [a, b] = [values(before), values(after)];
  return Object.keys(b).filter((k) => a[k] !== b[k]).map((k) => ({ field: k, from: a[k] ?? null, to: b[k] ?? null }));
}

/** What Claude sees of a project. */
export function viewProject(p: Project, today: Day) {
  const t = p.testing;
  const stage = currentStage(p);
  const inTesting = stage === 'closedTesting';
  const used = t.done.length;
  const plan = (n: number, plannedDay: number | null) => ({
    number: n,
    testingDay: plannedDay,
    date: plannedDay && t.start ? addDays(t.start, plannedDay - 1) : null,
    askOwnerForDay: plannedDay === null,
  });
  return {
    projectId: p.id,
    appName: p.appName,
    packageName: p.packageName,
    stage,
    finished: Boolean(p.stages.iarcReceived),
    stageDates: { accountCreated: p.created, ...Object.fromEntries(STAGES.slice(1).map((s) => [s, p.stages[s] ?? null])) },
    testing: t.start
      ? { start: t.start, today: inTesting ? testingDayOn(t, today) : null, lastDay: addDays(t.start, TESTING_DAYS - 1) }
      : null,
    releases: {
      used,
      max: MAX_RELEASES,
      done: t.done.map((r) => ({ ...r, testingDay: testingDayOn(t, r.date) })),
      next: used < MAX_RELEASES ? used + 1 : null,
      planned: inTesting
        ? [plan(2, secondReleaseDay(t)), plan(3, THIRD_RELEASE_DAY)].filter((r) => r.number > used)
        : [],
    },
  };
}
