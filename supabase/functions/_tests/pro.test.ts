// Tests für link-purchase und apple-notifications mit Apples Bibliothek und
// einer selbst erzeugten Zertifikatskette. Nichts geht an Apple oder Supabase.
//
// Node (ab 23.6, TypeScript ohne Übersetzung):
//   APPLE_LIBRARY_DIR=<Ordner mit node_modules/@apple/app-store-server-library> \
//     node --test supabase/functions/_tests/pro.test.ts
// Deno (lädt die Bibliothek per npm:):
//   deno test --no-check --no-lock --allow-net=127.0.0.1 --allow-env --allow-read \
//     supabase/functions/_tests/pro.test.ts
// Die Bibliothek gehört nicht ins Repo; für Node außerhalb installieren:
//   npm install --prefix <Ordner> @apple/app-store-server-library@3.1.0
import { after, before, describe, it } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { Buffer } from "node:buffer";
import {
  APP_APPLE_ID,
  AppleCheck,
  type AppleLibrary,
  BUNDLE_ID,
  DatabaseError,
  MAX_NOTIFICATION_LENGTH,
  readBody,
  Rejected,
  restRpc,
} from "../_shared/apple-store.ts";
import { APPLE_ROOT_CA_G3 } from "../_shared/apple-root.ts";
import { authServerCaller, type Caller, handleLink, MAX_TRANSACTIONS } from "../link-purchase/handler.ts";
import { handleNotification } from "../apple-notifications/handler.ts";
import { type Chain, makeChain } from "./chain.ts";
import { REAL_APPLE_DATE, REAL_APPLE_INTERMEDIATE, REAL_APPLE_LEAF, REAL_APPLE_ROOT } from "./apple-real.ts";
import { verifyAppleJws, verifyChain } from "../_shared/apple-chain.ts";

// deno-lint-ignore no-explicit-any
type Any = any;

async function libraries(): Promise<{ apple: AppleLibrary; rs: Any }> {
  const deno = (globalThis as Any).Deno;
  if (deno) {
    const apple = await import("npm:@apple/app-store-server-library@3.1.0");
    const rs = await import("npm:jsrsasign@11.1.5");
    return { apple: apple as unknown as AppleLibrary, rs: rs.KJUR ? rs : rs.default };
  }
  const { createRequire } = await import("node:module");
  const { join } = await import("node:path");
  const dir = (globalThis as Any).process.env.APPLE_LIBRARY_DIR;
  if (!dir) throw new Error("APPLE_LIBRARY_DIR fehlt (Ordner mit node_modules der Bibliothek)");
  const require = createRequire(join(dir, "package.json"));
  return { apple: require("@apple/app-store-server-library"), rs: require("jsrsasign") };
}

// Alles, was die Funktionen loggen, wird mitgeschrieben und am Ende auf
// Käufe, Token und JWS durchsucht.
const logged: string[] = [];
const original = { log: console.log, error: console.error };
console.log = (...args: unknown[]) => logged.push(args.map(String).join(" "));
console.error = (...args: unknown[]) => logged.push(args.map(String).join(" "));

const lastLog = () => logged[logged.length - 1] ?? "";
const USER = "11111111-2222-4333-8444-555555555555";
const TOKEN = "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE";
const NOW = Date.now();
const DAY = 864e5;
const LIFETIME = "de.pasukistudio.elyrabudget.pro.lifetime.v1";
const YEARLY = "de.pasukistudio.elyrabudget.pro.yearly";

function transaction(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    bundleId: BUNDLE_ID,
    environment: "Production",
    originalTransactionId: "470001234567890",
    transactionId: "470001234567891",
    productId: LIFETIME,
    type: "Non-Consumable",
    inAppOwnershipType: "PURCHASED",
    purchaseDate: NOW - 10 * DAY,
    originalPurchaseDate: NOW - 10 * DAY,
    signedDate: NOW - DAY,
    appAccountToken: TOKEN,
    ...overrides,
  };
}

