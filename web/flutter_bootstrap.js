{{flutter_js}}
{{flutter_build_config}}

// Serve CanvasKit from our own Cloudflare Pages origin instead of gstatic.com
// so it reuses the same connection (zero extra DNS/TLS handshake) and matches
// index.html's <link rel="preload"> for canvaskit.wasm.
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: 'canvaskit/',
  },
});
