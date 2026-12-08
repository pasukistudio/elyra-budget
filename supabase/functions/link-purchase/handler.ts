// link-purchase: Die App schickt nach Kauf, Wiederherstellen, Anmeldung und
// beim Start die signierten Transaktionen ihrer aktuellen Käufe
// (Transaction.currentEntitlements, jwsRepresentation). Jeder gültige
// Pro-Kauf wird mit dem anfragenden Konto verknüpft; der letzte gewinnt
// (Entscheidung 5). Entwurf: supabase/design/pro-pruefung.md.
//
// Anfrage:  POST {"transactions": ["eyJ…", …]} mit dem Token des Kontos
// Antwort:  200 {"results": ["linked" | "updated" | "unchanged" | "stale" |
//                "conflict" | "ignored" | "invalid", …]} in derselben Reihenfolge
//           401 ohne gültige Anmeldung, 400 bei falscher Form, 413 zu groß,
//           503 wenn Apple oder der Auth-Server gerade nicht erreichbar ist,
//           500 wenn die Datenbank nicht schreibt. Die App wiederholt beim
//           nächsten Start; jeder Aufruf ist wiederholbar.
// Keine Deno-APIs hier (Tests mit Node); index.ts verbindet mit Supabase.
import {
  type AppleCheck,
  DatabaseError,
  MAX_JWS_LENGTH,
  purchaseArgs,
  readBody,
  Rejected,
  reply,
  type Rpc,
} from "../_shared/apple-store.ts";

/** Mehr aktuelle Pro-Käufe als drei (Monat, Jahr, Lifetime) hat niemand;
 * etwas Luft für Fehler der App. */
export const MAX_TRANSACTIONS = 10;
export const MAX_BODY = MAX_TRANSACTIONS * (MAX_JWS_LENGTH + 8) + 64;

export type Caller =
  | { user: string }
  | { status: 401 | 403 | 503 };

export interface LinkDeps {
  check: AppleCheck;
  rpc: Rpc;
  /** Fragt den Auth-Server, wem das Token der Anfrage gehört. */
  caller: (request: Request) => Promise<Caller>;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** Wer fragt? Wie revoke-apple: beim Auth-Server nachfragen, statt dem Token
 * zu glauben. */
export function authServerCaller(url: string, publishableKey: string, send: typeof fetch = fetch) {
  return async (request: Request): Promise<Caller> => {
    const authorization = request.headers.get("Authorization") ?? "";
    if (!authorization.startsWith("Bearer ") || authorization.length > 4096) return { status: 401 };
    let response: Response;
    try {
      response = await send(`${url}/auth/v1/user`, {
        headers: {
          Authorization: authorization,
          // Der Schlüssel der App, wie sie ihn geschickt hat.
          apikey: (request.headers.get("apikey") ?? "").slice(0, 512) || publishableKey,
        },
      });
    } catch {
      return { status: 503 };
    }
    if (response.status === 401 || response.status === 403) return { status: 401 };
    if (!response.ok) return { status: 503 };
    const user = await response.json().catch(() => null);
    if (typeof user?.id !== "string" || !UUID.test(user.id)) return { status: 401 };
    // Anonyme Konten sind im Projekt aus; falls doch, dürfen sie nichts
    // verknüpfen.
    if (user.is_anonymous === true) return { status: 403 };
    return { user: user.id };
  };
}

export async function handleLink(request: Request, deps: LinkDeps): Promise<Response> {
  if (request.method !== "POST") return reply(405, { message: "POST only" });

  const who = await deps.caller(request);
  if ("status" in who) {
    return reply(who.status, { message: who.status === 503 ? "try again later" : "account required" });
  }

  let list: unknown;
  try {
    list = JSON.parse(await readBody(request, MAX_BODY))?.transactions;
  } catch (error) {
    if (error instanceof Rejected) return reply(error.status, { message: error.reason });
    return reply(400, { message: "bad request" });
  }
  if (!Array.isArray(list) || list.length === 0 || list.length > MAX_TRANSACTIONS) {
    return reply(400, { message: "bad request" });
  }

  const results: string[] = [];
  let retry = false;
  for (const jws of list) {
    let purchase;
    try {
      ({ purchase } = await deps.check.transaction(jws));
    } catch (error) {
      if (error instanceof Rejected && error.status === 503) {
        retry = true;
        results.push("retry");
      } else {
        // Grund ohne Inhalt des Kaufs.
        console.error(`link-purchase: ${error instanceof Rejected ? error.reason : "verification failed"}`);
        results.push("invalid");
      }
      continue;
    }
    if (!purchase) {
      results.push("ignored");
      continue;
    }
    try {
      const outcome = await deps.rpc("pro_link_purchase", {
        p_user: who.user,
        ...purchaseArgs(purchase),
        p_signed_at: purchase.signedAt,
      });
      results.push(typeof outcome === "string" ? outcome : "unknown");
    } catch (error) {
      console.error(`link-purchase: ${error instanceof DatabaseError ? error.message : "database unreachable"}`);
      return reply(500, { message: "could not save" });
    }
  }
  console.log(`link-purchase: ${results.join(",")}`);
  return reply(retry ? 503 : 200, { results });
}
