# Icarus

A desktop and web Flutter app where Valorant players and coaches draw strategies on maps. This branch adds accounts, a Convex backend and sync; production Convex holds real users' libraries.

Read first: [CONTEXT.md](CONTEXT.md) for domain words, [DESIGN.md](DESIGN.md) before UI, [docs/vision-model.md](docs/vision-model.md) before view cones, map walls or elevation, [docs/collaborative-editing.md](docs/collaborative-editing.md) before sync or merge logic, [docs/release_process.md](docs/release_process.md) before a release or deploy.

## The library

- A new stored field whose default reproduces old behavior needs only a test that reads a record written without it. Any other change to what past versions wrote needs a migration in `lib/migrations/`.
- Size is part of placement: a placed item saves the top-left of its box, and the box comes from its definition in `lib/const/`. Changing an ability's size, shape or anchor keeps the old box (`CircleAbility.storedSize`, `storedAgentAnchor`) and changes only what is drawn inside, proven by a render of an old placement landing on the same pixel. If the new drawing can't fit the old box, migrate.
- Keep removed fields' indices reserved in `lib/hive/hive_adapters.g.yaml` so persisted Hive indices are never reused.
- When a write path is uncertain, fail loudly without saving rather than save something wrong.
- A change to what a strategy contains changes `.ica` export and import in the same commit. Every file any shipped version exported must import.
- Library format, migrations and the sync protocol are one-way doors: staged rollout, and Dara looks first. Staged means in the code: there are no prereleases.

## Sync status is a promise

Never resolve a conflict silently, drop an op after retries without telling the user, or hide offline or uncertain state. Every op lands or the user is told on screen. When the true state is unknown, show uncertainty.

## Production Convex

- Never wipe a deployment users write to. The dev deployment holds only our data.
- Schema changes: widen so old and new rows both validate, backfill in self-rescheduling pages that record when they finish (`backfillAssetReferences` in `convex/maintenance.ts`), narrow only after the backfill is done everywhere.
- Merging `convex/` deploys to production, so a server change must keep working with the live web build and every desktop build we shipped. Gate new strictness behind something new clients opt into.

## Responsiveness

Edits hit the canvas immediately and the queue catches up behind them. The network is never in the interaction loop.

## Tests

Waiting on tests is Dara's time. The suite already has thousands.

- Default to no new test. One earns its place by going red without the change and catching something a player would notice, such as lost work, a misplaced item or a broken control. Otherwise write `Tests kept: none` in the PR.
- Locally, run only the affected test file, or one case with `--plain-name`. Leave the full Flutter suite and the long random sweeps to CI, which runs them in parallel. For Convex changes, run `npx tsc --noEmit && npm run test:convex`, about 30 seconds.
- Prove a change once, then push. That is a test going from red to green, or one look in the running build for what a test can't see. The script for that look is throwaway: leave it out of the PR.
- Test tools (`tool/drive`, helpers under `test/`) get tests only for the guards that keep them off production and keep passwords out of output. Check anything else in a tool by using it.

## Working rules

- Before every push, run `node tool/repo_policy.mjs check` (about 3 seconds, nothing to install). CI runs the same command on your branch merged with main, so merge `origin/main` first if you are behind.
- Never edit `*.g.dart` or `convex/_generated/`. Regenerate with `fvm dart run build_runner build --delete-conflicting-outputs` or `npx convex dev`.
- See changes in a running build, signed in: `tool/drive/app up` on Linux keeps it open while you work, and `replay` is the final proof. `tool/drive/README.md` has a worked example, other machines and two-player runs.
- Test accounts live outside the repo, in `~/.agents/secrets/icarus/test-accounts.md` on Dara's Windows PC. Never copy a password into the repo, a PR or a report.
- A PR that turns a code path off deletes it, or links the issue that will. Remove a sealed union case when its last branch goes.
- Do not add bundled skills or generated agent guidance to the repo.
