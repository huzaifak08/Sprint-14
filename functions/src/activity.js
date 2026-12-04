/**
 * Turns a document change into activity-log entries. Pure (no Firestore),
 * so it is unit-tested directly.
 *
 * Entries say what happened, not who: the actor comes from the trigger's
 * auth context and is shown by the app next to the summary. Cost and
 * profit never appear, because people who may see the log aren't
 * necessarily allowed to see costs.
 */
const { roleLabel, grantChanges, durationPhrase } = require('./teamEvents');
const { PERMISSION_LABELS } = require('./teamEvents');

const SETTING_LABELS = {
  defaultTheya: 'default category',
  allowOverStockSales: 'over-stock sales',
  defaultDashboardPeriod: 'dashboard period',
  utcOffsetMinutes: 'time zone',
};

const DETAIL_FIELDS = ['name', 'type', 'currency', 'logoPath'];
const PRODUCT_FIELDS = ['title', 'isTheya', 'classification', 'msrpPrice', 'unitType'];

function money(amount, currency) {
  const n = Number(amount) || 0;
  return `${currency || ''} ${n.toLocaleString('en-US', { maximumFractionDigits: 2 })}`.trim();
}

function number(n) {
  return (Number(n) || 0).toLocaleString('en-US', { maximumFractionDigits: 2 });
}

/** "Shirt, Trouser +2 more" from a sale's item titles. */
function itemsPhrase(sale) {
  const titles = (sale.items || []).map((i) => i.title).filter(Boolean);
  const list = titles.length ? titles : (sale.productTitles || []).filter(Boolean);
  if (!list.length) return '';
  const shown = list.slice(0, 2).join(', ');
  return list.length > 2 ? `${shown} +${list.length - 2} more` : shown;
}

const same = (a, b) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null);

/** @returns {{type: string, summary: string, targetId: string}|null} */
function saleEntry(before, after, id, ctx) {
  const c = ctx.currency;
  if (!before && after) {
    const items = itemsPhrase(after);
    return {
      type: 'sale.created',
      summary: `recorded a sale of ${money(after.soldAtPrice, c)}${items ? ` — ${items}` : ''}`,
      targetId: id,
    };
  }
  if (before && !after) {
    const items = itemsPhrase(before);
    return {
      type: 'sale.deleted',
      summary: `deleted a sale of ${money(before.soldAtPrice, c)}${items ? ` — ${items}` : ''}`,
      targetId: id,
    };
  }
  // Only changes a person made count (not server bookkeeping fields).
  const fields = ['soldAtPrice', 'items', 'dateTime', 'quantity', 'measurement'];
  if (fields.every((f) => same(before[f], after[f]))) return null;
  const price = before.soldAtPrice !== after.soldAtPrice
    ? `: ${money(before.soldAtPrice, c)} → ${money(after.soldAtPrice, c)}`
    : ` of ${money(after.soldAtPrice, c)}`;
  return { type: 'sale.edited', summary: `edited a sale${price}`, targetId: id };
}

function expenseEntry(before, after, id, ctx) {
  const c = ctx.currency;
  const label = (e) => e.category || e.note || 'expense';
  if (!before && after) {
    return {
      type: 'expense.created',
      summary: `added an expense of ${money(after.amount, c)} — ${label(after)}`,
      targetId: id,
    };
  }
  if (before && !after) {
    return {
      type: 'expense.deleted',
      summary: `deleted an expense of ${money(before.amount, c)} — ${label(before)}`,
      targetId: id,
    };
  }
  const fields = ['amount', 'category', 'note', 'dateTime'];
  if (fields.every((f) => same(before[f], after[f]))) return null;
  const amount = before.amount !== after.amount
    ? `${money(before.amount, c)} → ${money(after.amount, c)}`
    : money(after.amount, c);
  return {
    type: 'expense.edited',
    summary: `edited an expense (${label(after)}): ${amount}`,
    targetId: id,
  };
}

/** Products can produce two entries: details edited and stock adjusted. */
function productEntries(before, after, id, ctx) {
  if (!before && after) {
    return [{ type: 'product.created', summary: `added product ${after.title}`, targetId: id }];
  }
  if (before && !after) {
    return [{ type: 'product.deleted', summary: `deleted product ${before.title}`, targetId: id }];
  }
  const out = [];
  const changed = PRODUCT_FIELDS.filter((f) => !same(before[f], after[f]));
  if (changed.length) {
    const parts = [];
    if (changed.includes('title')) parts.push(`renamed from ${before.title}`);
    if (changed.includes('msrpPrice')) {
      parts.push(`price ${money(before.msrpPrice, ctx.currency)} → ${money(after.msrpPrice, ctx.currency)}`);
    }
    const rest = changed.filter((f) => f !== 'title' && f !== 'msrpPrice');
    if (rest.length) parts.push('details');
    out.push({
      type: 'product.edited',
      summary: `edited product ${after.title} (${parts.join(', ')})`,
      targetId: id,
    });
  }
  // A person's stock adjustment carries a new adjustment id; stock moved
  // by sales is written by the server and never reaches here.
  if (after.lastStockAdjustmentId && after.lastStockAdjustmentId !== before.lastStockAdjustmentId) {
    out.push({
      type: 'product.stockAdjusted',
      summary: `adjusted stock of ${after.title}: ${number(before.currentStock)} → ${number(after.currentStock)}`,
      targetId: id,
    });
  }
  return out;
}

