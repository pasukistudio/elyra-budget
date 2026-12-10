// Prüft die Signatur eines von Apple signierten JWS (Transaktion, Verlängerungs-
// info, Meldung) samt Zertifikatskette bis zu Apples Wurzel.
//
// Warum nicht die Prüfung der Bibliothek: Sie benutzt node:crypto
// X509Certificate (raw, verify, infoAccess, toString). Im Deno des
// Supabase-Servers sind mehrere davon nicht umgesetzt ("Not implemented"); jede
// echte Apple-Signatur scheiterte deshalb mit "verification failed (1)". Hier
// wird nur WebCrypto (crypto.subtle) und ein kleiner DER-Leser benutzt, das
// läuft in Deno und Node gleich. Die Bibliothek decodiert und prüft weiterhin
// Inhalt (App, Umgebung, Felder); nur verifyJWT wird ersetzt.
//
// Geprüft wie bei Apple vorgesehen: Blatt <- Zwischenzertifikat <- Wurzel
// (fest eingebaut), Apples Kennungen (OID) in Blatt und Zwischenzertifikat,
// Zwischenzertifikat ist CA, Gültigkeit zum Prüfzeitpunkt, ES256-Signatur des
// JWS mit dem Schlüssel des Blattzertifikats. Keine Sperrlisten (OCSP).

/** Status wie in VerificationStatus der Bibliothek. */
const STATUS = {
  FAILURE_OF_VERIFICATION: 1,
  INVALID_CHAIN_LENGTH: 5,
  INVALID_CERTIFICATE: 6,
  FAILURE: 7,
} as const;

/** Prüffehler mit festem, inhaltsfreiem Grund (kommt ins Log). */
export class ChainError extends Error {
  readonly status: number;
  readonly detail: string;
  constructor(status: number, detail: string) {
    super(detail);
    this.status = status;
    this.detail = detail;
  }
}

const APPLE_INTERMEDIATE_OID = "1.2.840.113635.100.6.2.1";
const APPLE_LEAF_OID = "1.2.840.113635.100.6.11.1";
/** Wie die Bibliothek: eine Minute Abweichung bei Gültigkeitszeiten. */
const MAX_SKEW = 60_000;

// --- DER ---------------------------------------------------------------

interface Node {
  tag: number;
  /** Anfang des Elements (Kennbyte) und Ende, Inhalt ab `body`. */
  start: number;
  body: number;
  end: number;
}

function read(bytes: Uint8Array, at: number): Node {
  if (at + 2 > bytes.length) throw new ChainError(STATUS.INVALID_CERTIFICATE, "der: truncated");
  const tag = bytes[at];
  let length = bytes[at + 1];
  let body = at + 2;
  if (length & 0x80) {
    const count = length & 0x7f;
    if (count === 0 || count > 3 || body + count > bytes.length) {
      throw new ChainError(STATUS.INVALID_CERTIFICATE, "der: bad length");
    }
    length = 0;
    for (let i = 0; i < count; i++) length = length * 256 + bytes[body + i];
    body += count;
  }
  const end = body + length;
  if (end > bytes.length) throw new ChainError(STATUS.INVALID_CERTIFICATE, "der: overrun");
  return { tag, start: at, body, end };
}

function children(bytes: Uint8Array, node: Node): Node[] {
  const result: Node[] = [];
  let at = node.body;
  while (at < node.end) {
    const child = read(bytes, at);
    if (child.end > node.end) throw new ChainError(STATUS.INVALID_CERTIFICATE, "der: child exceeds parent");
    result.push(child);
    at = child.end;
  }
  return result;
}

function expect(node: Node | undefined, tag: number, what: string): Node {
  if (!node || node.tag !== tag) throw new ChainError(STATUS.INVALID_CERTIFICATE, `der: expected ${what}`);
  return node;
}

