/**
 * Client projects (users/{uid}/projects/{id}, the owner's Projects screen):
 * the daily reminders and the emails Claude reports. Pure functions; the
 * Firestore and push parts are in index.js.
 *
 * Stage ids and their order must match lib/models/project_stage.dart, and the
 * release plan lib/models/project_releases.dart (both are checked against
 * test/shared/release_cases.json).
 */

const STAGES = [
  'accountCreated', // the project's createdAt
  'appSubmitted',
  'closedTesting', // first day of the 14-day closed test
  'productionApplied',
  'productionGranted', // Google's "production access granted" email
  'released',
  'iarcReceived', // IARC's rating email: the project's end date
];

const CLOSED_TESTING_DAYS = 14;

/** The testing day the 3rd (last) closed testing release is planned for. */
const THIRD_RELEASE_DAY = 12;

const IARC_EXPECTED_WITHIN_DAYS = 7;

/** Days are counted in the owner's time zone (reminders go out at 10:00). */
const TIME_ZONE = 'Asia/Karachi';

const DAY_MS = 24 * 60 * 60 * 1000;

/** A Firestore Timestamp, Date, ISO string or millis as a Date (or null). */
function toDate(value) {
  if (value == null) return null;
  if (typeof value.toDate === 'function') return value.toDate();
  const d = value instanceof Date ? value : new Date(value);
  return Number.isNaN(d.getTime()) ? null : d;
}

/** The calendar day of [date] in [TIME_ZONE], as 'YYYY-MM-DD'. */
function dayKey(date) {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: TIME_ZONE, year: 'numeric', month: '2-digit', day: '2-digit',
  }).format(date);
}

/** Calendar days from [from] to [to] in [TIME_ZONE]. */
function daysBetween(from, to) {
  return Math.round((Date.parse(dayKey(to)) - Date.parse(dayKey(from))) / DAY_MS);
}

/** When [stage] was reached, or null. */
function stageDate(project, stage) {
  if (stage === 'accountCreated') return toDate(project.createdAt) || new Date(0);
  return toDate((project.stageDates || {})[stage]);
}

/** The furthest stage reached. */
function currentStage(project) {
  for (let i = STAGES.length - 1; i > 0; i -= 1) {
    if (stageDate(project, STAGES[i])) return STAGES[i];
  }
  return STAGES[0];
}

/** The 2nd release's day when today is testing day [day], or null: ask. */
function planSecondRelease(day) {
  return day < 1 || day >= THIRD_RELEASE_DAY - 1
    ? null
    : Math.floor((day + THIRD_RELEASE_DAY) / 2);
}

/**
 * The testing day planned for the 2nd release, or null when there is no test
 * or the owner has to choose. A plan made for another start doesn't count;
 * without one it follows from the testing day last reported.
 */
function secondReleaseDay(project) {
  const start = stageDate(project, 'closedTesting');
  if (!start) return null;
  const releases = project.releases || {};
  const plannedFor = toDate(releases.secondDayFor);
  if (releases.secondDay != null && plannedFor && daysBetween(plannedFor, start) === 0) {
    return releases.secondDay;
  }
  const day = project.testingDayAtUpdate;
  const reported = toDate(project.testingUpdateDate);
  if (day == null || !reported || daysBetween(start, reported) + 1 !== day) return null;
  return planSecondRelease(day);
}

/**
 * The release to upload on testing day [day] (2 or 3), or null when none is
 * due. Releases go in order, so with both due it's the 2nd.
 */
function dueRelease(project, day) {
  if (day < 1 || day > CLOSED_TESTING_DAYS) return null;
  const used = ((project.releases || {}).done || []).length;
  if (used >= 3) return null;
  if (used === 2) return day >= THIRD_RELEASE_DAY ? 3 : null;
  return day >= (secondReleaseDay(project) ?? THIRD_RELEASE_DAY) ? 2 : null;
}

const appLabel = (project) => project.appName || 'Your app';

const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;

/**
 * Today's reminders for one project, at [now]:
 *  - closed testing day 13: tomorrow is the last day;
 *  - closed testing day 14: apply for production access (with a
 *    "Mark as applied" button in the app);
 *  - the 2nd or 3rd closed testing release is due: daily from its planned day
 *    until it's recorded, day 14 at the latest;
 *  - released 7 days ago (then every 7 days) and still no IARC email.
 * Each has a `key` unique for the project, kind and day, so a run that
 * repeats never sends one twice.
 */