function subscription(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return transaction({
    productId: YEARLY,
    type: "Auto-Renewable Subscription",
    expiresDate: NOW + 355 * DAY,
    offerType: 1,
    offerDiscountType: "FREE_TRIAL",
    ...overrides,
  });
}

function notification(chain: Chain, data: Record<string, unknown>, overrides: Record<string, unknown> = {}) {
  return chain.sign({
    notificationType: "DID_RENEW",
    notificationUUID: "0f0e0d0c-0b0a-4908-8706-050403020100",
    version: "2.0",
    signedDate: NOW,
    data: { appAppleId: APP_APPLE_ID, bundleId: BUNDLE_ID, environment: "Production", ...data },
    ...overrides,
  });
}

interface Call {
  name: string;
  args: Record<string, unknown>;
}
function fakeRpc(result: unknown = "linked") {
  const calls: Call[] = [];
  const rpc = (name: string, args: Record<string, unknown>) => {
    calls.push({ name, args });
    if (result instanceof Error) return Promise.reject(result);
    return Promise.resolve(result);
  };
  return { rpc, calls };
}

const signedIn = (): Promise<Caller> => Promise.resolve({ user: USER });

function post(body: unknown, headers: Record<string, string> = {}): Request {
  return new Request("http://localhost/fn", {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: "Bearer x", ...headers },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

let apple: AppleLibrary;
let rs: Any;
let chain: Chain;
let check: AppleCheck;

before(async () => {
  ({ apple, rs } = await libraries());
  chain = await makeChain(rs, { apple: true });
  check = new AppleCheck(apple, false, [chain.rootDer]);
});

after(async () => {
  await chain.close();
  console.log = original.log;
  console.error = original.error;
});

describe("Wurzelzertifikat", () => {
  it("ist Apple Root CA - G3 (Fingerabdruck wie auf apple.com)", () => {
    const digest = createHash("sha256").update(Buffer.from(APPLE_ROOT_CA_G3, "base64")).digest("hex");
    assert.equal(digest, "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179");
  });

  it("mit Apples echter Wurzel gilt die selbst erzeugte Kette nicht", async () => {
    const real = new AppleCheck(apple, false);
    const { rpc, calls } = fakeRpc();
    const response = await handleLink(post({ transactions: [chain.sign(transaction())] }), {
      check: real, rpc, caller: signedIn,
    });
    assert.deepEqual(await response.json(), { results: ["invalid"] });
    assert.equal(calls.length, 0);
  });
});

describe("link-purchase", () => {
  it("verknüpft einen gültigen Lifetime-Kauf mit dem Aufrufer", async () => {
    const { rpc, calls } = fakeRpc("linked");
    const response = await handleLink(post({ transactions: [chain.sign(transaction())] }), {
      check, rpc, caller: signedIn,
    });
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { results: ["linked"] });
    assert.equal(calls.length, 1);
    assert.equal(calls[0].name, "pro_link_purchase");
    assert.deepEqual(calls[0].args, {
      p_user: USER,
      p_original_transaction_id: "470001234567890",
      p_transaction_id: "470001234567891",
      p_environment: "Production",
      p_product_id: LIFETIME,
      p_kind: "lifetime",
      p_ownership: "PURCHASED",
      p_purchased_at: new Date(NOW - 10 * DAY).toISOString(),
      p_expires_at: null,
      p_revoked_at: null,
      p_is_trial: false,
      p_signed_at: new Date(NOW - DAY).toISOString(),
    });
    // Der Token im Kauf entscheidet beim Verknüpfen nicht (der letzte gewinnt).
    assert.ok(!("p_token_user" in calls[0].args));
  });

  it("Abo: Ablauf, Testphase, Sandbox getrennt", async () => {
    const { rpc, calls } = fakeRpc("updated");
    await handleLink(post({ transactions: [chain.sign(subscription({ environment: "Sandbox" }))] }), {
      check, rpc, caller: signedIn,
    });
    assert.equal(calls[0].args.p_environment, "Sandbox");
    assert.equal(calls[0].args.p_kind, "subscription");
    assert.equal(calls[0].args.p_expires_at, new Date(NOW + 355 * DAY).toISOString());
    assert.equal(calls[0].args.p_is_trial, true);
  });

  it("Rückerstattung zählt, Wechsel auf ein höheres Abo nicht", async () => {
    const { rpc, calls } = fakeRpc("updated");
    await handleLink(
      post({
        transactions: [
          chain.sign(subscription({ revocationDate: NOW - DAY, revocationReason: 0 })),
          chain.sign(subscription({ revocationDate: NOW - DAY, isUpgraded: true })),
        ],
      }),
      { check, rpc, caller: signedIn },
    );
    assert.equal(calls[0].args.p_revoked_at, new Date(NOW - DAY).toISOString());
    assert.equal(calls[1].args.p_revoked_at, null);
  });

  it("lehnt fremde App, Xcode-Käufe, kaputte Signatur und falsche Ketten ab", async () => {
    const good = chain.sign(transaction());
    const [head, body] = good.split(".");
    const otherBody = Buffer.from(JSON.stringify(transaction({ productId: YEARLY }))).toString("base64url");
    const noIntermediateOid = await makeChain(rs, { apple: true, sameRootAs: chain, intermediateOid: false });
    const noLeafOid = await makeChain(rs, { apple: true, sameRootAs: chain, leafOid: false });
    const stranger = await makeChain(rs, { apple: true });
    const { rpc, calls } = fakeRpc();
    const response = await handleLink(
      post({
        transactions: [
          chain.sign(transaction({ bundleId: "de.pasukistudio.elyrabudget.dev" })),
          chain.sign(transaction({ environment: "Xcode" })),
          chain.sign(transaction({ environment: "LocalTesting" })),
          `${head}.${otherBody}.${good.split(".")[2]}`,
          `${head}.${body}.`,
          noIntermediateOid.sign(transaction()),
          noLeafOid.sign(transaction()),
          stranger.sign(transaction()),
          "kein jws",
          42,
        ],
      }),
      { check, rpc, caller: signedIn },
    );
    assert.equal(response.status, 200);
    assert.deepEqual((await response.json()).results, Array(10).fill("invalid"));
    assert.equal(calls.length, 0);
  });

  it("fremde Produkte und falscher Typ werden nicht gespeichert", async () => {
    const { rpc, calls } = fakeRpc();
    const response = await handleLink(
      post({
        transactions: [
          chain.sign(transaction({ productId: "de.pasukistudio.elyrabudget.tip" })),
          chain.sign(transaction({ productId: "__proto__" })),
          chain.sign(transaction({ type: "Consumable" })),
          chain.sign(subscription({ type: "Non-Renewing Subscription" })),
        ],
      }),
      { check, rpc, caller: signedIn },
    );
    assert.deepEqual((await response.json()).results, ["ignored", "ignored", "ignored", "ignored"]);
    assert.equal(calls.length, 0);
  });

  it("Abo ohne Ablaufdatum oder mit kaputter Kennung ist ungültig", async () => {
    const { rpc, calls } = fakeRpc();
    const response = await handleLink(
      post({
        transactions: [
          chain.sign(subscription({ expiresDate: undefined })),
          chain.sign(transaction({ originalTransactionId: "1; drop table" })),
          chain.sign(transaction({ signedDate: undefined })),
          chain.sign(transaction({ inAppOwnershipType: "UNKNOWN" })),
        ],
      }),
      { check, rpc, caller: signedIn },
    );
    assert.deepEqual((await response.json()).results, ["invalid", "invalid", "invalid", "invalid"]);
    assert.equal(calls.length, 0);
  });

  it("ohne Anmeldung, falsche Methode, falsche Form, zu groß", async () => {
    const { rpc, calls } = fakeRpc();
    const deps = { check, rpc, caller: signedIn };
    const jws = chain.sign(transaction());
    const statusOf = async (request: Request, d = deps) => (await handleLink(request, d)).status;
    assert.equal(await statusOf(post({ transactions: [jws] }), { ...deps, caller: () => Promise.resolve({ status: 401 }) }), 401);
    assert.equal(await statusOf(post({ transactions: [jws] }), { ...deps, caller: () => Promise.resolve({ status: 503 }) }), 503);
    assert.equal(await statusOf(new Request("http://localhost/fn")), 405);
    assert.equal(await statusOf(post("{kaputt")), 400);
    assert.equal(await statusOf(post({ transactions: [] })), 400);
    assert.equal(await statusOf(post({ transactions: jws })), 400);
    assert.equal(await statusOf(post({ transactions: Array(MAX_TRANSACTIONS + 1).fill(jws) })), 400);
    assert.equal(await statusOf(post({ transactions: ["x".repeat(200_000)] })), 413);
    assert.equal(calls.length, 0);
  });

  it("Datenbank schreibt nicht: 500, die App wiederholt später", async () => {
    const { rpc } = fakeRpc(new DatabaseError(500, "XX000"));
    const response = await handleLink(post({ transactions: [chain.sign(transaction())] }), {
      check, rpc, caller: signedIn,
    });
    assert.equal(response.status, 500);
  });

  it("fragt den Auth-Server und lässt anonyme Konten nicht zu", async () => {
    const answers: Array<[number, unknown] | Error> = [
      [200, { id: USER }],
      [200, { id: USER, is_anonymous: true }],
      [401, {}],
      [500, {}],
      [200, { id: "keine uuid" }],
      new Error("offline"),
    ];
    const seen: Array<Record<string, string>> = [];
    const send = ((_url: string, init: RequestInit) => {
      seen.push(init.headers as Record<string, string>);
      const next = answers.shift()!;
      if (next instanceof Error) return Promise.reject(next);
      return Promise.resolve(new Response(JSON.stringify(next[1]), { status: next[0] }));
    }) as typeof fetch;
    const caller = authServerCaller("https://example.supabase.co", "publishable", send);
    const results = [];
    for (let i = 0; i < 6; i++) results.push(await caller(post({}, { Authorization: "Bearer token" })));
    assert.deepEqual(results, [
      { user: USER }, { status: 403 }, { status: 401 }, { status: 503 }, { status: 401 }, { status: 503 },
    ]);
    assert.equal(seen[0].Authorization, "Bearer token");
    assert.equal(seen[0].apikey, "publishable");
    // Ohne Bearer-Token wird gar nicht erst gefragt.
    assert.deepEqual(await caller(post({}, { Authorization: "" })), { status: 401 });
    assert.equal(seen.length, 6);
  });
});

describe("apple-notifications", () => {
  it("Verlängerung mit Zahlungs-Kulanz: Kauf, Token und Verlängerungsinfo", async () => {
    const { rpc, calls } = fakeRpc("updated");
    const renewal = chain.sign({
      originalTransactionId: "470001234567890",
      autoRenewStatus: 1,
      gracePeriodExpiresDate: NOW + 16 * DAY,
      signedDate: NOW,
      environment: "Production",
      productId: YEARLY,
    });
    const jws = notification(chain, {
      signedTransactionInfo: chain.sign(subscription({ signedDate: NOW })),
      signedRenewalInfo: renewal,
    }, { notificationType: "DID_FAIL_TO_RENEW", subtype: "GRACE_PERIOD" });
    const response = await handleNotification(post({ signedPayload: jws }), { check, rpc });
    assert.equal(response.status, 200);
    assert.equal(calls[0].name, "pro_apply_apple_notification");
    assert.deepEqual(calls[0].args, {
      p_notification_uuid: "0f0e0d0c-0b0a-4908-8706-050403020100",
      p_type: "DID_FAIL_TO_RENEW",
      p_subtype: "GRACE_PERIOD",
      p_environment: "Production",
      p_signed_at: new Date(NOW).toISOString(),
      p_original_transaction_id: "470001234567890",
      p_transaction_id: "470001234567891",
      p_product_id: YEARLY,
      p_kind: "subscription",
      p_ownership: "PURCHASED",
      p_purchased_at: new Date(NOW - 10 * DAY).toISOString(),
      p_expires_at: new Date(NOW + 355 * DAY).toISOString(),
      p_revoked_at: null,
      p_is_trial: true,
      p_purchase_signed_at: new Date(NOW).toISOString(),
      p_token_user: TOKEN.toLowerCase(),
      p_renewal_auto_renew: true,
      p_renewal_grace_expires_at: new Date(NOW + 16 * DAY).toISOString(),
      p_renewal_signed_at: new Date(NOW).toISOString(),
    });
  });

  it("Verlängerungsinfo eines anderen Abos wird nicht benutzt", async () => {
    const { rpc, calls } = fakeRpc("updated");
    const jws = notification(chain, {
      signedTransactionInfo: chain.sign(subscription()),
      signedRenewalInfo: chain.sign({
        originalTransactionId: "999", autoRenewStatus: 0, signedDate: NOW, environment: "Production",
      }),
    });
    assert.equal((await handleNotification(post({ signedPayload: jws }), { check, rpc })).status, 200);
    assert.ok(!("p_renewal_signed_at" in calls[0].args));
  });

  it("TEST-Meldung und fremdes Produkt: nur festgehalten", async () => {
    const { rpc, calls } = fakeRpc("recorded");
    const test = notification(chain, {}, { notificationType: "TEST", data: { bundleId: BUNDLE_ID, environment: "Sandbox" } });
    assert.equal((await handleNotification(post({ signedPayload: test }), { check, rpc })).status, 200);
    assert.equal(calls[0].args.p_type, "TEST");
    assert.equal(calls[0].args.p_original_transaction_id, null);
    assert.ok(!("p_kind" in calls[0].args));

    const other = notification(chain, {
      signedTransactionInfo: chain.sign(transaction({ productId: "de.pasukistudio.elyrabudget.tip", type: "Consumable" })),
    }, { notificationType: "ONE_TIME_CHARGE" });
    assert.equal((await handleNotification(post({ signedPayload: other }), { check, rpc })).status, 200);
    assert.equal(calls[1].args.p_original_transaction_id, "470001234567890");
    assert.ok(!("p_kind" in calls[1].args));
  });

  it("lehnt falsche App, Umgebung, Signatur und Form mit 400 ab", async () => {
    const { rpc, calls } = fakeRpc();
    const tx = chain.sign(transaction());
    const stranger = await makeChain(rs);
    const cases = [
      notification(chain, { signedTransactionInfo: tx, appAppleId: 1 }),
      // Sandbox: Die Bibliothek prüft die Apple-ID dort nicht, die Funktion schon.
      notification(chain, { signedTransactionInfo: chain.sign(transaction({ environment: "Sandbox" })), environment: "Sandbox", appAppleId: 1 }),
      notification(chain, { signedTransactionInfo: tx, bundleId: "com.example" }),
      notification(chain, { signedTransactionInfo: tx, environment: "Xcode" }),
      // Meldung in Production, Transaktion aus der Sandbox.
      notification(chain, { signedTransactionInfo: chain.sign(transaction({ environment: "Sandbox" })) }),
      // Transaktion einer anderen App in einer echten Meldung.
      notification(chain, { signedTransactionInfo: chain.sign(transaction({ bundleId: "com.example" })) }),
      notification(chain, { signedTransactionInfo: tx }, { notificationUUID: "keine-uuid" }),
      notification(chain, { signedTransactionInfo: tx }, { notificationType: "drop table" }),
      notification(stranger, { signedTransactionInfo: stranger.sign(transaction()) }),
      notification(chain, { signedTransactionInfo: stranger.sign(transaction()) }),
      "a.b.c",
    ];
    for (const signedPayload of cases) {
      const response = await handleNotification(post({ signedPayload }), { check, rpc });
      assert.equal(response.status, 400, signedPayload.slice(0, 20));
    }
    assert.equal(calls.length, 0);
    assert.equal((await handleNotification(post("{"), { check, rpc })).status, 400);
    assert.equal((await handleNotification(post({ signedPayload: 1 }), { check, rpc })).status, 400);
    assert.equal((await handleNotification(new Request("http://localhost/fn"), { check, rpc })).status, 405);
    assert.equal(
      (await handleNotification(post({ signedPayload: "x".repeat(MAX_NOTIFICATION_LENGTH + 1000) }), { check, rpc })).status,
      413,
    );
  });

  it("Sandbox-Meldung ohne Apple-ID ist in Ordnung", async () => {
    const { rpc, calls } = fakeRpc("stored");
    const jws = chain.sign({
      notificationType: "SUBSCRIBED", subtype: "INITIAL_BUY",
      notificationUUID: "0f0e0d0c-0b0a-4908-8706-050403020101", signedDate: NOW,
      data: { bundleId: BUNDLE_ID, environment: "Sandbox", signedTransactionInfo: chain.sign(subscription({ environment: "Sandbox" })) },
    });
    assert.equal((await handleNotification(post({ signedPayload: jws }), { check, rpc })).status, 200);
    assert.equal(calls[0].args.p_environment, "Sandbox");
  });

  it("Datenbankfehler: 500, damit Apple wiederholt; bekannte Meldung: 200", async () => {
    const jws = notification(chain, { signedTransactionInfo: chain.sign(transaction()) });
    const failing = fakeRpc(new DatabaseError(503, "PGRST000"));
    assert.equal((await handleNotification(post({ signedPayload: jws }), { check, rpc: failing.rpc })).status, 500);
    const duplicate = fakeRpc("duplicate");
    assert.equal((await handleNotification(post({ signedPayload: jws }), { check, rpc: duplicate.rpc })).status, 200);
  });
});

describe("Gültigkeit der Zertifikate", () => {
  it("zum Signaturdatum (App) oder zu jetzt (Meldung); außerhalb: 400 mit Grund", async () => {
    const { rpc } = fakeRpc("updated");
    // Zertifikate der Testkette gelten von vor 30 Tagen bis in einem Jahr.
    const old = notification(chain, { signedTransactionInfo: chain.sign(transaction()) }, { signedDate: NOW - 400 * DAY });
    const future = notification(chain, { signedTransactionInfo: chain.sign(transaction()) }, { signedDate: NOW + 400 * DAY });
    const status = async (jws: string, atNow: boolean) =>
      handleNotification(post({ signedPayload: jws }), { check: new AppleCheck(apple, atNow, [chain.rootDer]), rpc });
    // Gegen das Signaturdatum geprüft: davor und danach ungültig.
    assert.equal((await status(old, false)).status, 400);
    assert.match(lastLog(), /verification failed \(6: leaf certificate not valid at check date\)/);
    assert.equal((await status(future, false)).status, 400);
    // Gegen jetzt geprüft: gültig, egal was im JWS steht.
    assert.equal((await status(old, true)).status, 200);
    assert.equal((await status(future, true)).status, 200);
  });

  it("falsche Wurzel und kaputte Signatur nennen den Grund", async () => {
    const stranger = await makeChain(rs, { apple: true });
    const { rpc } = fakeRpc("updated");
    const answer = async (jws: string) => {
      assert.equal((await handleNotification(post({ signedPayload: jws }), { check, rpc })).status, 400);
      return lastLog();
    };
    assert.match(
      await answer(notification(stranger, { signedTransactionInfo: stranger.sign(transaction()) })),
      /intermediate not issued by trusted root/,
    );
    const good = notification(chain, { signedTransactionInfo: chain.sign(transaction()) });
    const [head, body, signature] = good.split(".");
    const flipped = signature.slice(0, -2) + (signature.endsWith("AA") ? "BB" : "AA");
    assert.match(await answer(`${head}.${body}.${flipped}`), /signature does not match/);
  });
});

describe("Zertifikatskette", () => {
  const reasonOf = async (jws: string, at = check): Promise<string> => {
    try {
      await at.transaction(jws);
    } catch (error) {
      if (error instanceof Rejected) return error.reason;
      throw error;
    }
    return "accepted";
  };

  it("unter vertrauter Wurzel zählen Apples Kennungen, nicht nur die Wurzel", async () => {
    const noIntermediateOid = await makeChain(rs, { apple: true, sameRootAs: chain, intermediateOid: false });
    const noLeafOid = await makeChain(rs, { apple: true, sameRootAs: chain, leafOid: false });
    assert.equal(await reasonOf(chain.sign(transaction())), "accepted");
    assert.match(await reasonOf(noIntermediateOid.sign(transaction())), /\(1: intermediate lacks Apple OID\)/);
    assert.match(await reasonOf(noLeafOid.sign(transaction())), /\(1: leaf lacks Apple OID\)/);
  });

  it("falsches alg, falsche Länge, Reihenfolge und Wurzel als Zwischenzertifikat", async () => {
    const { leaf, intermediate, root, rootLeaf } = chain.certs;
    const payload = transaction();
    for (const alg of ["none", "HS256", "ES384", "RS256"]) {
      assert.match(await reasonOf(chain.sign(payload, { alg })), /alg is not ES256/, alg);
    }
    assert.match(await reasonOf(chain.sign(payload, { x5c: [leaf, intermediate] })), /\(5: x5c is not 3 certificates\)/);
    assert.match(
      await reasonOf(chain.sign(payload, { x5c: [leaf, intermediate, root, root] })),
      /\(5: x5c is not 3 certificates\)/,
    );
    assert.match(await reasonOf(chain.sign(payload, { x5c: [] })), /x5c is not 3 certificates/);
    assert.match(await reasonOf(chain.sign(payload, { x5c: [leaf, intermediate, 5] })), /x5c is not 3 certificates/);
    // Vertauscht: Zwischenzertifikat vorn, Blatt in der Mitte.
    assert.match(
      await reasonOf(chain.sign(payload, { x5c: [intermediate, leaf, root] })),
      /intermediate not issued by trusted root/,
    );
    assert.match(
      await reasonOf(chain.sign(payload, { x5c: [root, intermediate, leaf] })),
      /leaf not issued by intermediate/,
    );
    // Blatt direkt von der Wurzel; die Wurzel selbst als "Zwischenzertifikat".
    assert.match(
      await reasonOf(chain.sign(payload, { x5c: [rootLeaf, root, root] })),
      /intermediate lacks Apple OID/,
    );
    // Kaputte Zertifikate.
    assert.match(await reasonOf(chain.sign(payload, { x5c: ["AAAA", intermediate, root] })), /\(6: /);
    assert.match(await reasonOf(chain.sign(payload, { x5c: [leaf, leaf.slice(0, 200), root] })), /\(6: /);
  });

  it("ungültiges Prüfdatum wird abgelehnt", async () => {
    const jws = chain.sign(transaction());
    const validator = { validate: () => true };
    await assert.rejects(
      verifyAppleJws(jws, validator, () => new Date(NaN), [chain.rootDer], false),
      /check date is invalid/,
    );
    await verifyAppleJws(jws, validator, () => new Date(NOW), [chain.rootDer], false);
  });

  it("Apples echte Kette (Receipt Signing, WWDR G6, Root G3) wird gelesen und geprüft", async () => {
    const root = Uint8Array.from(Buffer.from(REAL_APPLE_ROOT, "base64"));
    const at = new Date(REAL_APPLE_DATE);
    // Kette und Kennungen stimmen: Das ist die Form, die der Server sieht.
    const leaf = await verifyChain([REAL_APPLE_LEAF, REAL_APPLE_INTERMEDIATE, REAL_APPLE_ROOT], [root], at);
    assert.ok(leaf.spki.length > 50);
    assert.equal(leaf.curve, "1.2.840.10045.3.1.7");
    // Eine andere Wurzel (oder vertauscht) gilt nicht.
    await assert.rejects(
      verifyChain([REAL_APPLE_LEAF, REAL_APPLE_INTERMEDIATE, REAL_APPLE_ROOT], [chain.rootDer], at),
      /intermediate not issued by trusted root/,
    );
    await assert.rejects(
      verifyChain([REAL_APPLE_INTERMEDIATE, REAL_APPLE_LEAF, REAL_APPLE_ROOT], [root], at),
      /intermediate not issued by trusted root/,
    );
    // Außerhalb der Gültigkeit des Signierzertifikats.
    await assert.rejects(
      verifyChain([REAL_APPLE_LEAF, REAL_APPLE_INTERMEDIATE, REAL_APPLE_ROOT], [root], new Date(NOW + 20 * 365 * DAY)),
      /not valid at check date/,
    );
    // Ganzes JWS mit Apples Kette, aber ohne Apples Schlüssel: kommt bis zur
    // Signatur und scheitert dort.
    const b64 = (value: unknown) => Buffer.from(JSON.stringify(value)).toString("base64url");
    const jws = `${b64({ alg: "ES256", x5c: [REAL_APPLE_LEAF, REAL_APPLE_INTERMEDIATE, REAL_APPLE_ROOT] })}.${
      b64(transaction({ signedDate: REAL_APPLE_DATE }))
    }.${Buffer.alloc(64, 7).toString("base64url")}`;
    assert.match(await reasonOf(jws, new AppleCheck(apple, false, [root])), /\(1: signature does not match\)/);
    // Mit Apples echter Wurzel (fest eingebaut) ebenso.
    assert.match(await reasonOf(jws, new AppleCheck(apple, false)), /\(1: signature does not match\)/);
  });
});

describe("Hilfen", () => {
  it("liest höchstens die Grenze, auch ohne Content-Length", async () => {
    const stream = new ReadableStream<Uint8Array>({
      start(controller) {
        for (let i = 0; i < 10; i++) controller.enqueue(new Uint8Array(1000));
        controller.close();
      },
    });
    const request = new Request("http://localhost/fn", { method: "POST", body: stream, duplex: "half" } as RequestInit);
    await assert.rejects(readBody(request, 5000), (error: unknown) => error instanceof Rejected && error.status === 413);
    assert.equal(await readBody(post("hallo"), 5000), "hallo");
  });

  it("Datenbank über die API: Schlüssel richtig, Fehler ohne Inhalt", async () => {
    const seen: Array<{ url: string; headers: Record<string, string> }> = [];
    let answer = new Response('"linked"', { status: 200 });
    const send = ((url: string, init: RequestInit) => {
      seen.push({ url, headers: init.headers as Record<string, string> });
      return Promise.resolve(answer);
    }) as typeof fetch;
    assert.equal(await restRpc("https://x.supabase.co", "eyJabc", send)("pro_link_purchase", {}), "linked");
    assert.equal(seen[0].url, "https://x.supabase.co/rest/v1/rpc/pro_link_purchase");
    assert.equal(seen[0].headers.Authorization, "Bearer eyJabc");
    answer = new Response('"ok"', { status: 200 });
    await restRpc("https://x.supabase.co", "sb_secret_abc", send)("f", {});
    assert.equal(seen[1].headers.apikey, "sb_secret_abc");
    assert.ok(!("Authorization" in seen[1].headers));
    answer = new Response(JSON.stringify({ code: "23505", message: "Key (id)=(470001234567890) exists", details: "x" }), {
      status: 409,
    });
    await assert.rejects(restRpc("https://x.supabase.co", "eyJ", send)("f", {}), (error: unknown) => {
      return error instanceof DatabaseError && error.message === "database 409 23505";
    });
  });
});

describe("Logs", () => {
  it("enthalten keine Käufe, Token oder signierten Daten", () => {
    assert.ok(logged.length > 10, "es wurde geloggt");
    const text = logged.join("\n");
    for (const secret of ["470001234567890", "470001234567891", TOKEN, TOKEN.toLowerCase(), USER, "eyJ", "Bearer"]) {
      assert.ok(!text.includes(secret), `Log enthält ${secret.slice(0, 6)}…`);
    }
  });
});
