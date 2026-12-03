const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
const { setGlobalOptions, logger } = require('firebase-functions/v2');
const { onDocumentWritten } = require('firebase-functions/v2/firestore');
const { reconcileSale } = require('./src/reconcileSale');

initializeApp();

// Must match the Firestore database location (Firebase console ->
// Firestore -> Data, shown at the top). Change before the first deploy.
const REGION = process.env.FUNCTIONS_REGION || 'us-central1';
setGlobalOptions({ region: REGION, maxInstances: 10 });

/**
 * Every create, edit or delete of a sale: move product stock by the
 * difference and recompute the sale's private cost and profit.
 * Phones never write stock or costs for sales.
 */
exports.onSaleWritten = onDocumentWritten(
  { document: 'businesses/{businessId}/sales/{saleId}', retry: true },
  async (event) => {
    const { businessId, saleId } = event.params;
    const result = await reconcileSale(getFirestore(), businessId, saleId);
    logger.info('Sale reconciled', { businessId, saleId, ...result });
  },
);
