# Icarus

A desktop and web Flutter app where Valorant players and coaches draw strategies on maps. This branch adds accounts, a Convex backend and sync; production Convex holds real users' libraries.

Read first: [CONTEXT.md](CONTEXT.md) for domain words, [DESIGN.md](DESIGN.md) before UI, [docs/vision-model.md](docs/vision-model.md) before view cones, map walls or elevation, [docs/collaborative-editing.md](docs/collaborative-editing.md) before sync or merge logic, [docs/release_process.md](docs/release_process.md) before a release or deploy.

## The library

- A new stored field whose default reproduces old behavior needs only a test that reads a record written without it. Any other change to what past versions wrote needs a migration in `lib/migrations/`.
- Size is part of placement: a placed item saves the top-left of its box, and the box comes from its definition in `lib/const/`. Changing an ability's size, shape or anchor keeps the old box (`CircleAbility.storedSize`, `storedAgentAnchor`) and changes only what is drawn inside, proven by a render of an old placement landing on the same pixel. If the new drawing can't fit the old box, migrate.
- Keep removed fields' indices reserved in `lib/hive/hive_adapters.g.yaml` so persisted Hive indices are never reused.
- When a write path is uncertain, fail loudly without saving rather than save something wrong.
- A change to what a strategy contains changes `.ica` export and import in the same commit. Every file any shipped version exported must import.
- Library format, migrations and the sync protocol are one-way doors: staged rollout, and Dara looks first.

## Sync status is a promise

Never resolve a conflict silently, drop an op after retries without telling the user, or hide offline or uncertain state. Every op lands or the user is told on screen. When the true state is unknown, show uncertainty.

## Production Convex

- Never wipe a deployment users write to. The dev deployment holds only our data.
- Schema changes: widen so old and new rows both validate, backfill in self-rescheduling pages that record when they finish (`backfillAssetReferences` in `convex/maintenance.ts`), narrow only after the backfill is done everywhere.
- Merging `convex/` deploys to production, so a server change must keep working with the live web build and every desktop build we shipped. Gate new strictness behind something new clients opt into.

## Responsiveness

Edits hit the canvas immediately and the queue catches up behind them. The network is never in the interaction loop.

## Working rules

- Never edit `*.g.dart` or `convex/_generated/`. Regenerate with `fvm dart run build_runner build --delete-conflicting-outputs` or `npx convex dev`.
- Prove Convex changes with `npx tsc --noEmit && npm run test:convex`.
- Every PR description has a `ci:` line naming the lanes it can break (lanes are listed above the `changes` job in `.github/workflows/ci.yml`), or `ci: skip`.
- See changes in a running build: `tool/drive/README.md`.
- Test accounts live outside the repo, in `~/.agents/secrets/icarus/test-accounts.md` on Dara's Windows PC. Never copy a password into the repo, a PR or a report.
- A PR that turns a code path off deletes it, or links the issue that will. Remove a sealed union case when its last branch goes.
- Do not add bundled skills or generated agent guidance to the repo.
