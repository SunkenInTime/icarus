# Releasing Icarus

Two Windows desktop channels, kept separate: the direct installer (updates
in-app through `desktop_updater`) and the Microsoft Store. A stable direct
release also ships the web beta and the Linux AppImage. Run only the workflow
for the channel you mean to publish.

There is no prerelease, so never suggest one as a safety step. A finished
change ships in the next stable release. The prerelease channel existed only to
test the updater while it was new, and it is gone. Every `Release Desktop` run
installs 5.2.1, upgrades it with the new installer, rolls back, and checks the
Strategy library at each step. Nothing is published if that fails. The starting
build is pinned in `scripts/test_online_beta_windows_upgrade.ps1`: it is not the
newest public one, and the in-app updater is not what does the upgrade.

## Before any release

- Stable desktop and every Store build run from `main`. The scripts refuse a
  version bump or build on any other branch.
- The release metadata file is named for the full version: `version: 3.2.5+44`
  in `pubspec.yaml` means `release/metadata/3.2.5+44.json`. Write the
  player-facing notes there. Never leave a `template.json` in that folder: the
  manifest generator treats every JSON file there as a real release.
- Never reuse a build number that was ever public. If publication fails after
  an updater went live, bump the build number before rebuilding.

## Cloud build configuration

Debug runs default to the development deployment (`majestic-eel-413`). A
release-mode build with no `ICARUS_CLOUD_ENVIRONMENT` stops at startup, so a
new release entry point must choose `development` or `production`.

Production builds read two repository variables,
`ICARUS_PRODUCTION_CONVEX_DEPLOYMENT_URL` (`https://basic-dove-69.convex.cloud`)
and `ICARUS_PRODUCTION_CONVEX_CLIENT_ID` (`prod:basic-dove-69`). These are
public build inputs, not deploy keys. Use the canonical `.convex.cloud` URL:
the validator refuses custom domains, and `.convex.site` is the HTTP Actions
URL. Never put a deploy key in a Dart define or repository variable.

Stable desktop, Store, web and server workflows all enter the GitHub
`Production` environment, which holds `CONVEX_PRODUCTION_DEPLOY_KEY`,
`CLOUDFLARE_API_TOKEN` (Pages Edit and Workers Scripts Edit) and
`CLOUDFLARE_ACCOUNT_ID`. A required reviewer on `Production` means approving
each server merge, and a stable release enters it three times. Keep these
secrets out of repository scope: any workflow on any branch can read a
repository secret.

## Server deploy

`Deploy Server` is the only way the backend reaches production. It runs on a
push to `main` that changes `convex/`, `presence/`, `package.json` or
`package-lock.json` (Markdown excluded), or by hand from `main` by typing
`deploy-production`. It always deploys the tip of `main`, so re-running an old
run can't move production backwards. To redeploy, use `Run workflow`, not a
re-run of a run from before today's checks existed.

Production updates on merge and clients do not, so a server change must work
with the live web build and every shipped desktop build. A server PR that
depends on a new client (say, refusing callers without a new flag) waits until
a release has carried the client half.

The production workflow never reads `CONVEX_PREVIEW_DEPLOY_KEY`. CI's `convex`
job creates one preview per run, `typed-wrapper-contract-${{ github.run_id }}`,
sets it to expire within an hour, and deletes it at the end. Previews count
against the team's quota of 40, and a full quota fails every PR with
`DeploymentQuotaReached`. To clear leftovers, list the project's deployments
with `GET /v1/projects/<project id>/list_deployments` and delete only `preview`
deployments whose run is finished. Never delete `majestic-eel-413` or
`basic-dove-69`.

## Web beta deploy

The web beta is `https://app.icarusstrats.com`, the Cloudflare Pages project
`icarus-web` (also `https://icarus-web-a50.pages.dev`), on the production
Convex deployment. Try server changes by hand on development, never on
production.

Keep the Vercel DNS CNAMEs for both `app` and `beta` pointed at
`icarus-web-a50.pages.dev` and both custom domains active in Pages. The
browser redirects old links to `app`, keeping the path, query and fragment.
A server redirect would strand unsent edits in the old origin's storage.
Sign-in callbacks, tabs resuming a pending share and browsers with outstanding
work stay on `beta` so they can finish there. Reopen the old link after sync
to move across.
The new origin requires a fresh sign-in. Keep both origins in the
[R2 CORS rule](cloudflare_r2_media_storage.md#cors).

- A merge does not change the web beta. It ships with a stable
  `Release Desktop` run with `publish_pages` on, built from the version commit,
  so web and desktop report the same version.
- Hotfix or redeploy: `Actions` > `Deploy Web` > `Run workflow` on `main`.
  An empty `ref` rebuilds the latest `desktop-stable-v...` tag. A named commit
  must be on `main` and contain the latest stable release; naming a newer one
  puts web ahead of desktop, so do it on purpose.
- Roll back by promoting an earlier deployment in the Cloudflare dashboard. It
  stays rolled back until the next release or manual run.
- Pages serves `index.html` for unknown paths only while `build/web` has no
  top-level `404.html`; share links and the auth callback depend on that, so
  never add one.
- Sign-in redirects must be in Supabase's redirect allowlist (Authentication >
  URL Configuration): `icarus://auth/callback`, `https://app.icarusstrats.com/`,
  `https://beta.icarusstrats.com/`, `https://icarus-web-a50.pages.dev/` and
  `http://localhost:*/`. A redirect outside it falls back silently to the Site
  URL. That origin lacks the PKCE verifier, so the code exchange fails. Add
  any new web origin to the list.
