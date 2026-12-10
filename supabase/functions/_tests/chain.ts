// Nur für Tests: eine selbst erzeugte Zertifikatskette nach Apples Muster
// (Wurzel, Zwischenzertifikat mit OID 1.2.840.113635.100.6.2.1, Blatt mit
// 1.2.840.113635.100.6.11.1) und signierte JWS wie von Apple. Kein Schlüssel
// verlässt den Test, nichts geht an Apple.
// Läuft in Node und Deno; jsrsasign kommt als Abhängigkeit von Apples
// Bibliothek mit.
import { Buffer } from "node:buffer";

// deno-lint-ignore no-explicit-any
type Rs = any;

const APPLE_INTERMEDIATE_OID = "1.2.840.113635.100.6.2.1";
const APPLE_LEAF_OID = "1.2.840.113635.100.6.11.1";

function utc(date: Date): string {
  return date.toISOString().replace(/[-:T]/g, "").slice(2, 14) + "Z";
}

export interface Chain {
  /** Wurzel als DER, für AppleCheck. */
  rootDer: Uint8Array;
  /** Signiert einen Inhalt wie Apple (ES256, x5c mit drei Zertifikaten). */
  sign(payload: unknown): string;
  close(): Promise<void>;
}

export interface ChainOptions {
  intermediateOid?: boolean;
  leafOid?: boolean;
  /** Wie Apples echte Kette: Namen mit mehreren Teilen (C, O, OU, CN) und
   * Schlüssel P-384 mit SHA-384 für Wurzel und Zwischenzertifikat. */
  apple?: boolean;
}

export async function makeChain(rs: Rs, options: ChainOptions = {}): Promise<Chain> {
  const { KJUR, KEYUTIL, X509 } = rs;
  const apple = options.apple === true;
  const key = (curve = "secp256r1") => KEYUTIL.generateKeypair("EC", curve);
  const caCurve = apple ? "secp384r1" : "secp256r1";
  const caAlg = apple ? "SHA384withECDSA" : "SHA256withECDSA";
  const names = apple
    ? {
      root: "/C=US/O=Apple Inc./OU=Apple Certification Authority/CN=Apple Root CA - G3",
      intermediate: "/C=US/O=Apple Inc./OU=G6/CN=Apple Worldwide Developer Relations Certification Authority",
      leaf: "/C=US/O=Apple Inc./OU=Apple Worldwide Developer Relations/CN=Prod ECC Mac App Store and iTunes Store Receipt Signing",
    }
    : { root: "/CN=Test Root", intermediate: "/CN=Test Intermediate", leaf: "/CN=Test Leaf" };
  const now = Date.now();
  const certificate = (p: {
    subject: string;
    issuer: string;
    pub: unknown;
    cakey: unknown;
    ca?: boolean;
    serial: number;
    ext?: unknown[];
    alg?: string;
  }): string =>
    new KJUR.asn1.x509.Certificate({
      version: 3,
      serial: { int: p.serial },
      issuer: { str: p.issuer },
      subject: { str: p.subject },
      notbefore: utc(new Date(now - 30 * 864e5)),
      notafter: utc(new Date(now + 365 * 864e5)),
      sbjpubkey: p.pub,
      sigalg: p.alg ?? "SHA256withECDSA",
      cakey: p.cakey,
      ext: [{ extname: "basicConstraints", cA: !!p.ca, critical: true }, ...(p.ext ?? [])],
    }).getPEM();

  const root = key(caCurve), intermediate = key(caCurve), leaf = key();
  const rootPem = certificate({
    subject: names.root, issuer: names.root, pub: root.pubKeyObj, cakey: root.prvKeyObj, ca: true, serial: 1,
    alg: caAlg,
  });
  const intermediatePem = certificate({
    subject: names.intermediate, issuer: names.root, pub: intermediate.pubKeyObj, cakey: root.prvKeyObj,
    ca: true, serial: 2, alg: caAlg,
    ext: [
      ...(options.intermediateOid === false ? [] : [{ extname: APPLE_INTERMEDIATE_OID, extn: "0500" }]),
    ],
  });
  const leafPem = certificate({
    subject: names.leaf, issuer: names.intermediate, pub: leaf.pubKeyObj, cakey: intermediate.prvKeyObj,
    serial: 3, alg: caAlg,
    ext: options.leafOid === false ? [] : [{ extname: APPLE_LEAF_OID, extn: "0500" }],
  });

  const der = (pem: string) => Buffer.from(new X509(pem).hex, "hex");
  const x5c = [leafPem, intermediatePem, rootPem].map((pem) => der(pem).toString("base64"));
  return {
    rootDer: new Uint8Array(der(rootPem)),
    sign: (payload) =>
      KJUR.jws.JWS.sign("ES256", JSON.stringify({ alg: "ES256", x5c }), JSON.stringify(payload), leaf.prvKeyObj),
    close: () => Promise.resolve(),
  };
}
