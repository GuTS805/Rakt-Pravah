/**
 * Rakt Pravah - Cloud Functions
 * Automated Push Notifications for Emergency Blood Requests
 */

const admin = require('firebase-admin');
const { onDocumentCreated, onDocumentUpdated } = require('firebase-functions/v2/firestore');
const { onRequest, onCall, HttpsError } = require('firebase-functions/v2/https');
const { processBloodRequestNotifications } = require('./matcher');
const { requestUpdatePushes, chatPushes, sendPushes } = require('./updates');
const { uidFromBearer, mayTrigger } = require('./access');
const { defineSecret, defineString } = require('firebase-functions/params');
const { requestCode, resetWithCode, codeEmail, ResetError } = require('./passwordReset');

// The Gmail account reset codes are sent from, and an app password for it
// (Google Account > Security > App passwords). Set with
// `firebase functions:secrets:set GMAIL_APP_PASSWORD`; GMAIL_USER is asked
// for on the first deploy.
const gmailUser = defineString('GMAIL_USER');
const gmailAppPassword = defineSecret('GMAIL_APP_PASSWORD');

if (!admin.apps.length) {
  admin.initializeApp();
}

/**
 * Triggered automatically when a new blood request is created in Firestore.
 */
exports.onBloodRequestCreated = onDocumentCreated(
  {
    document: 'blood_requests/{requestId}',
    region: 'asia-south1',
    memory: '256MiB',
  },
  async (event) => {
    const snap = event.data;
    if (!snap) {
      console.log('No snapshot data found on document creation.');
      return null;
    }

    const requestId = event.params.requestId;
    const requestData = snap.data();

    return processBloodRequestNotifications(admin, requestId, requestData);
  }
);

/**
 * Triggered when a blood request is updated.
 * Handles cases where a request is reactivated to 'searching' or a new search wave begins.
 */
exports.onBloodRequestUpdated = onDocumentUpdated(
  {
    document: 'blood_requests/{requestId}',
    region: 'asia-south1',
    memory: '256MiB',
  },
  async (event) => {
    const beforeData = event.data.before.data();
    const afterData = event.data.after.data();
    const requestId = event.params.requestId;

    // Only process if status transitioned into 'searching' or radius expanded
    const becameSearching = beforeData.status !== 'searching' && afterData.status === 'searching';
    const radiusExpanded = (afterData.searchRadiusKm || 0) > (beforeData.searchRadiusKm || 0);

    // Tell the people already involved what changed (accepted, can't make
    // it, cancelled). Runs alongside the search for new donors below.
    const updates = sendPushes(
      admin,
      requestId,
      requestUpdatePushes(beforeData, afterData),
      'request',
    ).catch((e) => console.error(`[UpdatePush] Request ${requestId} failed:`, e));

    let result = null;
    if (becameSearching || radiusExpanded) {
      console.log(`[PushService] Request ${requestId} transitioned or expanded. Processing notifications.`);
      result = await processBloodRequestNotifications(admin, requestId, afterData);
    }

    await updates;
    return result;
  }
);

/**
 * A new chat message: push it to the other people in the chat, so they see
 * it even while the app is closed.
 */
exports.onChatMessageCreated = onDocumentCreated(
  {
    document: 'blood_requests/{requestId}/messages/{messageId}',
    region: 'asia-south1',
    memory: '256MiB',
  },
  async (event) => {
    const message = event.data?.data();
    if (!message) return null;
    const requestId = event.params.requestId;
    const requestSnap = await admin.firestore().collection('blood_requests').doc(requestId).get();
    if (!requestSnap.exists) return null;
    return sendPushes(admin, requestId, chatPushes(requestSnap.data(), message), 'chat');
  }
);

/**
 * Callable Function: lets the request's owner, or an operator, send the
 * notifications for a request again.
 */
