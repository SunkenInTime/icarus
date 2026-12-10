# Convex browser client

`convex.browser.bundle.js` is the unmodified browser bundle produced by the
Apache-2.0-licensed `convex` npm package. It is checked in so the web client does
not depend on a third-party CDN at runtime.

Regenerate it from the repository root after updating the pinned npm dependency:

```sh
cp node_modules/convex/dist/browser.bundle.js web/convex.browser.bundle.js
```

Then check that the web client still reads it the way it expects:

```sh
node tool/check_convex_web_binding.mjs
node tool/convex_client_gauntlet/runtime/tool/run_with_local_deployment.mjs
```

The first checks every member the binding uses, and the bundle behaviour the stamped client rests on ([ADR 0011](../docs/adr/0011-result-stamps.md)). The second runs the gauntlet and then the stamped transport checks in Chrome, against a local deployment.
