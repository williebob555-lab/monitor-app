import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';

/// Goodwill scrapes inside the app, on the device in use (Wilson
/// 2026-12-13: no SSH, no server, nothing to set up on any device). A hidden
/// copy of the app's own browser engine (Android WebView, Windows WebView2,
/// the same one the desktop's Web Browser window uses) opens
/// shopgoodwill.com and reads the same page elements Inspect shows, page by
/// page. Same readers and row format as tools/goodwill-scraper.
///
/// Results go to `goodwill/results/` in the shared folder, so every device
/// sees them (lite/FORMAT.md, "Goodwill results").

/// One page the scraper can load and run JavaScript in. [WebPage] is the
/// real one; tests pass a fake.
abstract class ScrapePage {
  Future<void> open(Uri url);

  /// Runs [js] (an expression) and returns its value as JSON text.
  Future<String?> eval(String js);
  Future<void> close();
}

/// The hidden browser page (Android, Windows).
class WebPage implements ScrapePage {
  PlatformHeadlessInAppWebView? _view;
  PlatformInAppWebViewController? _c;
  Completer<void>? _loaded;

  Future<void> _start(Uri url) async {
    final ready = Completer<void>();
    _loaded = Completer<void>();
    _view = PlatformHeadlessInAppWebView(PlatformHeadlessInAppWebViewCreationParams(
      // A laptop-sized page: the site's full listing grid.
      initialSize: const Size(1080, 480),
      initialUrlRequest: URLRequest(url: WebUri.uri(url)),
      initialSettings: InAppWebViewSettings(javaScriptEnabled: true, blockNetworkImage: true, loadsImagesAutomatically: false),
      onWebViewCreated: (c) {
        _c = c as PlatformInAppWebViewController;
        if (!ready.isCompleted) ready.complete();
      },
      onLoadStop: (c, u) {
        if (!(_loaded?.isCompleted ?? true)) _loaded!.complete();
      },
    ));
    await _view!.run().timeout(const Duration(seconds: 20));
    await ready.future.timeout(const Duration(seconds: 20));
  }

  @override
  Future<void> open(Uri url) async {
    if (_view == null) {
      await _start(url);
    } else {
      _loaded = Completer<void>();
      await _c!.loadUrl(urlRequest: URLRequest(url: WebUri.uri(url)));
    }
    // The page's own script fills the listings after load; the scraper
    // waits for them separately.
    await _loaded!.future.timeout(const Duration(seconds: 30), onTimeout: () {});
  }

  @override
  Future<String?> eval(String js) async {
    final v = await _c!.evaluateJavascript(source: 'JSON.stringify($js)').timeout(const Duration(seconds: 10));
    return v is String ? v : (v == null ? null : jsonEncode(v));
  }

  @override
  Future<void> close() async {
    await _view?.dispose();
    _view = null;
    _c = null;
  }
}

/// Can this device scrape in the app? (Linux has no page engine yet.)
bool Function() canScrapeHere = () => Platform.isAndroid || Platform.isWindows;

/// Opens the real hidden page (tests replace it).
ScrapePage Function() newScrapePage = WebPage.new;

const _base = 'https://shopgoodwill.com';

// Header menu: li.nav-item-category .dropdown-menu > ul > li (a group).
const _categoriesJs = r'''(() => {
  const out = [], seen = new Set();
  const add = (group, a) => {
    const m = (a.getAttribute('href') || '').replace(/^\//, '').match(/^categories\/([a-z0-9-]+)$/i);
    if (!m || seen.has(m[1])) return;
    seen.add(m[1]);
    out.push({ group, name: a.textContent.trim(), slug: m[1] });
  };
  document.querySelectorAll('li.nav-item-category .dropdown-menu > ul > li').forEach(li => {
    const head = li.querySelector(':scope > a');
    if (!head) return;
    const group = head.textContent.trim(), subs = li.querySelectorAll(':scope ul a');
    if (subs.length) subs.forEach(a => add(group, a)); else add(group, head);
  });
  return out;
})()''';

