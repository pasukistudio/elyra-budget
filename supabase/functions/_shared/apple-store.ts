// Gemeinsam für link-purchase und apple-notifications: prüft von Apple
// signierte Daten (JWS) mit Apples Bibliothek @apple/app-store-server-library
// und macht daraus die Zeile für private.pro_purchases.
// Keine Deno-APIs hier, damit die Tests auch mit Node laufen. Die Bibliothek
// wird übergeben (Deno: npm:, Node: node_modules).
import { APPLE_ROOT_CA_G3 } from "./apple-root.ts";
import { ChainError, verifyAppleJws } from "./apple-chain.ts";

/** Nur die Store-App. Die Test-App (…elyrabudget.dev) hat bei Apple keine
 * eigenen Produkte; ihre lokalen StoreKit-Käufe sind nicht von Apple signiert
 * (Umgebung Xcode) und werden abgelehnt. */
export const BUNDLE_ID = "de.pasukistudio.elyrabudget";
/** Apple-ID der App in App Store Connect. */
export const APP_APPLE_ID = 6800257447;

export type Kind = "subscription" | "lifetime";

/** Produkte, die Pro freischalten, mit Art und Apples Typ der Transaktion. */
export const PRODUCTS: Readonly<Record<string, { kind: Kind; type: string }>> = {
  "de.pasukistudio.elyrabudget.pro.monthly": { kind: "subscription", type: "Auto-Renewable Subscription" },
  "de.pasukistudio.elyrabudget.pro.yearly": { kind: "subscription", type: "Auto-Renewable Subscription" },
  "de.pasukistudio.elyrabudget.pro.lifetime.v1": { kind: "lifetime", type: "Non-Consumable" },
};

export type Environment = "Production" | "Sandbox";
const ENVIRONMENTS: readonly string[] = ["Production", "Sandbox"];

/** Ein JWS von Apple ist etwa 5 KB groß (drei Zertifikate plus Inhalt). */
export const MAX_JWS_LENGTH = 16_000;
/** Eine Meldung enthält Transaktion und Verlängerungsinfo noch einmal
 * kodiert, etwa 18 KB. */
export const MAX_NOTIFICATION_LENGTH = 4 * MAX_JWS_LENGTH;

// Was hier von der Bibliothek gebraucht wird.
type Decoded = Record<string, unknown>;
export interface Verifier {
  verifyAndDecodeTransaction(jws: string): Promise<Decoded>;
  verifyAndDecodeRenewalInfo(jws: string): Promise<Decoded>;
  verifyAndDecodeNotification(jws: string): Promise<Decoded>;
}
export interface AppleLibrary {
  SignedDataVerifier: new (
    roots: Uint8Array[],
    enableOnlineChecks: boolean,
    environment: never,
    bundleId: string,
    appAppleId?: number,
  ) => Verifier;
  VerificationStatus: { RETRYABLE_VERIFICATION_FAILURE: number };
}

/** Abgelehnt, mit passender HTTP-Antwort. `reason` ist kurz und enthält nie
 * Inhalte des Kaufs. */
export class Rejected extends Error {
  readonly status: number;
  readonly reason: string;
  constructor(status: number, reason: string) {
    super(reason);
    this.status = status;
    this.reason = reason;
  }
}

/** Ein Kauf, wie er gespeichert wird. Zeiten als ISO-Text. */
export interface Purchase {
  originalTransactionId: string;
  transactionId: string;
  environment: Environment;
  productId: string;
  kind: Kind;
  ownership: "PURCHASED" | "FAMILY_SHARED";
  purchasedAt: string;
  expiresAt: string | null;
  revokedAt: string | null;
  isTrial: boolean;
  signedAt: string;
  /** appAccountToken, klein geschrieben, oder null. */
  accountToken: string | null;
}

export interface Renewal {
  originalTransactionId: string;
  autoRenew: boolean | null;
  graceExpiresAt: string | null;
  signedAt: string;
}

