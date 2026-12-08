// Nimmt Apples App Store Server Notifications V2 an. Ablauf und Antworten:
// handler.ts. Einrichtung: supabase/design/pro-pruefung-einrichtung.md.
// Verify JWT AUS: Apple schickt kein Token, echt ist eine Meldung allein durch
// Apples Signatur.
import * as apple from "npm:@apple/app-store-server-library@3.1.0";
import { AppleCheck, type AppleLibrary, restRpc } from "../_shared/apple-store.ts";
import { handleNotification } from "./handler.ts";

const url = Deno.env.get("SUPABASE_URL") ?? "";
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

// Mit Sperrlisten-Abfrage (OCSP) bei Apple: Meldungen sind frisch signiert.
// Notschalter, falls die Abfrage dauerhaft scheitert (Apple wiederholt sonst
// nur einige Tage): Secret APPLE_OCSP=off, danach ohne Neuveröffentlichung
// wirksam, sobald die Funktion neu startet.
const online = Deno.env.get("APPLE_OCSP") !== "off";
const deps = {
  check: new AppleCheck(apple as unknown as AppleLibrary, online),
  rpc: restRpc(url, serviceKey),
};

Deno.serve(async (request: Request) => {
  if (!url || !serviceKey) {
    console.error("apple-notifications: SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY missing");
    return new Response(JSON.stringify({ message: "not set up" }), { status: 500 });
  }
  return await handleNotification(request, deps);
});
