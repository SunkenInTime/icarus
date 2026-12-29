// Sign-in for a throwaway local Convex deployment (backend.mjs): an issuer
// whose key lives only in the process that made it, a copy of this checkout's
// convex/ that trusts that issuer alone, and access tokens it accepts. The
// repository's convex/auth.config.ts, which production deploys, is never read
// or changed.

import { generateKeyPairSync, randomUUID, sign } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

export function makeIssuer(url) {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const jwk = { ...publicKey.export({ format: "jwk" }), kid: "local", alg: "ES256", use: "sig" };
  return { url, privateKey, jwks: JSON.stringify({ keys: [jwk] }) };
}

/// Copies [repoDir]'s convex/ into [workDir], trusting only [issuer].
export function makeProject({ repoDir, workDir, issuer }) {
  const projectConvex = path.join(workDir, "convex");
  fs.rmSync(projectConvex, { recursive: true, force: true });
  fs.cpSync(path.join(repoDir, "convex"), projectConvex, { recursive: true });
  fs.copyFileSync(path.join(repoDir, "package.json"), path.join(workDir, "package.json"));
  // What convex/ imports from outside itself: its packages, and the presence
  // pass it signs and verifies.
  for (const name of ["node_modules", "presence"]) {
    const link = path.join(workDir, name);
    if (!fs.existsSync(link)) fs.symlinkSync(path.join(repoDir, name), link, "junction");
  }
  const jwksUri = `data:text/plain;charset=utf-8;base64,${Buffer.from(issuer.jwks).toString("base64")}`;
  fs.writeFileSync(
    path.join(projectConvex, "auth.config.ts"),
    [
      "// Written by tool/convex_cost/lib/local_auth.mjs for one throwaway local deployment.",
      "export default {",
      "  providers: [",
      "    {",
      '      type: "customJwt",',
      '      applicationID: "authenticated",',
      `      issuer: ${JSON.stringify(issuer.url)},`,
      `      jwks: ${JSON.stringify(jwksUri)},`,
      '      algorithm: "ES256",',
      "    },",
      "  ],",
      "};",
      "",
    ].join("\n"),
  );
}

/// An access token with the claims a Supabase one carries. Each is distinct,
/// so a refresh returns a new one.
export function mintToken(issuer, { subject, email, lifetimeSeconds = 2 * 60 * 60 }) {
  const now = Math.floor(Date.now() / 1000);
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const header = encode({ alg: "ES256", typ: "JWT", kid: "local" });
  const payload = encode({
    iss: issuer.url,
    sub: subject,
    aud: "authenticated",
    role: "authenticated",
    email,
    iat: now,
    exp: now + lifetimeSeconds,
    jti: randomUUID(),
  });
  const signature = sign("sha256", Buffer.from(`${header}.${payload}`), {
    key: issuer.privateKey,
    dsaEncoding: "ieee-p1363",
  }).toString("base64url");
  return `${header}.${payload}.${signature}`;
}
