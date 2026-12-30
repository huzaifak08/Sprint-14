import type { Firestore } from 'firebase-admin/firestore';
import { dayOf } from './days.ts';
import { type Change, changedFields, describeChanges, FIELDS, type Project, readProject } from './projects.ts';
import { RuleError } from './releases.ts';

/** Firestore access for one user's projects, and the log of changes. */
export class ProjectStore {
  readonly uid: string;
  readonly #db: Firestore;
  readonly #now: () => Date;

  constructor(db: Firestore, uid: string, now: () => Date) {
    this.#db = db;
    this.uid = uid;
    this.#now = now;
  }

  get today() {
    return dayOf(this.#now());
  }

  get #projects() {
    return this.#db.collection('users').doc(this.uid).collection('projects');
  }

  /** Written only here. The security rules give the app no access to it. */
  get #changes() {
    return this.#db.collection('mcpChanges').doc(this.uid).collection('entries');
  }

  /** Every project, newest first. */
  async all(): Promise<Project[]> {
    const snap = await this.#projects.select(...FIELDS).get();
    return snap.docs
      .map((d) => readProject(d.id, d.data()))
      .sort((a, b) => (b.created ?? '').localeCompare(a.created ?? '') || a.id.localeCompare(b.id));
  }

  /** Changes one project and logs it, in one transaction. */
  async change(id: string, tool: string, edit: (project: Project, today: string) => Project) {
    const ref = this.#projects.doc(id);
    return this.#db.runTransaction(async (tx) => {
      const [snap] = await tx.getAll(ref, { fieldMask: FIELDS });
      if (!snap?.exists) throw new RuleError('notFound', 'No project has this ID. Look it up with list_projects.');
      const now = this.#now();
      const before = readProject(id, snap.data()!);
      const after = edit(before, dayOf(now));
      const fields = changedFields(before, after, now);
      const changes = describeChanges(before, after);
      if (Object.keys(fields).length === 0) return { project: before, changes };
      tx.update(ref, fields);
      tx.create(this.#changes.doc(), {
        at: now, userId: this.uid, tool, projectId: id, appName: after.appName, changes, source: 'claude',
      });
      return { project: after, changes };
    });
  }

  /** The latest changes, newest first; [before] continues from an earlier page. */
  async recentChanges(limit: number, before?: Date) {
    let query = this.#changes.orderBy('at', 'desc').limit(limit);
    if (before) query = query.startAfter(before);
    return (await query.get()).docs.map((d) => ({
      at: (d.get('at') as FirebaseFirestore.Timestamp).toDate().toISOString(),
      tool: d.get('tool') as string,
      projectId: d.get('projectId') as string,
      appName: d.get('appName') as string,
      changes: d.get('changes') as Change[],
    }));
  }
}
