// Fix 12 — starts the Flutter web app and removes the loading screen once the app is ready.
// External file (no inline script), so the page's Content-Security-Policy can forbid inline scripts.
{{flutter_js}}
{{flutter_build_config}}

_flutter.loader.load({
  onEntrypointLoaded: async function (engineInitializer) {
    const appRunner = await engineInitializer.initializeEngine();
    const splash = document.getElementById('splash');
    if (splash) splash.remove();
    await appRunner.runApp();
  },
});
