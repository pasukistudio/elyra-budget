// Called by the app right before it deletes an account that uses "Sign in
// with Apple". Setup: supabase/design/apple-widerruf.md.
import { revoke } from "./apple.ts";

const allowedClients = ["de.pasukistudio.elyrabudget", "de.pasukistudio.elyrabudget.dev"];

const reply = (status: number, message: string) =>
  new Response(JSON.stringify({ message }), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return reply(405, "POST only");

  // Ask the auth server who is calling instead of trusting the token as sent.
  const response = await fetch(`${Deno.env.get("SUPABASE_URL")}/auth/v1/user`, {
    headers: {
      Authorization: request.headers.get("Authorization") ?? "",
      // The app's own publishable key, as it sent it.
      apikey: request.headers.get("apikey") ?? Deno.env.get("SUPABASE_ANON_KEY") ?? "",
    },
  });
  if (!response.ok) return reply(401, "account required");
  const user = await response.json();
  const appleUser = user.identities?.find((identity: { provider: string }) => identity.provider === "apple")
    ?.identity_data?.sub;
  if (!appleUser) return reply(400, "no Apple sign-in on this account");

  const { code, client_id: clientID } = await request.json().catch(() => ({}));
  if (typeof code !== "string" || !allowedClients.includes(clientID)) return reply(400, "bad request");

  // The store app and the test app have their own primary App ID at Apple and
  // so their own key.
  const suffix = clientID === "de.pasukistudio.elyrabudget" ? "_STORE" : "";
  const key = {
    teamID: Deno.env.get("APPLE_TEAM_ID") ?? "",
    keyID: Deno.env.get(`APPLE_KEY_ID${suffix}`) ?? "",
    privateKey: Deno.env.get(`APPLE_PRIVATE_KEY${suffix}`) ?? "",
  };
  if (!key.teamID || !key.keyID || !key.privateKey) return reply(500, "Apple key is not set up");

  try {
    await revoke(key, clientID, code, appleUser);
  } catch (error) {
    // Never log the code or the tokens.
    console.error(String(error));
    return reply(502, "Apple did not accept the request");
  }
  return reply(200, "revoked");
});