export interface Notification {
  uuid: string;
  type: string;
  subtype: string | null;
  environment: Environment;
  signedAt: string;
  /** Kennung des Kaufs, auch wenn das Produkt nicht zu Pro gehört. */
  originalTransactionId: string | null;
  /** null: kein Kauf in der Meldung oder fremdes Produkt. */
  purchase: Purchase | null;
  renewal: Renewal | null;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const TRANSACTION_ID = /^[0-9]{1,32}$/;
const NAME = /^[A-Z_]{1,64}$/;

/** Millisekunden seit 1970 als ISO-Text; null, wenn nicht vorhanden. */
function optionalTime(value: unknown): string | null {
  if (value === undefined || value === null) return null;
  // Zwischen 2008 (App Store) und 2200.
  if (typeof value !== "number" || !Number.isFinite(value) || value < 1.2e12 || value > 7.3e12) {
    throw new Rejected(400, "bad date");
  }
  return new Date(value).toISOString();
}

function time(value: unknown): string {
  const result = optionalTime(value);
  if (result === null) throw new Rejected(400, "missing date");
  return result;
}

function id(value: unknown): string {
  if (typeof value !== "string" || !TRANSACTION_ID.test(value)) throw new Rejected(400, "bad transaction id");
  return value;
}

/** Inhalt eines JWS ohne Prüfung lesen, nur um die richtige Prüfung (Umgebung)
 * zu wählen. Entscheidend ist danach allein die geprüfte Fassung. */
function peek(jws: unknown, limit = MAX_JWS_LENGTH): Decoded {
  if (typeof jws !== "string" || jws.length === 0 || jws.length > limit) {
    throw new Rejected(400, "bad signed data");
  }
  const parts = jws.split(".");
  if (parts.length !== 3) throw new Rejected(400, "bad signed data");
  try {
    const text = atob(parts[1].replace(/-/g, "+").replace(/_/g, "/"));
    const payload = JSON.parse(new TextDecoder().decode(Uint8Array.from(text, (c) => c.charCodeAt(0))));
    if (typeof payload !== "object" || payload === null || Array.isArray(payload)) throw new Error();
    return payload;
  } catch {
    throw new Rejected(400, "bad signed data");
  }
}

function environmentOf(value: unknown): Environment {
  // Xcode und LocalTesting sind nicht von Apple signiert: nie annehmen.
  if (typeof value !== "string" || !ENVIRONMENTS.includes(value)) throw new Rejected(400, "bad environment");
  return value as Environment;
}

/** Prüft Apples signierte Daten. Je Umgebung eine eigene Prüfung der
 * Bibliothek: Sie verlangt, dass die Daten zur Umgebung passen, und prüft in
 * Production auch die Apple-ID der App. */
export class AppleCheck {
  private readonly verifiers: Record<Environment, Verifier>;
  private readonly retryable: number;

  /**
   * @param checkAtNow Die Zertifikate gegen die aktuelle Zeit prüfen statt
   *   gegen das Signaturdatum. Sperrlisten (OCSP) werden nicht abgefragt.
   * @param roots Nur für Tests: andere Wurzelzertifikate (DER).
   */
  constructor(lib: AppleLibrary, checkAtNow: boolean, roots?: Uint8Array[]) {
    const trusted = roots ?? [Uint8Array.from(atob(APPLE_ROOT_CA_G3), (c) => c.charCodeAt(0))];
    // Online-Prüfungen der Bibliothek immer aus (sie brauchen node:crypto-
    // Funktionen, die im Deno des Servers fehlen); die Kette prüft apple-chain.ts.
    const make = (environment: Environment): Verifier => {
      const verifier = new lib.SignedDataVerifier(trusted, false, environment as never, BUNDLE_ID, APP_APPLE_ID);
      // Heißt die Methode in einer anderen Fassung der Bibliothek anders, wäre
      // die eigene Prüfung wirkungslos: dann lieber beim Start abbrechen.
      if (typeof (verifier as unknown as { verifyJWT?: unknown }).verifyJWT !== "function") {
        throw new Error("app-store-server-library: verifyJWT not found");
      }
      (verifier as unknown as { verifyJWT: unknown }).verifyJWT = (
        jws: string,
        validator: { validate(value: unknown): boolean },
        signedDate: (payload: Decoded) => Date,
      ) => verifyAppleJws(jws, validator, signedDate, trusted, checkAtNow);
      return verifier;
    };
    this.verifiers = { Production: make("Production"), Sandbox: make("Sandbox") };
    this.retryable = lib.VerificationStatus.RETRYABLE_VERIFICATION_FAILURE;
  }

