// Nur für Tests: eine selbst erzeugte Zertifikatskette nach Apples Muster
// (Wurzel, Zwischenzertifikat mit OID 1.2.840.113635.100.6.2.1, Blatt mit
// 1.2.840.113635.100.6.11.1), signierte JWS wie von Apple und ein kleiner
// OCSP-Dienst. Kein Schlüssel verlässt den Test, nichts geht an Apple.
// Läuft in Node und Deno; jsrsasign kommt als Abhängigkeit von Apples
// Bibliothek mit.
import { createServer, type Server } from "node:http";
import { Buffer } from "node:buffer";

// deno-lint-ignore no-explicit-any
type Rs = any;

const APPLE_INTERMEDIATE_OID = "1.2.840.113635.100.6.2.1";
const APPLE_LEAF_OID = "1.2.840.113635.100.6.11.1";

function utc(date: Date): string {
  return date.toISOString().replace(/[-:T]/g, "").slice(2, 14) + "Z";
}
function generalized(date: Date): string {
  return "20" + utc(date);
}

export interface Chain {
  /** Wurzel als DER, für AppleCheck. */
  rootDer: Uint8Array;
  /** Signiert einen Inhalt wie Apple (ES256, x5c mit drei Zertifikaten). */
  sign(payload: unknown): string;
  /** OCSP-Antworten: "good", "revoked" oder "down" (Dienst antwortet 500). */
  ocsp: { status: "good" | "revoked" | "down" };
  close(): Promise<void>;
}

export interface ChainOptions {
  intermediateOid?: boolean;
  leafOid?: boolean;
  /** Mit Verweis auf den OCSP-Dienst (für Prüfungen mit OCSP). */
  ocsp?: boolean;
}

export async function makeChain(rs: Rs, options: ChainOptions = {}): Promise<Chain> {
  const { KJUR, KEYUTIL, X509 } = rs;
  const key = () => KEYUTIL.generateKeypair("EC", "secp256r1");
  const now = Date.now();
  const certificate = (p: {
    subject: string;
    issuer: string;
    pub: unknown;
    cakey: unknown;
    ca?: boolean;
    serial: number;
    ext?: unknown[];
  }): string =>
    new KJUR.asn1.x509.Certificate({
      version: 3,
      serial: { int: p.serial },
      issuer: { str: p.issuer },
      subject: { str: p.subject },
      notbefore: utc(new Date(now - 30 * 864e5)),
      notafter: utc(new Date(now + 365 * 864e5)),
      sbjpubkey: p.pub,
      sigalg: "SHA256withECDSA",
      cakey: p.cakey,
      ext: [{ extname: "basicConstraints", cA: !!p.ca, critical: true }, ...(p.ext ?? [])],
    }).getPEM();

  let server: Server | undefined;
  let port = 0;
  if (options.ocsp) {
    server = createServer();
    await new Promise<void>((done) => server!.listen(0, "127.0.0.1", done));
    port = (server.address() as { port: number }).port;
  }
  const aia = (path: string) =>
    options.ocsp ? [{ extname: "authorityInfoAccess", array: [{ ocsp: `http://127.0.0.1:${port}/${path}` }] }] : [];

  const root = key(), intermediate = key(), leaf = key(), ocspLeaf = key(), ocspIntermediate = key();
  const rootPem = certificate({
    subject: "/CN=Test Root", issuer: "/CN=Test Root", pub: root.pubKeyObj, cakey: root.prvKeyObj, ca: true, serial: 1,
  });
  const intermediatePem = certificate({
    subject: "/CN=Test Intermediate", issuer: "/CN=Test Root", pub: intermediate.pubKeyObj, cakey: root.prvKeyObj,
    ca: true, serial: 2,
    ext: [
      ...(options.intermediateOid === false ? [] : [{ extname: APPLE_INTERMEDIATE_OID, extn: "0500" }]),
      ...aia("intermediate"),
    ],
  });
  const leafPem = certificate({
    subject: "/CN=Test Leaf", issuer: "/CN=Test Intermediate", pub: leaf.pubKeyObj, cakey: intermediate.prvKeyObj,
    serial: 3,
    ext: [...(options.leafOid === false ? [] : [{ extname: APPLE_LEAF_OID, extn: "0500" }]), ...aia("leaf")],
  });

  const state: Chain["ocsp"] = { status: "good" };
  if (server) {
    const ocspUse = [{ extname: "extKeyUsage", array: [{ name: "ocspSigning" }] }];
    const ocspLeafPem = certificate({
      subject: "/CN=OCSP Leaf", issuer: "/CN=Test Intermediate", pub: ocspLeaf.pubKeyObj,
      cakey: intermediate.prvKeyObj, serial: 4, ext: ocspUse,
    });
    const ocspIntermediatePem = certificate({
      subject: "/CN=OCSP Intermediate", issuer: "/CN=Test Root", pub: ocspIntermediate.pubKeyObj,
      cakey: root.prvKeyObj, serial: 5, ext: ocspUse,
    });
    const answer = (issuerPem: string, certPem: string, signerPem: string, signerKey: unknown, name: string) => {
      const certid = new KJUR.asn1.ocsp.CertID().getParamByCerts(issuerPem, certPem, "sha256");
      const status = state.status === "revoked"
        ? { status: "revoked", time: generalized(new Date(Date.now() - 864e5)) }
        : { status: "good" };
      return Buffer.from(
        new KJUR.asn1.ocsp.OCSPResponse({
          resstatus: 0,
          restype: "ocspBasic",
          respid: { name: { str: name } },
          prodat: generalized(new Date()),
          array: [{
            certid,
            status,
            thisupdate: generalized(new Date(Date.now() - 60_000)),
            nextupdate: generalized(new Date(Date.now() + 864e5)),
          }],
          certs: [signerPem],
          sigalg: "SHA256withECDSA",
          reskey: signerKey,
        }).getEncodedHex(),
        "hex",
      );
    };
    server.on("request", (request, response) => {
      request.resume();
      request.on("end", () => {
        if (state.status === "down") {
          response.writeHead(500).end();
          return;
        }
        const body = request.url === "/leaf"
          ? answer(intermediatePem, leafPem, ocspLeafPem, ocspLeaf.prvKeyObj, "/CN=OCSP Leaf")
          : answer(rootPem, intermediatePem, ocspIntermediatePem, ocspIntermediate.prvKeyObj, "/CN=OCSP Intermediate");
        response.writeHead(200, { "Content-Type": "application/ocsp-response" }).end(body);
      });
    });
  }

  const der = (pem: string) => Buffer.from(new X509(pem).hex, "hex");
  const x5c = [leafPem, intermediatePem, rootPem].map((pem) => der(pem).toString("base64"));
  return {
    rootDer: new Uint8Array(der(rootPem)),
    sign: (payload) =>
      KJUR.jws.JWS.sign("ES256", JSON.stringify({ alg: "ES256", x5c }), JSON.stringify(payload), leaf.prvKeyObj),
    ocsp: state,
    close: () =>
      new Promise<void>((done) => {
        if (!server) return done();
        server.closeAllConnections?.();
        server.close(() => done());
      }),
  };
}