function oid(bytes: Uint8Array, node: Node): string {
  expect(node, 0x06, "oid");
  const parts: number[] = [];
  let value = 0;
  for (let i = node.body; i < node.end; i++) {
    value = value * 128 + (bytes[i] & 0x7f);
    if (!(bytes[i] & 0x80)) {
      parts.push(value);
      value = 0;
    }
  }
  const first = parts.shift() ?? 0;
  const head = first < 80 ? [Math.floor(first / 40), first % 40] : [2, first - 80];
  return [...head, ...parts].join(".");
}

function time(bytes: Uint8Array, node: Node): number {
  const text = new TextDecoder().decode(bytes.subarray(node.body, node.end));
  const short = node.tag === 0x17;
  if (!short && node.tag !== 0x18) throw new ChainError(STATUS.INVALID_CERTIFICATE, "der: bad time");
  const m = text.match(short ? /^(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)Z$/ : /^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)Z$/);
  if (!m) throw new ChainError(STATUS.INVALID_CERTIFICATE, "der: bad time");
  const year = short ? Number(m[1]) + (Number(m[1]) < 50 ? 2000 : 1900) : Number(m[1]);
  return Date.UTC(year, Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5]), Number(m[6]));
}

// --- Zertifikat --------------------------------------------------------

interface Certificate {
  tbs: Uint8Array;
  signatureAlgorithm: string;
  /** DER-Signatur (SEQUENCE r, s) */
  signature: Uint8Array;
  issuer: Uint8Array;
  subject: Uint8Array;
  notBefore: number;
  notAfter: number;
  spki: Uint8Array;
  curve: string;
  isCa: boolean;
  extensions: Set<string>;
}

const P256 = "1.2.840.10045.3.1.7";
const CURVES: Record<string, { name: "P-256" | "P-384" | "P-521"; size: number }> = {
  [P256]: { name: "P-256", size: 32 },
  "1.3.132.0.34": { name: "P-384", size: 48 },
  "1.3.132.0.35": { name: "P-521", size: 66 },
};
const SIGNATURE_HASH: Record<string, "SHA-256" | "SHA-384" | "SHA-512"> = {
  "1.2.840.10045.4.3.2": "SHA-256",
  "1.2.840.10045.4.3.3": "SHA-384",
  "1.2.840.10045.4.3.4": "SHA-512",
};

function parseCertificate(der: Uint8Array): Certificate {
  const cert = expect(read(der, 0), 0x30, "certificate");
  if (cert.end !== der.length) throw new ChainError(STATUS.INVALID_CERTIFICATE, "der: trailing data");
  const parts = children(der, cert);
  if (parts.length !== 3) throw new ChainError(STATUS.INVALID_CERTIFICATE, "der: certificate needs 3 parts");
  const [tbsNode, algNode, sigNode] = parts;
  expect(tbsNode, 0x30, "tbs");
  const tbs = children(der, tbsNode);
  let i = 0;
  if (tbs[i]?.tag === 0xa0) i++; // Version
  i++; // Seriennummer
  i++; // Signaturverfahren (steht auch außen)
  const issuer = expect(tbs[i++], 0x30, "issuer");
  const validity = expect(tbs[i++], 0x30, "validity");
  const subject = expect(tbs[i++], 0x30, "subject");
  const spki = expect(tbs[i++], 0x30, "spki");
  const [notBefore, notAfter] = children(der, validity);

  const algorithm = children(der, expect(algNode, 0x30, "alg"));
  const signatureAlgorithm = oid(der, algorithm[0]);
  const bits = expect(sigNode, 0x03, "signature");

  const keyInfo = children(der, spki);
  const keyAlgorithm = children(der, expect(keyInfo[0], 0x30, "key alg"));
  if (oid(der, keyAlgorithm[0]) !== "1.2.840.10045.2.1") {
    throw new ChainError(STATUS.INVALID_CERTIFICATE, "key is not EC");
  }
  const curve = oid(der, keyAlgorithm[1]);

  const extensions = new Set<string>();
  let isCa = false;
  for (; i < tbs.length; i++) {
    if (tbs[i].tag !== 0xa3) continue;
    const list = children(der, expect(children(der, tbs[i])[0], 0x30, "extensions"));
    for (const extension of list) {
      const parts = children(der, extension);
      const id = oid(der, parts[0]);
      extensions.add(id);
      if (id === "2.5.29.19") {
        // basicConstraints: SEQUENCE { BOOLEAN cA OPTIONAL, ... } in OCTET STRING
        const value = expect(parts[parts.length - 1], 0x04, "extension value");
        const inner = expect(read(der, value.body), 0x30, "basic constraints");
        const first = children(der, inner)[0];
        isCa = first?.tag === 0x01 && der[first.body] !== 0;
      }
    }
  }

  return {
    tbs: der.subarray(tbsNode.start, tbsNode.end),
    signatureAlgorithm,
    signature: der.subarray(bits.body + 1, bits.end),
    issuer: der.subarray(issuer.start, issuer.end),
    subject: der.subarray(subject.start, subject.end),
    notBefore: time(der, notBefore),
    notAfter: time(der, notAfter),
    spki: der.subarray(spki.start, spki.end),
    curve,
    isCa,
    extensions,
  };
}