function remindersFor(project, now) {
  const stage = currentStage(project);
  const app = appLabel(project);
  const today = dayKey(now);
  const out = [];
  const add = (kind, title, body) => out.push({
    kind, title, body, key: `project_${project.id}_${kind}_${today}`,
  });

  if (stage === 'closedTesting') {
    const day = daysBetween(stageDate(project, 'closedTesting'), now) + 1;
    if (day === CLOSED_TESTING_DAYS - 1) {
      add(
        'project.testingLastDayTomorrow',
        'Tomorrow is the last testing day',
        `${app}: day ${day} of ${CLOSED_TESTING_DAYS} today. Apply for production access tomorrow.`,
      );
    } else if (day === CLOSED_TESTING_DAYS) {
      add(
        'project.applyForProduction',
        'Apply for production access',
        `${app}: closed testing day ${CLOSED_TESTING_DAYS} today. Apply for production access.`,
      );
    }
    const due = dueRelease(project, day);
    if (due) {
      const second = due === 2;
      add(
        second ? 'project.secondRelease' : 'project.thirdRelease',
        `Upload the ${second ? '2nd' : '3rd'} release today`,
        `${app}: closed testing day ${day} of ${CLOSED_TESTING_DAYS}. Record it once it's uploaded.`,
      );
    }
  }

  if (stage === 'released') {
    const waited = daysBetween(stageDate(project, 'released'), now);
    if (waited >= IARC_EXPECTED_WITHIN_DAYS && waited % IARC_EXPECTED_WITHIN_DAYS === 0) {
      add(
        'project.iarcOverdue',
        'IARC not received yet',
        `${app}: released ${plural(waited, 'day')} ago and IARC's email hasn't come.`,
      );
    }
  }
  return out;
}

/** What Claude should watch the inbox for, for one project. */
function waitingFor(project) {
  const out = [];
  if (stageDate(project, 'iarcReceived')) return out;
  const granted = stageDate(project, 'productionGranted');
  // Google's email names the package; without one it can't be matched.
  if (!granted && (project.packageName || '').trim()) out.push('productionAccess');
  if (granted) out.push('iarc');
  return out;
}

const normalizeName = (s) => String(s || '').trim().toLowerCase().replace(/\s+/g, ' ');
const normalizeEmail = (s) => String(s || '').trim().toLowerCase();

/**
 * The project an email is about, from [projects] (each with its `id`).
 * Returns { project } or { error } ('not-google-play', 'no-match',
 * 'ambiguous', 'bad-report').
 *  - productionAccess: the package name in Google's email, exactly.
 *  - iarc: only notices for the Google Play storefront (IARC sends one per
 *    store); the app name, narrowed by the client address it went to.
 */
function matchProject(projects, report) {
  if (report.type === 'productionAccess') {
    const pkg = normalizeEmail(report.packageName);
    if (!pkg) return { error: 'bad-report' };
    const found = projects.filter((p) => normalizeEmail(p.packageName) === pkg);
    if (found.length === 1) return { project: found[0] };
    return { error: found.length ? 'ambiguous' : 'no-match' };
  }

  if (report.type === 'iarc') {
    if (!/google\s*play/i.test(String(report.storefront || ''))) {
      return { error: 'not-google-play' };
    }
    const name = normalizeName(report.appName);
    if (!name) return { error: 'bad-report' };
    const named = projects.filter((p) => normalizeName(p.appName) === name);
    const to = normalizeEmail(report.to);
    const addressed = to ? named.filter((p) => normalizeEmail(p.email) === to) : [];
    if (addressed.length === 1) return { project: addressed[0] };
    if (addressed.length > 1) return { error: 'ambiguous' };
    if (named.length === 1) return { project: named[0] };
    return { error: named.length ? 'ambiguous' : 'no-match' };
  }

  return { error: 'bad-report' };
}

/**
 * The change an email makes to [project]: { status: 'updated', stage,
 * fields } with the Firestore fields to update, or { status } 'already'
 * (recorded before) or 'early' (an IARC notice before production access
 * was granted: not recorded, the owner decides).
 */
function applyReport(project, report, now) {
  const at = toDate(report.emailDate) || now;
  const field = report.type === 'productionAccess' ? 'productionGranted' : 'iarcReceived';
  if (stageDate(project, field)) return { status: 'already' };
  if (field === 'iarcReceived' && !stageDate(project, 'productionGranted')) {
    return { status: 'early' };
  }
  const stage = currentStage({
    ...project,
    stageDates: { ...(project.stageDates || {}), [field]: at },
  });
  const fields = {
    [`stageDates.${field}`]: at,
    stage,
    // Newer than any edit made on a phone so far, so the phones keep it.
    updatedAt: now,
  };
  if (field === 'iarcReceived') fields.endDate = at;
  return { status: 'updated', stage, field, at, fields };
}

/** The notification sent when an email moved a project on. */
function reportNotification(project, field) {
  const app = appLabel(project);
  if (field === 'productionGranted') {
    return {
      kind: 'project.productionGranted',
      title: 'Production access granted',
      body: `${app}${project.packageName ? ` (${project.packageName})` : ''} can now be released to production.`,
    };
  }
  return {
    kind: 'project.iarcReceived',
    title: 'IARC received',
    body: `${app}: the IARC rating is live. The project is done.`,
  };
}

/** What Claude sees of a waiting project: never passwords or codes. */
function waitingSummary(project) {
  return {
    projectId: project.id,
    appName: project.appName || '',
    packageName: project.packageName || '',
    clientEmail: project.email || '',
    stage: currentStage(project),
    waitingFor: waitingFor(project),
  };
}

module.exports = {
  STAGES,
  CLOSED_TESTING_DAYS,
  IARC_EXPECTED_WITHIN_DAYS,
  TIME_ZONE,
  toDate,
  dayKey,
  daysBetween,
  stageDate,
  currentStage,
  planSecondRelease,
  secondReleaseDay,
  remindersFor,
  waitingFor,
  matchProject,
  applyReport,
  reportNotification,
  waitingSummary,
};
