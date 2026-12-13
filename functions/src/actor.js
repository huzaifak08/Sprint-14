/**
 * The signed-in app user who made a Firestore change, from the trigger's
 * auth context, or null when the server, a service account or nobody did.
 *
 * Not tied to one authType label: the firebase-functions types don't list
 * the one sent for app users ('app_user'), so a user id is accepted under
 * any label except the ones that are never an app user. Firebase Auth uids
 * never contain '@'; service-account ids are emails.
 *
 * @param {{authType?: string, authId?: string}} event
 * @returns {string|null}
 */
function appUserId(event) {
  const { authType, authId } = event || {};
  if (!authId || typeof authId !== 'string') return null;
  if (['system', 'unauthenticated', 'service_account', 'api_key', 'admin'].includes(authType)) {
    return null;
  }
  if (authId.includes('@')) return null;
  return authId;
}

module.exports = { appUserId };