/** ECDSA-Signatur aus DER (SEQUENCE r, s) in die Form r||s von WebCrypto. */
function rawSignature(der: Uint8Array, size: number): Uint8Array<ArrayBuffer> {
  const sequence = expect(read(der, 0), 0x30, "signature");
  const [r, s] = children(der, sequence);
  const out = new Uint8Array(size * 2);
  for (const [index, part] of [r, s].entries()) {
    expect(part, 0x02, "integer");
    let value = der.subarray(part.body, part.end);
    while (value.length > 0 && value[0] === 0) value = value.subarray(1);
    if (value.length > size) throw new ChainError(STATUS.INVALID_CERTIFICATE, "signature too long");
    out.set(value, index * size + (size - value.length));
  }
  return out;
}

function equal(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
  return true;
}

/** Kopie mit eigenem ArrayBuffer (WebCrypto verlangt das im Typ). */
const own = (bytes: Uint8Array): Uint8Array<ArrayBuffer> => new Uint8Array(bytes);

async function importKey(spki: Uint8Array, curve: string): Promise<CryptoKey> {
  const known = CURVES[curve];
  if (!known) throw new ChainError(STATUS.INVALID_CERTIFICATE, "unknown curve");
  return await crypto.subtle.importKey("spki", own(spki), { name: "ECDSA", namedCurve: known.name }, false, ["verify"]);
}

/** Hat `child` die Signatur von `issuer`? */
async function signedBy(child: Certificate, issuer: Certificate): Promise<boolean> {
  const hash = SIGNATURE_HASH[child.signatureAlgorithm];
  const curve = CURVES[issuer.curve];
  if (!hash || !curve) throw new ChainError(STATUS.INVALID_CERTIFICATE, "unsupported signature");
  const key = await importKey(issuer.spki, issuer.curve);
  return await crypto.subtle.verify(
    { name: "ECDSA", hash },
    key,
    rawSignature(child.signature, curve.size),
    own(child.tbs),
  );
}

function checkDates(cert: Certificate, at: Date, which: string): void {
  if (!Number.isFinite(at.getTime())) throw new ChainError(STATUS.INVALID_CERTIFICATE, "check date is invalid");
  if (cert.notBefore > at.getTime() + MAX_SKEW || cert.notAfter < at.getTime() - MAX_SKEW) {
    throw new ChainError(STATUS.INVALID_CERTIFICATE, `${which} certificate not valid at check date`);
  }
}

// --- Base64 / JWS ------------------------------------------------------

function fromBase64(text: string): Uint8Array {
  const normal = text.replace(/-/g, "+").replace(/_/g, "/");
  const padded = normal + "=".repeat((4 - (normal.length % 4)) % 4);
  return Uint8Array.from(atob(padded), (c) => c.charCodeAt(0));
}

/** Prüft die Kette (x5c: Blatt, Zwischen, Wurzel) gegen die festen Wurzeln;
 * gibt den Schlüssel des Blattzertifikats zurück. */
