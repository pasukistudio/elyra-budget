// apple-notifications: App Store Server Notifications V2. Apple meldet
// Kauf, Verlängerung, Ablauf, Rückerstattung und Widerruf. Läuft ohne
// Anmeldung (Verify JWT aus); echt ist eine Meldung allein durch Apples
// Signatur. Entwurf: supabase/design/pro-pruefung.md.
//
// Antworten (Apple wiederholt alles außer 200, mehrmals über einige Tage):
//   200  verarbeitet, schon bekannt oder nicht für Pro (etwa TEST)
//   400  keine gültige Meldung von Apple für diese App
//   405  nicht POST, 413 zu groß
//   500  Datenbank nicht erreichbar: Apple soll es noch einmal versuchen
//   503  Sperrlisten-Abfrage (OCSP) bei Apple gerade nicht möglich: ebenso
// Keine Deno-APIs hier (Tests mit Node); index.ts verbindet mit Supabase.
import {
  type AppleCheck,
  DatabaseError,
  MAX_NOTIFICATION_LENGTH,
  purchaseArgs,
  readBody,
  Rejected,
  reply,
  type Rpc,
} from "../_shared/apple-store.ts";

export const MAX_BODY = MAX_NOTIFICATION_LENGTH + 256;

export interface NotificationDeps {
  check: AppleCheck;
  rpc: Rpc;
}

export async function handleNotification(request: Request, deps: NotificationDeps): Promise<Response> {
  if (request.method !== "POST") return reply(405, { message: "POST only" });

  let signedPayload: unknown;
  try {
    signedPayload = JSON.parse(await readBody(request, MAX_BODY))?.signedPayload;
  } catch (error) {
    if (error instanceof Rejected) return reply(error.status, { message: error.reason });
    return reply(400, { message: "bad request" });
  }
  if (typeof signedPayload !== "string" || signedPayload.length > MAX_NOTIFICATION_LENGTH) {
    return reply(400, { message: "bad request" });
  }

  let n;
  try {
    n = await deps.check.notification(signedPayload);
  } catch (error) {
    const rejected = error instanceof Rejected ? error : new Rejected(400, "verification failed");
    // Nie den Inhalt loggen, nur den Grund.
    console.error(`apple-notifications: ${rejected.reason}`);
    return reply(rejected.status, { message: rejected.status === 503 ? "try again later" : "rejected" });
  }

  const args: Record<string, unknown> = {
    p_notification_uuid: n.uuid,
    p_type: n.type,
    p_subtype: n.subtype,
    p_environment: n.environment,
    p_signed_at: n.signedAt,
    p_original_transaction_id: n.originalTransactionId,
  };
  if (n.purchase) {
    Object.assign(args, purchaseArgs(n.purchase), {
      p_purchase_signed_at: n.purchase.signedAt,
      p_token_user: n.purchase.accountToken,
    });
  }
  if (n.renewal) {
    Object.assign(args, {
      p_renewal_auto_renew: n.renewal.autoRenew,
      p_renewal_grace_expires_at: n.renewal.graceExpiresAt,
      p_renewal_signed_at: n.renewal.signedAt,
    });
  }

  let outcome: unknown;
  try {
    outcome = await deps.rpc("pro_apply_apple_notification", args);
  } catch (error) {
    console.error(`apple-notifications: ${error instanceof DatabaseError ? error.message : "database unreachable"}`);
    return reply(500, { message: "try again later" });
  }
  console.log(`apple-notifications: ${n.environment} ${n.type}${n.subtype ? `/${n.subtype}` : ""}: ${outcome}`);
  return reply(200, { message: "ok" });
}
