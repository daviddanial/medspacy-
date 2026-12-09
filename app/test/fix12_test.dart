// Fix 12 — the web app (iPhone / any browser). Guards for the things that broke or would break it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/config/app_config.dart';
import 'package:moving_ops/core/web/screen_wake.dart';

void main() {
  test('the phone app is unchanged: background sharing, no screen lock needed, safe API default', () async {
    expect(locationNeedsOpenScreen, isFalse);
    await keepScreenOn(true); // no-op outside the browser
    final c = AppConfig.fromEnvironment();
    expect(c.apiBaseUrl, startsWith('https://'));
  });

  test('no emoji / symbol characters in screens: a browser would download an extra font from Google (blocked by the page policy)', () {
    final emoji = RegExp('[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}]', unicode: true);
    final found = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart') || f.path.endsWith('.arb'))) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i].trimLeft();
        if (l.startsWith('//') || l.startsWith('///')) continue; // comments are fine
        if (emoji.hasMatch(l)) found.add('${f.path}:${i + 1}');
      }
    }
    expect(found, isEmpty, reason: 'use an Icon instead');
  });

  test('web/index.html: no inline script (the page policy forbids it), iPhone home-screen tags, brand placeholders', () {
    final html = File('web/index.html').readAsStringSync();
    final scripts = RegExp(r'<script([^>]*)>([\s\S]*?)</script>').allMatches(html).toList();
    expect(scripts, isNotEmpty);
    for (final s in scripts) {
      expect(s.group(1), contains('src='));
      expect(s.group(2)!.trim(), isEmpty);
    }
    expect(html, contains(r'<base href="$FLUTTER_BASE_HREF">'));
    for (final tag in ['apple-mobile-web-app-capable', 'apple-touch-icon', 'manifest.json', 'viewport', '__APP_NAME__', '__PAPER_COLOR__']) {
      expect(html, contains(tag));
    }
    expect(html, isNot(contains('gstatic')));
    expect(html, isNot(contains('googleapis')));
  });

  test('web/manifest.json: installable, opens full screen inside /app/', () {
    final m = jsonDecode(File('web/manifest.json').readAsStringSync()) as Map<String, dynamic>;
    expect(m['display'], 'standalone');
    expect(m['start_url'], './');
    expect(m['scope'], './');
    final icons = (m['icons'] as List).cast<Map<String, dynamic>>();
    expect(icons.map((i) => i['sizes']), containsAll(['192x192', '512x512']));
    expect(icons.where((i) => i['purpose'] == 'maskable'), hasLength(2));
    for (final i in icons) {
      expect(File('web/${i['src']}').existsSync(), isTrue, reason: i['src'] as String);
    }
  });

  test('the files the browser needs are there: sqlite3.wasm (offline queue), the iPhone icon, the bootstrap', () {
    final wasm = File('web/sqlite3.wasm').readAsBytesSync();
    expect(wasm.sublist(0, 4), [0x00, 0x61, 0x73, 0x6d]); // "\0asm"
    final png = File('web/icons/apple-touch-icon.png').readAsBytesSync();
    expect(png.sublist(0, 4), [0x89, 0x50, 0x4e, 0x47]);
    final boot = File('web/flutter_bootstrap.js').readAsStringSync();
    expect(boot, contains('{{flutter_js}}'));
    expect(boot, contains("getElementById('splash')"));
    final build = File('scripts/build-web.sh').readAsStringSync();
    expect(build, contains('--base-href /app/'));
    expect(build, contains('--no-web-resources-cdn')); // CanvasKit from our own server, not Google's CDN
    expect(build, isNot(contains('API_BASE_URL=')));
  });
}