// One listing card = .feat-item.
const _itemsJs = r'''(() => {
  const text = el => (el ? el.textContent.replace(/\s+/g, ' ').trim() : '');
  const items = [...document.querySelectorAll('.feat-item')].map(card => {
    const a = card.querySelector('a.feat-item_name');
    if (!a) return null;
    const lis = [...card.querySelectorAll('.feat-item_bottom li')].map(text);
    return {
      item_id: a.id || (a.getAttribute('href') || '').split('/').pop(),
      title: a.getAttribute('title') || text(a),
      price: text(card.querySelector('.feat-item_price')),
      bids: (lis.find(t => t.startsWith('Bids:')) || '').replace('Bids:', '').trim(),
      time_left: (lis.find(t => t.startsWith('Time remaining:')) || '').replace('Time remaining:', '').trim(),
      buy_it_now: lis.some(t => t === 'Buy It Now'),
      url: new URL(a.getAttribute('href'), location.origin).href,
    };
  }).filter(Boolean);
  const next = document.querySelector('button.p-paginator-next');
  const summary = text(document.querySelector('.p-paginator-left-content'));
  return { items, summary, has_next: !!next && !next.disabled && !next.classList.contains('p-disabled') };
})()''';

// Readiness follows the requested content. A paginator alone can precede the cards.
const _readyJs = r'''(() => ({cards: document.querySelectorAll('.feat-item a.feat-item_name').length,
  pager: !!document.querySelector('.p-paginator-left-content'),
  menu: document.querySelectorAll("li.nav-item-category a[href^='categories/'], li.nav-item-category a[href^='/categories/']").length}))()''';

class GoodwillCategory {
  const GoodwillCategory(this.group, this.name, this.slug);
  final String group, name, slug;
}

/// A number (1-based), name, slug or search word -> one category, or the
/// candidates when it is ambiguous (empty when nothing fits).
(GoodwillCategory?, List<GoodwillCategory>) findCategory(List<GoodwillCategory> cats, String wanted) {
  final w = wanted.trim().toLowerCase();
  final n = int.tryParse(w);
  if (n != null && n >= 1 && n <= cats.length) return (cats[n - 1], const []);
  for (final c in cats) {
    if (c.slug == w || c.name.toLowerCase() == w) return (c, const []);
  }
  // A whole group (computers-electronics) isn't a menu link, but the site
  // serves it at categories/<slug>.
  if (RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)+$').hasMatch(w)) return (GoodwillCategory('(by slug)', w, w), const []);
  final hits = [for (final c in cats) if (c.name.toLowerCase().contains(w) || c.slug.contains(w) || c.group.toLowerCase().contains(w)) c];
  return hits.length == 1 ? (hits.single, const []) : (null, hits);
}

/// '1d 3h', '5h 12m', '1m 23s' -> Duration, or null.
Duration? parseTimeLeft(String s) {
  final m = RegExp(r'(\d+)\s*([dhms])').allMatches(s);
  if (m.isEmpty) return null;
  var d = Duration.zero;
  for (final x in m) {
    final v = int.parse(x.group(1)!);
    d += switch (x.group(2)) { 'd' => Duration(days: v), 'h' => Duration(hours: v), 'm' => Duration(minutes: v), _ => Duration(seconds: v) };
  }
  return d;
}

double? parsePrice(String s) => double.tryParse(RegExp(r'[\d,]+(?:\.\d+)?').firstMatch(s)?.group(0)?.replaceAll(',', '') ?? '');

class GoodwillScraper {
  GoodwillScraper(this.page, {this.delay = const Duration(milliseconds: 1500), DateTime Function()? clock}) : _now = clock ?? DateTime.now;
  final ScrapePage page;

  /// Between pages, to stay polite to the site.
  final Duration delay;
  final DateTime Function() _now;
  bool _stop = false;

  /// Stops as soon as it can; [scrape] returns what it has read so far.
  void stop() => _stop = true;
  bool get stopping => _stop;

  Future<Map<String, Object?>> _read(String js) async {
    final v = await page.eval(js);
    final j = v == null ? null : jsonDecode(v);
    return j is Map ? j.cast<String, Object?>() : const {};
  }

