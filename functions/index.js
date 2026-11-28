'use strict';
const { onDocumentWritten } = require('firebase-functions/v2/firestore');
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
const { getMessaging } = require('firebase-admin/messaging');
const { shouldNotify, validTokens } = require('./sync-policy');
initializeApp();

// A push carries only an invalidation signal. Receivers always read the latest
// saved document, so out-of-order and repeated Firestore events are harmless.
exports.notifyScheduleChanged = onDocumentWritten({
  document: 'schedules/{userId}/entries/{entryId}', region: 'asia-northeast3',
  retry: true, maxInstances: 2,
}, async event => {
  const before = event.data?.before.data();
  const after = event.data?.after.data();
  if (!shouldNotify(before, after)) return;
  const devices = await getFirestore().collection('schedules').doc(event.params.userId).collection('devices').get();
  const tokens = validTokens(devices.docs.map(d => d.data()));
  for (let index = 0; index < tokens.length; index += 500) {
    const result = await getMessaging().sendEachForMulticast({
      tokens: tokens.slice(index, index + 500),
      data: { type: 'schedule_changed', revision: String(after.revision ?? 0) },
      android: { priority: 'normal', collapseKey: 'schedule_changed', ttl: 24 * 60 * 60 * 1000 },
    });
    // Remove expired registration tokens without logging their contents.
    const stale = new Set(result.responses.flatMap((r, i) =>
      ['messaging/registration-token-not-registered', 'messaging/invalid-registration-token'].includes(r.error?.code)
        ? [tokens[index + i]] : []));
    const batch = getFirestore().batch();
    const expired = devices.docs.filter(d => stale.has(d.data().token));
    expired.forEach(d => batch.delete(d.ref));
    if (expired.length) await batch.commit();
  }
});