const status = (d) => (d ? d.status || 'active' : null);
const permLabel = (k) => PERMISSION_LABELS[k] || k;

function participantEntries(before, after, id, ctx) {
  const name = ctx.memberName || 'a member';
  const link = after || before;
  const role = roleLabel(link.role);
  const was = status(before);
  const is = status(after);
  const e = (type, summary) => ({ type, summary, targetId: link.userId });

  if (is === 'invited' && was !== 'invited') return [e('team.invited', `invited ${name} as ${role}`)];
  if (was === 'invited' && is === 'active') return [e('team.joined', `joined as ${role}`)];
  if (was === 'invited' && is === 'declined') return [e('team.declined', 'declined the invite')];
  if (was === 'invited' && !is) return [e('team.inviteWithdrawn', `withdrew ${name}'s invite`)];
  if (was === 'declined' && !is) return [];
  if (was === 'active' && !is) {
    return ctx.actorId && ctx.actorId === link.userId
      ? [e('team.left', 'left the team')]
      : [e('team.removed', `removed ${name} from the team`)];
  }
  if (was !== 'active' || is !== 'active') return [];

  const out = [];
  if (before.role !== after.role) {
    out.push(e('team.roleChanged', `changed ${name}'s role to ${role}`));
  }
  if ((before.isActive !== false) !== (after.isActive !== false)) {
    out.push(after.isActive === false
      ? e('team.suspended', `suspended ${name}`)
      : e('team.restored', `restored ${name}'s access`));
  }
  const { granted, revoked } = grantChanges(before.grants, after.grants, ctx.now);
  for (const g of granted) {
    out.push(e('team.permissionGranted',
      `gave ${name} "${permLabel(g.permission)}"${durationPhrase(g.expiresAt, ctx.now)}`));
  }
  for (const r of revoked) {
    out.push(e('team.permissionRevoked', `took back "${permLabel(r.permission)}" from ${name}`));
  }
  return out;
}

function businessEntries(before, after, id) {
  if (!before || !after) return [];
  const out = [];
  const b = before.settings || {};
  const a = after.settings || {};
  const changed = Object.keys(SETTING_LABELS).filter((k) => !same(b[k], a[k]));
  if (changed.length) {
    out.push({
      type: 'business.settings',
      summary: `changed ${changed.map((k) => SETTING_LABELS[k]).join(', ')}`,
      targetId: id,
    });
  }
  if (DETAIL_FIELDS.some((f) => !same(before[f], after[f]))) {
    out.push({
      type: 'business.edited',
      summary: before.name !== after.name
        ? `renamed the business from ${before.name} to ${after.name}`
        : 'edited business details',
      targetId: id,
    });
  }
  return out;
}

/** Category of an entry type ('sale.created' -> 'sales'). */
function categoryOf(type) {
  const prefix = type.split('.')[0];
  return { sale: 'sales', expense: 'expenses', product: 'products', team: 'team' }[prefix]
    || 'business';
}

/**
 * @param {'sale'|'expense'|'product'|'participant'|'business'} kind
 * @param {object|null} before
 * @param {object|null} after
 * @param {string} id document id
 * @param {{currency?: string, memberName?: string, now?: number,
 *   actorId?: string}} ctx
 * @returns {Array<{type, category, summary, targetId}>}
 */
function activityEntries(kind, before, after, id, ctx = {}) {
  const c = { now: Date.now(), ...ctx };
  let list;
  switch (kind) {
    case 'sale': list = [saleEntry(before, after, id, c)]; break;
    case 'expense': list = [expenseEntry(before, after, id, c)]; break;
    case 'product': list = productEntries(before, after, id, c); break;
    case 'participant': list = participantEntries(before, after, id, c); break;
    case 'business': list = businessEntries(before, after, id); break;
    default: list = [];
  }
  return list.filter(Boolean).map((e) => ({ ...e, category: categoryOf(e.type) }));
}

module.exports = { activityEntries, categoryOf, money };