  private async verify(action: () => Promise<Decoded>): Promise<Decoded> {
    try {
      return await action();
    } catch (error) {
      if (error instanceof Rejected) throw error;
      const status = (error as { status?: unknown })?.status;
      if (status === this.retryable) throw new Rejected(503, "verification unavailable");
      // Grund: fester Text aus apple-chain.ts, sonst nur die Art des Fehlers.
      // Nie Inhalte des Kaufs.
      const detail = error instanceof ChainError ? error.detail : `${(error as Error)?.name ?? "error"}`.slice(0, 40);
      throw new Rejected(
        400,
        typeof status === "number" ? `verification failed (${status}: ${detail})` : `verification failed (${detail})`,
      );
    }
  }

  /** Eine signierte Transaktion (von der App oder aus einer Meldung).
   * null: gehört nicht zu Pro. */
  async transaction(jws: unknown): Promise<{ purchase: Purchase | null; originalTransactionId: string }> {
    const environment = environmentOf(peek(jws).environment);
    const t = await this.verify(() => this.verifiers[environment].verifyAndDecodeTransaction(jws as string));
    return toPurchase(t, environment);
  }

  /** Eine Meldung von Apple samt der darin signierten Transaktion und
   * Verlängerungsinfo. */
  async notification(jws: unknown): Promise<Notification> {
    const claimed = peek(jws, MAX_NOTIFICATION_LENGTH) as { data?: Decoded; summary?: Decoded };
    const environment = environmentOf(claimed.data?.environment ?? claimed.summary?.environment);
    const verifier = this.verifiers[environment];
    const n = await this.verify(() => verifier.verifyAndDecodeNotification(jws as string));

    const data = (n.data ?? n.summary) as Decoded | undefined;
    // Die Bibliothek prüft die Apple-ID der App nur in Production.
    if (data?.appAppleId !== undefined && data.appAppleId !== APP_APPLE_ID) {
      throw new Rejected(400, "verification failed (3)");
    }
    if (typeof n.notificationUUID !== "string" || !UUID.test(n.notificationUUID)) {
      throw new Rejected(400, "bad notification id");
    }
    if (typeof n.notificationType !== "string" || !NAME.test(n.notificationType)) {
      throw new Rejected(400, "bad notification type");
    }
    if (n.subtype !== undefined && (typeof n.subtype !== "string" || !NAME.test(n.subtype))) {
      throw new Rejected(400, "bad notification subtype");
    }
    const result: Notification = {
      uuid: n.notificationUUID.toLowerCase(),
      type: n.notificationType,
      subtype: (n.subtype as string | undefined) ?? null,
      environment,
      signedAt: time(n.signedDate),
      originalTransactionId: null,
      purchase: null,
      renewal: null,
    };

    const signedTransaction = n.data && (n.data as Decoded).signedTransactionInfo;
    if (signedTransaction === undefined) return result;
    const t = await this.verify(() => verifier.verifyAndDecodeTransaction(signedTransaction as string));
    const { purchase, originalTransactionId } = toPurchase(t, environment);
    result.originalTransactionId = originalTransactionId;
    result.purchase = purchase;

    const signedRenewal = (n.data as Decoded).signedRenewalInfo;
    if (purchase?.kind === "subscription" && signedRenewal !== undefined) {
      const r = await this.verify(() => verifier.verifyAndDecodeRenewalInfo(signedRenewal as string));
      // Gehört die Info nicht zu diesem Abo, wird sie nicht benutzt.
      if (r.originalTransactionId === purchase.originalTransactionId) {
        result.renewal = {
          originalTransactionId: purchase.originalTransactionId,
          autoRenew: r.autoRenewStatus === 1 ? true : r.autoRenewStatus === 0 ? false : null,
          graceExpiresAt: optionalTime(r.gracePeriodExpiresDate),
          signedAt: time(r.signedDate),
        };
      }
    }
    return result;
  }
}

/** Aus einer geprüften Transaktion die Zeile für pro_purchases. */
export function toPurchase(
  t: Decoded,
  environment: Environment,
): { purchase: Purchase | null; originalTransactionId: string } {
  const originalTransactionId = id(t.originalTransactionId);
  const product = typeof t.productId === "string" && Object.hasOwn(PRODUCTS, t.productId)
    ? PRODUCTS[t.productId]
    : undefined;
  // Fremdes Produkt oder unerwarteter Typ: nicht Pro, nichts speichern.
  if (!product || t.type !== product.type) {
    return { purchase: null, originalTransactionId };
  }
  if (t.inAppOwnershipType !== "PURCHASED" && t.inAppOwnershipType !== "FAMILY_SHARED") {
    throw new Rejected(400, "bad ownership");
  }
  const expiresAt = product.kind === "subscription" ? time(t.expiresDate) : null;
  // Bei einem Wechsel auf ein höheres Abo widerruft Apple die alte
  // Transaktion (isUpgraded). Das ist kein Verlust von Pro.
  const revokedAt = t.isUpgraded === true ? null : optionalTime(t.revocationDate);
  const token = typeof t.appAccountToken === "string" && UUID.test(t.appAccountToken)
    ? t.appAccountToken.toLowerCase()
    : null;
  return {
    originalTransactionId,
    purchase: {
      originalTransactionId,
      transactionId: id(t.transactionId),
      environment,
      productId: t.productId as string,
      kind: product.kind,
      ownership: t.inAppOwnershipType,
      purchasedAt: time(t.purchaseDate),
      expiresAt,
      revokedAt,
      // Einführungsangebot als kostenlose Testphase.
      isTrial: t.offerType === 1 && (t.offerDiscountType === undefined || t.offerDiscountType === "FREE_TRIAL"),
      signedAt: time(t.signedDate),
      accountToken: token,
    },
  };
}

/** Liest den Text einer Anfrage, höchstens `limit` Bytes. */
export async function readBody(request: Request, limit: number): Promise<string> {
  const declared = Number(request.headers.get("content-length") ?? "0");
  if (!Number.isFinite(declared) || declared > limit) throw new Rejected(413, "too large");
  if (!request.body) return "";
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > limit) {
      await reader.cancel().catch(() => {});
      throw new Rejected(413, "too large");
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    throw new Rejected(400, "bad request");
  }
}