- On the web beta, Convex auth failures (`Convex auth setup failed [...]`) are
  printed to the browser console, because `developer.log` does not reach it in
  a release web build. Look there first.

## Analytics

Release workflows and `Deploy Web` read the PostHog project token from the
`POSTHOG_PROJECT_TOKEN` secret. Without it a build sends nothing. It is a public ingestion token; never use a
PostHog personal API key there. The production PostHog project must keep
**Settings > Privacy > Discard client IP data** on.

## Releasing web and desktop together

`Release Desktop` with `publish_pages=true` runs, in order: `build` (build,
sign, upgrade and rollback test, push the version commit), `linux` (the
AppImage, from the version commit), `web / server` (Deploy Server from the tip
of `main`), `web / web` (Pages deploy from the version commit), then `publish`
(GitHub Release, installer and AppImage, then the updater manifest). Nothing
is public until `build` and `linux` pass. Web goes first because it is easier
to roll back.

A `publish_pages=false` run stops after `build` and `linux`: web is untouched
and there is no version commit.

### When a release fails

`Re-run failed jobs` fixes anything after `build`. It keeps the commit and the
signed files and works for 30 days. Never `Re-run all jobs`: it rebuilds, and
the version commit push is refused because `main` already has it.

Only the newest release can be finished this way. Re-running an older run
after a newer release is public stops at web or `publish` without changing
anything; abandon it. Don't re-run an old run while another release is in
progress.

| What failed | What users have | What to do |
| --- | --- | --- |
| `build`, before the version commit | Nothing changed | Fix it and start a new run. |
| Version commit push (`main` moved) | Nothing changed | Start a new run. |
| `linux` | Nothing changed, but `main` has the version commit | `Re-run failed jobs`, or abandon the run; the next release skips this version. |
| `web / server` or `web / web` | Usually nothing, but `main` has the version commit, and web may be new if the job failed after upload | Check `https://app.icarusstrats.com/version.json`, then `Re-run failed jobs`. If web never went live you can abandon the run; the next release skips this version. If it did, treat it as the next row. |
| `publish`, before the installer went public | New web, old desktop | `Re-run failed jobs`. Failing that, a new run with `version_bump=none` rebuilds from `main` and redeploys web. |
| `publish`, after the installer went public | New web and installer, no update offered | `Re-run failed jobs` only. A `version_bump=none` run is refused, since a rebuild can't match public bytes. |
| `version_bump=none` refused as "already public" | Nothing changed | Re-run the failed run, or bump the version. |

If `publish` stays broken and web must not sit ahead of desktop, promote the
previous web deployment and fix forward with a new version.

## Checking a release

Stable:

- `https://sunkenintime.github.io/icarus/updates/windows/stable/app-archive.json`
  holds the expected version and notes.
- `https://github.com/SunkenInTime/icarus/releases/latest/download/icarus-setup.exe`
  downloads the new installer.
- `https://github.com/SunkenInTime/icarus/releases/latest/download/icarus-x86_64.AppImage`
  downloads the new AppImage, and it starts.
- `https://app.icarusstrats.com/version.json` reports the same version.
- An installed older build offers the update, downloads all of it and restarts,
  and a second cold launch still shows the new version.

Store: run `Release Store` with `publish_to_store=false` for a dry run. After
a real publish, check the update path through a Partner Center private
flight: install the older Store build on a test account, publish the newer
package to the flight, and confirm the app reports the Store update check as
supported, shows the update, opens the Store page, applies it, and stops
offering it after relaunch. Store installs update only through the Store.

## Linux AppImage

- `scripts/build_linux_release.ps1` builds it with the same cloud configuration
  and analytics settings as the Windows build, then packs it with
  `scripts/package_linux_appimage.sh`. It needs Linux and PowerShell 7, which
  GitHub's Ubuntu runners have. Locally: `pwsh scripts/build_linux_release.ps1`,
  from `main` with the two production Convex values set.
- It is built on Ubuntu 22.04, so it runs on any distribution with glibc 2.34
  or newer and GTK 3, which it takes from the system.
- Every release names it `icarus-x86_64.AppImage`, like `icarus-setup.exe`, so
  `releases/latest/download/icarus-x86_64.AppImage` always points at the newest
  stable one.
- `publish_installer_release.ps1` refuses to create a release without it, and
  uploads it together with the installer before the release goes public.

## Notes

- Installers are GitHub Release assets because they exceed Git's 100 MiB blob
  limit. Desktop users still update through the Pages manifest; the signed
  installer is published before the manifest, and old payload folders are
  kept for downloads in progress.
- Signing happens only in `Release Desktop` on `main`, and the publish scripts
  refuse an unsigned build.
- A green PR check does not prove Azure login, signing permissions or an
  end-to-end signed release.
- Linux builds have no in-app updater. They ask the GitHub Releases API for the
  newest release that carries `icarus-x86_64.AppImage`, and the update dialog
  opens its download. A release without that asset is never offered to Linux.

## Azure signing

Secrets `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`;
variables `AZURE_ARTIFACT_SIGNING_ENDPOINT`, `AZURE_ARTIFACT_SIGNING_ACCOUNT`,
`AZURE_ARTIFACT_SIGNING_PROFILE`. The federated credential's subject uses
GitHub's immutable format:
`repo:SunkenInTime@76637177/icarus@890026480:ref:refs/heads/main`. A legacy
subject without the numeric IDs fails Azure login with `AADSTS700213`; check
`gh api repos/SunkenInTime/icarus/actions/oidc/customization/sub` shows
`use_immutable_subject: true`. Assign the service principal the Artifact
Signing Certificate Profile Signer role on the signing profile, and keep public
trust identity validation and the certificate profile active.
