// Verknüpft Pro-Käufe aus der App mit dem angemeldeten Konto. Ablauf und
// Antworten: handler.ts. Einrichtung: supabase/design/pro-pruefung-einrichtung.md.
// Verify JWT aus wie bei revoke-apple; die Funktion fragt selbst beim
// Auth-Server nach.
import * as apple from "npm:@apple/app-store-server-library@3.1.0";
import { AppleCheck, type AppleLibrary, restRpc } from "../_shared/apple-store.ts";
import { authServerCaller, handleLink } from "./handler.ts";

const url = Deno.env.get("SUPABASE_URL") ?? "";
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

// Ohne Sperrlisten-Abfrage (OCSP): Die App schickt Käufe, die sie auf dem
// Gerät gespeichert hat; deren Signatur kann älter sein als die Laufzeit von
// Apples Signierzertifikat. Geprüft wird die Kette deshalb zum Zeitpunkt der
// Signatur. Apples Meldungen (apple-notifications) prüfen mit OCSP.
const check = new AppleCheck(apple as unknown as AppleLibrary, false);
const deps = {
  check,
  rpc: restRpc(url, serviceKey),
  caller: authServerCaller(url, Deno.env.get("SUPABASE_ANON_KEY") ?? ""),
};

Deno.serve(async (request: Request) => {
  if (!url || !serviceKey) {
    console.error("link-purchase: SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY missing");
    return new Response(JSON.stringify({ message: "not set up" }), { status: 500 });
  }
  return await handleLink(request, deps);
});
