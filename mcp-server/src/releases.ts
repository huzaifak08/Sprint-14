import { addDays, type Day, daysBetween } from './days.ts';

/**
 * The closed testing release rules. The same rules are in
 * lib/models/project_releases.dart (phone) and functions/src/projects.js
 * (reminders); all are checked against test/shared/release_cases.json.
 */
export const MAX_RELEASES = 3;
export const THIRD_RELEASE_DAY = 12;
export const TESTING_DAYS = 14;

const MESSAGES = {
  number: 'The release must be 1, 2 or 3.',
  limit: 'All 3 closed testing releases are used. A 4th is not allowed.',
  order: 'Releases are recorded in order. Record the one before this first.',
  future: "The date can't be in the future.",
  beforePrevious: "The date can't be before the previous release.",
  plan: 'The 2nd release already has a planned day, which stays as it is.',
  planDay: `Choose a testing day from today up to day ${TESTING_DAYS}.`,
  noTest: 'Set the testing day first.',
} as const;

/** A change the rules don't allow. The message is safe to show. */
export class RuleError extends Error {
  readonly code: string;
  constructor(code: string, message: string) {
    super(message);
    this.code = code;
  }
}
const refuse = (code: keyof typeof MESSAGES): never => {
  throw new RuleError(code, MESSAGES[code]);
};

export interface Release {
  number: number;
  date: Day;
  versionName: string;
  versionCode: number | null;
}

export interface Testing {
  /** First day of the test. */
  start: Day | null;
  /** The testing day last reported, and when. */
  reportedDay: number | null;
  reportedOn: Day | null;
  done: Release[];
  /** The 2nd release's planned testing day, and the start it was made for. */
  secondDay: number | null;
  secondDayFor: Day | null;
}

/** Halfway to the 3rd release, or null when no day is free: ask the owner. */
export const planSecondRelease = (day: number): number | null =>
  day < 1 || day >= THIRD_RELEASE_DAY - 1 ? null : Math.floor((day + THIRD_RELEASE_DAY) / 2);

export const testingDayOn = (t: Testing, date: Day): number | null => (t.start ? daysBetween(t.start, date) + 1 : null);

/** The planned day in force: see ProjectModel.secondReleaseDay in the app. */
export function secondReleaseDay(t: Testing): number | null {
  if (!t.start) return null;
  if (t.secondDay !== null && t.secondDayFor === t.start) return t.secondDay;
  if (t.reportedDay === null || !t.reportedOn || testingDayOn(t, t.reportedOn) !== t.reportedDay) return null;
  return planSecondRelease(t.reportedDay);
}

/** [today] is testing day [day]; null removes the test. */
export function setTestingDay(t: Testing, day: number | null, today: Day): Testing {
  if (day === null) {
    return { ...t, start: null, reportedDay: null, reportedOn: null, secondDay: null, secondDayFor: null };
  }
  const start = addDays(today, 1 - day);
  const sameStart = t.start === start;
  const secondDone = t.done.length >= 2;
  const kept = sameStart || secondDone ? secondReleaseDay(t) : null;
  const plan = kept ?? (secondDone ? null : planSecondRelease(day));

  // A 1st release recorded on the old start moves with it.
  const [first, second] = t.done;
  const moves = first && t.start && !sameStart && first.date === t.start && !(second && start > second.date);
  return {
    start,
    reportedDay: day,
    reportedOn: today,
    done: moves ? [{ ...first, date: start }, ...t.done.slice(1)] : t.done,
    secondDay: plan,
    secondDayFor: plan === null ? null : start,
  };
}

/** The owner's choice of day for the 2nd release, when it can't be planned. */
export function chooseSecondDay(t: Testing, day: number, today: Day): Testing {
  const now = testingDayOn(t, today);
  if (now === null) return refuse('noTest');
  if (t.done.length >= 2 || secondReleaseDay(t) !== null) {
    return secondReleaseDay(t) === day ? t : refuse('plan');
  }
  if (day < now || day > TESTING_DAYS) return refuse('planDay');
  return { ...t, secondDay: day, secondDayFor: t.start };
}

/** One already recorded changes nothing. */
export function recordRelease(t: Testing, release: Release, today: Day): Testing {
  if (release.number > MAX_RELEASES) return refuse('limit');
  if (release.number < 1) return refuse('number');
  if (release.number <= t.done.length) return t;
  if (release.number !== t.done.length + 1) return refuse('order');
  if (release.date > today) return refuse('future');
  const previous = t.done.at(-1);
  if (previous && release.date < previous.date) return refuse('beforePrevious');
  return { ...t, done: [...t.done, release] };
}