  /// Waits until the page's script has drawn the listings (the menu with
  /// [menu]); then until the card count stops changing.
  Future<void> _settle({bool menu = false}) async {
    var last = -1, same = 0;
    for (var i = 0; i < 120; i++) {
      if (_stop) throw const _Stopped();
      final r = await _read(_readyJs);
      final cards = (r['cards'] as num? ?? 0).toInt();
      final count = menu ? (r['menu'] as num? ?? 0).toInt() : cards;
      // The paginator may appear several seconds before the listings.
      // Never treat its placeholder as a successful empty scrape.
      same = count > 0 && count == last ? same + 1 : 0;
      if (same >= 2) return;
      last = count;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw TimeoutException('shopgoodwill.com did not show ${menu ? 'its category menu' : 'any listings'} in 30 s');
  }

  Future<List<GoodwillCategory>> categories() async {
    await page.open(Uri.parse('$_base/home'));
    await _settle(menu: true);
    final v = await page.eval(_categoriesJs);
    final j = v == null ? null : jsonDecode(v);
    return [
      if (j is List)
        for (final c in j)
          if (c is Map) GoodwillCategory('${c['group']}', '${c['name']}', '${c['slug']}'),
    ];
  }

  /// Every listing of [slug], page by page, up to [maxPages] (null = all).
  /// [onPage] reports each page's number, new rows and the site's summary.
  Future<List<Map<String, Object?>>> scrape(String slug, {int? maxPages, void Function(int page, int rows, String summary)? onPage}) async {
    if (!RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$').hasMatch(slug)) {
      throw ArgumentError('Invalid category');
    }
    final rows = <Map<String, Object?>>[];
    final seen = <String>{};
    for (var n = 1; !_stop; n++) {
      await page.open(Uri.parse('$_base/categories/$slug${n > 1 ? '?p=$n' : ''}'));
      try {
        await _settle();
      } on _Stopped {
        break;
      }
      final d = await _read(_itemsJs);
      final items = (d['items'] as List? ?? const []).whereType<Map>();
      final now = _now().toUtc();
      var added = 0;
      for (final it in items) {
        final r = it.cast<String, Object?>();
        if (!seen.add('${r['item_id']}')) continue; // listings shift while paging
        final left = parseTimeLeft('${r['time_left'] ?? ''}');
        rows.add({
          ...r,
          'ends_approx_utc': left == null ? '' : _iso(now.add(left)),
          'price_value': parsePrice('${r['price'] ?? ''}'),
          'page': n,
          'category': slug,
          'captured_utc': _iso(now),
        });
        added++;
      }
      if (items.isEmpty) throw const FormatException('No listing details were readable. Try again.');
      onPage?.call(n, added, '${d['summary'] ?? ''}');
      if (added == 0 || d['has_next'] != true || _stop || (maxPages != null && n >= maxPages)) break;
      // The pause between pages, cut short by Stop.
      for (var waited = Duration.zero; waited < delay && !_stop; waited += const Duration(milliseconds: 250)) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
    return rows;
  }
}

class _Stopped implements Exception {
  const _Stopped();
}

/// Whole groups the site serves at `categories/<slug>`, checked on the live
/// site 2026-12-14 (Gaming Systems and Games has no group page).
const goodwillGroups = [
  ('Movies & Music', 'movies-music'), ('Books', 'books'), ('Collectibles', 'collectibles'),
  ('Jewelry & Gemstones', 'jewelry-gemstones'), ('Computers & Electronics', 'computers-electronics'),
  ('Crafts & Hobbies', 'crafts-hobbies'), ('Toys/Dolls/Games', 'toys-dolls-games'), ('Clothing', 'clothing'),
  ('Sports', 'sports'), ('Musical Instruments', 'musical-instruments'), ('Glass', 'glass'), ('Art', 'art'),
  ('Tableware and Kitchenware', 'tableware-and-kitchenware'), ('Transportation', 'transportation'),
  ('Miscellaneous', 'miscellaneous'), ('Tools', 'tools'), ('Cameras & Camcorders', 'cameras-camcorders'),
  ('For The Home', 'for-the-home'), ('Office Supplies', 'office-supplies'), ('Bath & Body', 'bath-body'),
  ('Science & Education', 'science-education'), ('Travel/Luggage', 'travel-luggage'), ('Wedding', 'wedding'), ('Bulk', 'bulk'),
];

/// The category list to pick from: each group's "All ..." first, then its
/// categories from the site's menu ([menu], may be empty).
List<GoodwillCategory> pickList(List<GoodwillCategory> menu) {
  final groups = <String>[];
  for (final c in menu) {
    if (!groups.contains(c.group)) groups.add(c.group);
  }
  for (final (g, _) in goodwillGroups) {
    if (!groups.contains(g)) groups.add(g);
  }
  return [
    for (final g in groups) ...[
      for (final (name, slug) in goodwillGroups)
        if (name == g) GoodwillCategory(g, 'All $g', slug),
      for (final c in menu)
        if (c.group == g && !(c.name == g && goodwillGroups.any((x) => x.$2 == c.slug))) c,
    ],
  ];
}

/// The site's category menu as last read on any device
/// (`goodwill/categories.json`), or empty.
List<GoodwillCategory> cachedCategories(String folder) {
  try {
    final j = jsonDecode(File('$folder/goodwill/categories.json').readAsStringSync());
    final list = j is Map ? j['categories'] : null;
    return [
      for (final c in (list is List ? list : const []))
        if (c is Map && c['slug'] is String && RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$').hasMatch(c['slug'] as String)) GoodwillCategory('${c['group']}', '${c['name']}', c['slug'] as String),
    ];
  } catch (_) {
    return const [];
  }
}

void saveCategories(String folder, List<GoodwillCategory> cats) {
  final dir = Directory('$folder/goodwill')..createSync(recursive: true);
  final tmp = File('${dir.path}/.categories.json.tmp')
    ..writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
      't': DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000,
      'categories': [for (final c in cats) {'group': c.group, 'name': c.name, 'slug': c.slug}],
    }));
  tmp.renameSync('${dir.path}/categories.json');
}