exports.notifyMatchingDonors = onCall(
  {
    region: 'us-central1',
  },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError('unauthenticated', 'User must be signed in to invoke notification matching.');
    }

    const { requestId } = request.data || {};
    if (!requestId) {
      throw new HttpsError('invalid-argument', 'Missing required requestId.');
    }

    const doc = await admin.firestore().collection('blood_requests').doc(requestId).get();
    if (!doc.exists) {
      throw new HttpsError('not-found', `Blood request ${requestId} not found.`);
    }

    if (!(await mayTrigger(admin, request.auth.uid, doc.data()))) {
      throw new HttpsError('permission-denied', 'Only the requester or an operator can do this.');
    }

    const result = await processBloodRequestNotifications(admin, requestId, doc.data());
    return result;
  }
);

/**
 * HTTP endpoint for the same thing. Needs `Authorization: Bearer <Firebase
 * ID token>` of the request's owner or an operator.
 */
exports.apiNotifyRequest = onRequest(
  {
    region: 'us-central1',
    cors: true,
  },
  async (req, res) => {
    if (req.method !== 'POST') {
      return res.status(405).json({ error: 'Method not allowed. Use POST.' });
    }

    const uid = await uidFromBearer(admin, req);
    if (!uid) {
      return res.status(401).json({ error: 'Sign in first: send a Firebase ID token as a Bearer token.' });
    }

    const requestId = req.body?.requestId || req.query?.requestId;
    if (!requestId) {
      return res.status(400).json({ error: 'Missing requestId parameter.' });
    }

    try {
      const doc = await admin.firestore().collection('blood_requests').doc(requestId).get();
      if (!doc.exists) {
        return res.status(404).json({ error: `Blood request ${requestId} not found.` });
      }
      if (!(await mayTrigger(admin, uid, doc.data()))) {
        return res.status(403).json({ error: 'Only the requester or an operator can do this.' });
      }

      const result = await processBloodRequestNotifications(admin, requestId, doc.data());
      return res.status(200).json({ success: true, result });
    } catch (err) {
      console.error(`[PushService] HTTP trigger error for request ${requestId}:`, err);
      return res.status(500).json({ error: "Couldn't send the notifications." });
    }
  }
);

/** Sends reset codes from the Gmail account in GMAIL_USER. */
async function sendResetCodeEmail(email, code) {
  const nodemailer = require('nodemailer');
  const transport = nodemailer.createTransport({
    service: 'gmail',
    auth: { user: gmailUser.value(), pass: gmailAppPassword.value() },
  });
  await transport.sendMail({ from: `"Rakt Pravah" <${gmailUser.value()}>`, to: email, ...codeEmail(code) });
}

const resetDeps = () => ({ db: admin.firestore(), auth: admin.auth(), sendMail: sendResetCodeEmail });

/** Turns a reset failure into what the app reads: `details.reason`. */
function resetFailure(e) {
  if (e instanceof ResetError) {
    return new HttpsError('failed-precondition', e.reason, { reason: e.reason });
  }
  console.error('[PasswordReset] failed:', e);
  return new HttpsError('internal', 'The password reset did not go through.');
}

/**
 * Callable, signed out: emails a 6-digit password reset code. Answers the
 * same whether or not the address has an account.
 */
exports.sendPasswordResetCode = onCall(
  { region: 'asia-south1', secrets: [gmailAppPassword] },
  async (request) => {
    try {
      await requestCode(resetDeps(), (request.data || {}).email);
      return { ok: true };
    } catch (e) {
      throw resetFailure(e);
    }
  }
);

/** Callable, signed out: sets a new password with the emailed code. */
exports.resetPasswordWithCode = onCall(
  { region: 'asia-south1' },
  async (request) => {
    const { email, code, newPassword } = request.data || {};
    try {
      await resetWithCode(resetDeps(), email, code, newPassword);
      return { ok: true };
    } catch (e) {
      throw resetFailure(e);
    }
  }
);