export function reply(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

/** Ruft eine Funktion der Datenbank über die API (PostgREST) mit dem
 * service_role-Schlüssel. */
export type Rpc = (name: string, args: Record<string, unknown>) => Promise<unknown>;

export class DatabaseError extends Error {
  readonly status: number;
  readonly code: string;
  constructor(status: number, code: string) {
    super(`database ${status} ${code}`);
    this.status = status;
    this.code = code;
  }
}

export function restRpc(url: string, key: string, send: typeof fetch = fetch): Rpc {
  return async (name, args) => {
    const headers: Record<string, string> = { "Content-Type": "application/json", apikey: key };
    // Alter service_role-Schlüssel (JWT) auch als Bearer; neue Secret Keys
    // (sb_secret_…) nur als apikey.
    if (key.startsWith("eyJ")) headers.Authorization = `Bearer ${key}`;
    const response = await send(`${url}/rest/v1/rpc/${name}`, {
      method: "POST",
      headers,
      body: JSON.stringify(args),
    });
    if (!response.ok) {
      // Nur den Fehlercode weitergeben: Die Meldung kann Werte enthalten.
      const body = await response.json().catch(() => ({}));
      throw new DatabaseError(response.status, typeof body?.code === "string" ? body.code.slice(0, 16) : "");
    }
    return await response.json();
  };
}

/** Kaufdaten als Parameter der Datenbankfunktionen. */
export function purchaseArgs(p: Purchase): Record<string, unknown> {
  return {
    p_original_transaction_id: p.originalTransactionId,
    p_transaction_id: p.transactionId,
    p_environment: p.environment,
    p_product_id: p.productId,
    p_kind: p.kind,
    p_ownership: p.ownership,
    p_purchased_at: p.purchasedAt,
    p_expires_at: p.expiresAt,
    p_revoked_at: p.revokedAt,
    p_is_trial: p.isTrial,
  };
}