String _iso(DateTime t) => '${t.toUtc().toIso8601String().split('.').first}+00:00';

const resultFields = ['title', 'price', 'bids', 'time_left', 'ends_approx_utc', 'buy_it_now', 'url', 'item_id', 'price_value', 'page', 'category', 'captured_utc'];

/// Saves rows as `goodwill/results/<slug>-<YYYYMMDD-HHMMSS>.json` and `.csv`
/// in the shared folder; returns the JSON file's name.
String saveResults(String folder, String slug, List<Map<String, Object?>> rows, {DateTime? at}) {
  final t = at ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final stamp = '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}';
  final dir = Directory('$folder/goodwill/results')..createSync(recursive: true);
  final name = '$slug-$stamp';
  String cell(Object? v) {
    final s = v == null ? '' : (v is bool ? (v ? 'True' : 'False') : '$v');
    return RegExp(r'[",\r\n]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  final csv = StringBuffer('﻿${resultFields.join(',')}\r\n');
  for (final r in rows) {
    csv.write('${resultFields.map((f) => cell(r[f])).join(',')}\r\n');
  }
  void write(String file, String text) {
    final tmp = File('${dir.path}/.$file.tmp')..writeAsStringSync(text);
    tmp.renameSync('${dir.path}/$file');
  }

  write('$name.csv', csv.toString());
  write('$name.json', const JsonEncoder.withIndent('  ').convert(rows));
  // Keep the newest 40 sets; Syncthing carries the pruning everywhere.
  final sets = dir.listSync().whereType<File>().where((f) => RegExp(r'^[a-z0-9-]+-\d{8}-\d{6}\.json$').hasMatch(f.uri.pathSegments.last)).toList()
    ..sort((a, b) => b.uri.pathSegments.last.substring(b.uri.pathSegments.last.length - 20).compareTo(a.uri.pathSegments.last.substring(a.uri.pathSegments.last.length - 20)));
  for (final old in sets.skip(40)) {
    for (final f in [old, File(old.path.replaceFirst(RegExp(r'\.json$'), '.csv'))]) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
  }
  return '$name.json';
}
