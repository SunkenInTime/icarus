# Cloudflare R2 media storage

Convex owns image ownership, access, references, cleanup and URLs. R2 holds
only the bytes. Rows store the object key; the public URL is built from
`R2_PUBLIC_BASE_URL` when read, so moving buckets needs no row changes.

## Buckets

- `icarus-media`: production only, public at `media.icarus-strats.xyz` and
  `media.icarusstrats.com`.
- `icarus-media-dev`: the dev deployment and every preview
  (`tool/drive/preview.ps1` copies dev's variables), public at
  `media-dev.icarus-strats.xyz`. Its S3 token (`icarus-media-dev-objects`)
  reaches only this bucket, so a test upload can't land in production.

## Convex environment

Required: `R2_ACCOUNT_ID`, `R2_BUCKET`, `R2_ACCESS_KEY_ID`,
`R2_SECRET_ACCESS_KEY`, `R2_PUBLIC_BASE_URL` (an enabled public custom domain).
Optional: `R2_S3_ENDPOINT`, `R2_UPLOAD_URL_EXPIRES_SECONDS` (900),
`R2_MAX_IMAGE_BYTES` (15 MiB). Without the required ones, new uploads fail
with an error naming what is missing. Check with `npx convex env list --prod`.

## CORS

Every bucket needs this rule, or browser uploads fail their preflight and stay
unsynced. Desktop ignores CORS. In the dashboard: R2 > bucket > Settings >
CORS Policy:

```json
[
  {
    "AllowedOrigins": [
      "https://app.icarusstrats.com",
      "https://beta.icarusstrats.com",
      "https://icarus-web-a50.pages.dev",
      "http://localhost:8765",
      "http://127.0.0.1:8765"
    ],
    "AllowedMethods": ["PUT", "GET", "HEAD"],
    "AllowedHeaders": ["Content-Type"],
    "ExposeHeaders": ["ETag"],
    "MaxAgeSeconds": 3600
  }
]
```

Or `npx wrangler r2 bucket cors set <bucket> --file <rules.json>`, which wants
its own shape:

```json
{"rules":[{"allowed":{"origins":["https://app.icarusstrats.com","https://beta.icarusstrats.com","https://icarus-web-a50.pages.dev","http://localhost:8765","http://127.0.0.1:8765"],"methods":["PUT","GET","HEAD"],"headers":["Content-Type"]},"exposeHeaders":["ETag"],"maxAgeSeconds":3600}]}
```

R2 rejects a port wildcard such as `http://localhost:*`, so local web builds
upload images only on port 8765: `flutter run -d chrome --web-port 8765`, or
serve `build/web` on 8765.

## Known limits

- Revoking strategy access stops Convex returning URLs, but a public URL
  someone already copied stays reachable until the object is deleted, and a
  deleted object can stay in Cloudflare's cache until it expires unless purged.
- If `images:completeUpload` keeps failing after the PUT, the image stays
  pending. After 24 h the stale-upload sweep can reclaim it while the client
  still retries, and the image then reads as unavailable.
- A duplicate made after a placeholder was swept copies no image, and never
  gets it if the source's upload lands later.