export async function verifyChain(x5c: unknown, roots: Uint8Array[], at: Date): Promise<{ spki: Uint8Array; curve: string }> {
  if (!Array.isArray(x5c) || x5c.length !== 3 || x5c.some((c) => typeof c !== "string")) {
    throw new ChainError(STATUS.INVALID_CHAIN_LENGTH, "x5c is not 3 certificates");
  }
  let leaf: Certificate, intermediate: Certificate;
  try {
    leaf = parseCertificate(fromBase64(x5c[0]));
    intermediate = parseCertificate(fromBase64(x5c[1]));
  } catch (error) {
    if (error instanceof ChainError) throw error;
    throw new ChainError(STATUS.INVALID_CERTIFICATE, "certificate not readable");
  }

  // Das dritte Zertifikat der Kette wird nicht benutzt: Wurzel ist nur eine
  // der fest eingebauten.
  let root: Certificate | undefined;
  for (const candidate of roots) {
    const parsed = parseCertificate(candidate);
    if (equal(intermediate.issuer, parsed.subject) && (await signedBy(intermediate, parsed))) root = parsed;
  }
  if (!root) throw new ChainError(STATUS.FAILURE_OF_VERIFICATION, "intermediate not issued by trusted root");
  if (!equal(leaf.issuer, intermediate.subject) || !(await signedBy(leaf, intermediate))) {
    throw new ChainError(STATUS.FAILURE_OF_VERIFICATION, "leaf not issued by intermediate");
  }
  if (!intermediate.isCa) throw new ChainError(STATUS.FAILURE_OF_VERIFICATION, "intermediate is not a CA");
  if (!leaf.extensions.has(APPLE_LEAF_OID)) throw new ChainError(STATUS.FAILURE_OF_VERIFICATION, "leaf lacks Apple OID");
  if (!intermediate.extensions.has(APPLE_INTERMEDIATE_OID)) {
    throw new ChainError(STATUS.FAILURE_OF_VERIFICATION, "intermediate lacks Apple OID");
  }
  checkDates(leaf, at, "leaf");
  checkDates(intermediate, at, "intermediate");
  checkDates(root, at, "root");
  return { spki: leaf.spki, curve: leaf.curve };
}

/** Wie die Bibliothek verifyJWT: JWS lesen, Inhalt prüfen lassen (validator),
 * Kette und Signatur prüfen, Inhalt zurückgeben. */
export async function verifyAppleJws(
  jws: string,
  validator: { validate(value: unknown): boolean },
  signedDate: (payload: Record<string, unknown>) => Date,
  roots: Uint8Array[],
  online: boolean,
): Promise<Record<string, unknown>> {
  const parts = jws.split(".");
  if (parts.length !== 3) throw new ChainError(STATUS.FAILURE_OF_VERIFICATION, "not a JWS");
  let header: { alg?: unknown; x5c?: unknown };
  let payload: Record<string, unknown>;
  try {
    header = JSON.parse(new TextDecoder().decode(fromBase64(parts[0])));
    payload = JSON.parse(new TextDecoder().decode(fromBase64(parts[1])));
  } catch {
    throw new ChainError(STATUS.FAILURE_OF_VERIFICATION, "JWS not readable");
  }
  if (typeof payload !== "object" || payload === null || !validator.validate(payload)) {
    throw new ChainError(STATUS.FAILURE, "payload has wrong form");
  }
  if (header.alg !== "ES256") throw new ChainError(STATUS.FAILURE_OF_VERIFICATION, "alg is not ES256");

  const at = online ? new Date() : signedDate(payload);
  const leaf = await verifyChain(header.x5c, roots, at);
  // ES256 heißt P-256; das Blattzertifikat darf keine andere Kurve haben.
  if (leaf.curve !== P256) throw new ChainError(STATUS.FAILURE_OF_VERIFICATION, "leaf key is not P-256");
  const key = await importKey(leaf.spki, leaf.curve);
  const signature = own(fromBase64(parts[2]));
  const ok = signature.length === 64 &&
    await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      key,
      signature,
      new TextEncoder().encode(`${parts[0]}.${parts[1]}`),
    );
  if (!ok) throw new ChainError(STATUS.FAILURE_OF_VERIFICATION, "signature does not match");
  return payload;
}
