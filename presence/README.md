# icarus-presence

Live presence for cloud strategies: who else has a strategy open and where
their cursor is. A Cloudflare Worker with one Durable Object per strategy
relays it in memory; nothing is stored. Convex issues short-lived room passes
signed with `PRESENCE_PASS_SECRET` (`convex/presence.ts`), and the Worker
verifies them (`src/pass.ts`). With no `PRESENCE_URL` on a deployment, the app
shows no presence.

## Environments

| Worker | URL | Paired Convex deployment |
|---|---|---|
| `icarus-presence-dev` (`--env dev`) | `https://icarus-presence-dev.shawnadedeji.workers.dev` | development, `majestic-eel-413` |
| `icarus-presence` (`--env production`) | `https://icarus-presence.shawnadedeji.workers.dev` | production, `basic-dove-69` |

## Setting or rotating the secret

Each pair shares one secret. Generate one, then set it on both sides:

```sh
npx wrangler secret put PRESENCE_PASS_SECRET --env dev   # from presence/
npx convex env set PRESENCE_PASS_SECRET <secret>          # CONVEX_DEPLOYMENT=dev:majestic-eel-413
npx convex env set PRESENCE_URL https://icarus-presence-dev.shawnadedeji.workers.dev
```

For production use `--env production`, `npx convex env set --prod`, and the
production URL. Rotating signs everyone out of presence until they rejoin,
about a minute; nothing else notices.

`Deploy Server` deploys `--env production` on every server push to `main`.
