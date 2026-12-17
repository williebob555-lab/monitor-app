import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'goodwill_scrape.dart' show parsePrice;

/// Deal Sorter, in the app (Wilson 2026-12-14: SSH only for the SSH app).
/// Works on the Goodwill results synced into the shared folder
/// (`goodwill/results/`) and a wants list (`goodwill/wants.json`), so it
/// runs on any device with nothing installed. It never bids or buys.

/// One thing you're looking for: every word in [words] must be in the
/// title, none of [not], and the price at most [max] (null = any).
class Want {
  const Want(this.words, {this.max, this.not = ''});
  final String words, not;
  final double? max;

  List<String> get _words => words.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  List<String> get _nots => not.toLowerCase().split(RegExp(r'[\s,]+')).where((w) => w.isNotEmpty).toList();

  bool matches(Deal d) {
    final t = d.title.toLowerCase();
    if (_words.isEmpty || !_words.every(t.contains) || _nots.any(t.contains)) return false;
    return max == null || (d.price != null && d.price! <= max!);
  }

  Map<String, Object?> toJson() => {'words': words, if (max != null) 'max': max, if (not.isNotEmpty) 'not': not};

  static Want? fromJson(Object? j) {
    if (j is! Map || j['words'] is! String || (j['words'] as String).trim().isEmpty) return null;
    final m = j['max'];
    return Want((j['words'] as String).trim(), max: m is num ? m.toDouble() : null, not: j['not'] is String ? j['not'] as String : '');
  }

  @override
  String toString() => [words, if (max != null) 'up to \$${max!.toStringAsFixed(max! % 1 == 0 ? 0 : 2)}', if (not.isNotEmpty) 'not $not'].join(', ');
}

/// One listing across every result set it appeared in.
class Deal {
  Deal(this.row);

  /// The newest row seen for this listing.
  Map<String, Object?> row;

  /// (captured, price) for each time it was seen, oldest first.
  final seen = <(DateTime, double)>[];

  /// The result sets it appeared in (file names without `.json`, or
  /// [openSet] for listings open in Goodwill Auctions but not saved).
  final sets = <String>{};

  /// How well it fits the wants, 0 to 100, and why (set by [rankDeals]).
  int score = 0;
  String why = '';

  String get id => '${row['item_id'] ?? row['url'] ?? row['title']}';
  String get title => '${row['title'] ?? ''}';
  String get priceText => '${row['price'] ?? ''}';
  double? get price => row['price_value'] is num ? (row['price_value'] as num).toDouble() : parsePrice(priceText);
  int? get bids => int.tryParse('${row['bids'] ?? ''}');
  bool get buyNow => row['buy_it_now'] == true;
  String get category => '${row['category'] ?? ''}';
  DateTime? get ends => DateTime.tryParse('${row['ends_approx_utc'] ?? ''}');
  DateTime? get captured => DateTime.tryParse('${row['captured_utc'] ?? ''}');

  /// Price change from the first sighting to the latest (0 when seen once).
  double get rise => seen.length < 2 ? 0 : seen.last.$2 - seen.first.$2;

  /// "2h 10m" from [now] to the estimated end; "ended" once past it.
  String leftAt(DateTime now) {
    final e = ends;
    if (e == null) return '${row['time_left'] ?? ''}';
    final d = e.difference(now);
    if (d.isNegative) return 'ended';
    if (d.inDays > 0) return '${d.inDays}d ${d.inHours % 24}h';
    if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
    return '${d.inMinutes}m';
  }
}

/// Row key naming the result set a row came from (not saved anywhere).
const setKey = '_set';

/// The set name for listings open in Goodwill Auctions but not saved.
const openSet = 'open';

/// The newest result set among [all]: unsaved open listings first, else the
/// file with the latest time stamp. Null when there are none.
String? newestSet(Iterable<Deal> all) {
  String? best;
  var unsaved = false;
  for (final d in all) {
    // Open listings count only when some aren't in a saved scrape yet.
    if (d.sets.length == 1 && d.sets.single == openSet) unsaved = true;
    for (final s in d.sets) {
      if (s != openSet && (best == null || _stamp(s).compareTo(_stamp(best)) > 0)) best = s;
    }
  }
  return unsaved ? openSet : best;
}

String _stamp(String set) => set.length < 15 ? set : set.substring(set.length - 15);

/// "amplifiers-effects, 15 Dec 10:52" for a result set name.
String setLabel(String set) {
  if (set == openSet) return 'open in Goodwill Auctions';
  final m = RegExp(r'^(.*)-(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})\d{2}$').firstMatch(set);
  if (m == null) return set;
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${m[1]}, ${int.parse(m[4]!)} ${months[int.parse(m[3]!) - 1]} ${m[5]}:${m[6]}';
}

class DealBook {
  DealBook(this.folder);
  final String folder;
  String get _dir => '$folder/goodwill';

  /// Every listing in the synced result sets, merged by item.
  Iterable<Map<String, Object?>> _saved() sync* {
    final d = Directory('$_dir/results');
    if (!d.existsSync()) return;
    final files = d.listSync().whereType<File>().where((f) => RegExp(r'^[a-z0-9-]+-\d{8}-\d{6}\.json$').hasMatch(f.uri.pathSegments.last)).toList()
      ..sort((a, b) => a.uri.pathSegments.last.substring(a.uri.pathSegments.last.length - 20).compareTo(b.uri.pathSegments.last.substring(b.uri.pathSegments.last.length - 20)));
    for (final f in files) {
      Object? j;
      try {
        if (f.lengthSync() > 4 << 20) continue;
        j = jsonDecode(f.readAsStringSync());
      } catch (_) {
        continue; // half-synced: next time
      }
      if (j is! List) continue;
      final set = f.uri.pathSegments.last.replaceFirst(RegExp(r'\.json$'), '');
      for (final x in j.whereType<Map>()) {
        yield {...x.cast<String, Object?>(), setKey: set};
      }
    }
  }

  List<Deal> load() => merge(_saved());

  // Only send plain listing data and a path to the worker. Reading and
  // decoding the synced history must not block pointer or keyboard input.
  static Future<List<Deal>> read(String? folder, List<Map<String, Object?>> current) =>
      Isolate.run(() {
        final open = [for (final r in current) {...r, setKey: openSet}];
        return merge(folder == null ? open : DealBook(folder)._saved().followedBy(open));
      });

  static List<Deal> merge(Iterable<Map<String, Object?>> rows) {
    final byId = <String, Deal>{};
    for (final r in rows) {
      final u = Uri.tryParse('${r['url'] ?? ''}');
      if (u == null || u.scheme != 'https' || u.host != 'shopgoodwill.com' || u.userInfo.isNotEmpty || u.hasPort || !RegExp(r'^/item/[0-9]+$').hasMatch(u.path)) continue;
      final deal = byId.putIfAbsent(u.path, () => Deal(r));
      final c = DateTime.tryParse('${r['captured_utc'] ?? ''}');
      final p = r['price_value'] is num ? (r['price_value'] as num).toDouble() : parsePrice('${r['price'] ?? ''}');
      if (c != null && (deal.captured == null || !c.isBefore(deal.captured!))) deal.row = r;
      if (r[setKey] is String) deal.sets.add(r[setKey] as String);
      if (c != null && p != null && (deal.seen.isEmpty || deal.seen.last.$1 != c)) deal.seen.add((c, p));
    }
    for (final x in byId.values) {
      x.seen.sort((a, b) => a.$1.compareTo(b.$1));
      for (var i = x.seen.length - 1; i > 0; i--) {
        if (x.seen[i].$1 == x.seen[i - 1].$1) x.seen.removeAt(i);
      }
    }
    return byId.values.toList();
  }

  List<Want> wants() {
    try {
      final j = jsonDecode(File('$_dir/wants.json').readAsStringSync());
      final list = j is Map ? j['wants'] : j;
      return [for (final w in (list is List ? list : const [])) ?Want.fromJson(w)];
    } catch (_) {
      return [];
    }
  }

  void saveWants(List<Want> ws) {
    final f = File('$_dir/wants.json')..parent.createSync(recursive: true);
    final tmp = File('$_dir/.wants.json.tmp')..writeAsStringSync(const JsonEncoder.withIndent('  ').convert({'wants': [for (final w in ws) w.toJson()]}));
    tmp.renameSync(f.path);
  }
}

/// The views Deal Sorter offers.
enum DealView { best, matches, endingSoon, cheapest, rising, all }

extension DealViewLabel on DealView {
  String get label => switch (this) {
        DealView.best => 'Best deals',
        DealView.matches => 'Matches',
        DealView.endingSoon => 'Ending soon',
        DealView.cheapest => 'Cheapest',
        DealView.rising => 'Price rising',
        DealView.all => 'All',
      };
}

/// The listings for [view]: ended ones left out, then filtered and sorted.
List<Deal> sortDeals(List<Deal> all, DealView view, List<Want> wants, DateTime now, {List<Deal>? pool}) {
  final live = all.where((d) => d.ends == null || d.ends!.isAfter(now)).toList();
  int byEnd(Deal a, Deal b) => (a.ends ?? DateTime(9999)).compareTo(b.ends ?? DateTime(9999));
  switch (view) {
    case DealView.best:
      return rankDeals(live, const [], now, pool: pool);
    case DealView.matches:
      if (wants.isEmpty) return [];
      return rankDeals(live, wants, now, pool: pool);
    case DealView.endingSoon:
      return live.where((d) => d.ends != null && d.ends!.difference(now) <= const Duration(hours: 6)).toList()..sort(byEnd);
    case DealView.cheapest:
      return live.where((d) => d.price != null).toList()..sort((a, b) => a.price!.compareTo(b.price!));
    case DealView.rising:
      return live.where((d) => d.rise > 0).toList()..sort((a, b) => b.rise.compareTo(a.rise));
    case DealView.all:
      return live..sort(byEnd);
  }
}

/// Title words, lower case, without punctuation or a plural "s".
List<String> _tokens(String s) => [
      for (final w in s.toLowerCase().split(RegExp(r'[^a-z0-9]+')))
        if (w.isNotEmpty) w.length > 3 && w.endsWith('s') && !w.endsWith('ss') ? w.substring(0, w.length - 1) : w,
    ];

bool _has(List<String> title, String word) => title.any((t) => t == word || (word.length >= 3 && t.startsWith(word)));

double _median(List<double> xs) {
  final s = [...xs]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
}

// Compare auction snapshots within a category by model code or full title.
final _risk = RegExp(r'\b(for parts|parts only|broken|as is|not working|untested|does not work|repair needed|non working)\b');
final _model = RegExp(r'^[a-z]+[0-9][a-z0-9]*$');

List<Deal> _automatic(List<Deal> live, List<Deal> pool, DateTime now) {
  final groups = <String, List<double>>{};
  final keys = <Deal, String>{};
  final risky = <Deal>{};
  for (final d in {...pool, ...live}) {
    final words = d.title.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty).toList();
    if (_risk.hasMatch(words.join(' '))) {
      risky.add(d);
      continue;
    }
    final model = words.where(_model.hasMatch).firstOrNull;
    final signature = model ?? (words.length >= 2 ? words.join(' ') : null);
    final p = d.price;
    if (signature == null || d.category.isEmpty || p == null || p <= 0) continue;
    final key = '${d.category}/$signature';
    keys[d] = key;
    (groups[key] ??= []).add(p);
  }
  final typical = {for (final g in groups.entries) if (g.value.length >= 3) g.key: _median(g.value)};
  for (final d in live) {
    final p = d.price, b = d.bids, end = d.ends;
    final median = typical[keys[d]];
    final why = <String>[];
    var points = 40;
    if (p == null || p <= 0) {
      points -= 35;
      why.add('price unknown');
    } else if (median != null) {
      points += (30 * (1 - p / median).clamp(-1, 1)).round();
      why.add('similar listing median \$${median.toStringAsFixed(2)}');
    } else {
      why.add('no similar price comparison');
    }
    if (risky.contains(d)) {
      points -= 30;
      why.add('condition warning in title');
    }
    if (b != null && b >= 0) points += (15 - 3 * b).clamp(0, 15);
    why.add(b == null ? 'bids unknown' : '$b bids');
    if (end != null) {
      final hours = end.difference(now).inHours;
      points += hours < 6 ? 15 : hours < 24 ? 10 : 3;
    }
    why.add(end == null ? 'end unknown' : '${d.leftAt(now)} left');
    d.score = points.clamp(1, 100);
    d.why = why.join(', ');
  }
  return [...live]..sort((a, b) {
    final score = b.score.compareTo(a.score);
    if (score != 0) return score;
    final time = (a.ends ?? DateTime(9999)).compareTo(b.ends ?? DateTime(9999));
    return time != 0 ? time : a.id.compareTo(b.id);
  });
}

/// Ranks [live] listings against [wants], best first, and sets each one's
/// [Deal.score] and [Deal.why]. A listing is kept when it fits a want:
/// at least half of its words (all of them for one or two words), none of
/// its "not" words, and a price no more than a quarter over its most.
/// Its score, out of 100, weighs:
/// - words (40): how many of the want's words the title has;
/// - price (20): how far under the most it is (no most: neutral);
/// - value (20): price against the typical (median) price of the other
///   listings that fit the same want in [pool] (every saved scrape, ended
///   ones too; default [live]);
/// - bids (10): fewer bids, less competition;
/// - time (10): ending within a day, so it can be acted on.
/// Without wants, rank every listing by the auction evidence alone.
List<Deal> rankDeals(List<Deal> live, List<Want> wants, DateTime now, {List<Deal>? pool}) {
  for (final d in live) {
    d.score = 0;
    d.why = '';
  }
  if (wants.isEmpty) return _automatic(live, pool ?? live, now);
  final comps = pool ?? live;
  final titles = {for (final d in {...live, ...comps}) d: _tokens(d.title)};
  for (final w in wants) {
    final words = _tokens(w.words), nots = _tokens(w.not);
    if (words.isEmpty) continue;
    final need = words.length <= 2 ? words.length : (words.length / 2).ceil();
    int? fit(Deal d) {
      final t = titles[d]!;
      if (nots.any((n) => _has(t, n))) return null;
      final hit = words.where((x) => _has(t, x)).length;
      return hit < need ? null : hit;
    }

    final fits = <Deal, int>{};
    for (final d in live) {
      final hit = fit(d);
      if (hit == null) continue;
      final p = d.price;
      if (w.max != null && p != null && p > w.max! * 1.25) continue;
      fits[d] = hit;
    }
    final prices = [for (final d in comps) if (fit(d) != null) ?d.price];
    final typical = prices.length >= 3 ? _median(prices) : null;
    for (final MapEntry(key: d, value: hit) in fits.entries) {
      final p = d.price, why = <String>['${w.words}: $hit of ${words.length} words'];
      final wordPart = hit / words.length;
      double pricePart = 0.5, valuePart = 0.5, bidPart = 0.5, timePart = 0.3;
      if (w.max != null && p != null) {
        pricePart = p <= w.max! ? 1 - 0.5 * p / (w.max! == 0 ? 1 : w.max!) : 0;
        why.add(p <= w.max! ? 'under \$${w.max!.toStringAsFixed(0)}' : 'over \$${w.max!.toStringAsFixed(0)}');
      }
      if (typical != null && p != null && typical > 0) {
        valuePart = (1 - p / typical).clamp(-1.0, 1.0) * 0.5 + 0.5;
        why.add('typical \$${typical.toStringAsFixed(0)} (${prices.length} like it)');
      }
      final b = d.bids;
      if (b != null) {
        bidPart = b == 0 ? 1 : b <= 3 ? 0.7 : b <= 9 ? 0.4 : 0.2;
        why.add('$b bids');
      }
      final e = d.ends;
      if (e != null) {
        final h = e.difference(now).inMinutes / 60;
        timePart = h <= 24 ? 1 - h / 48 : (0.5 - (h - 24) / 240).clamp(0.0, 0.5);
      }
      final score = (100 * (0.4 * wordPart + 0.2 * pricePart + 0.2 * valuePart + 0.1 * bidPart + 0.1 * timePart)).round().clamp(1, 100);
      if (score > d.score) {
        d.score = score;
        d.why = why.join(', ');
      }
    }
  }
  return live.where((d) => d.score > 0).toList()..sort((a, b) => b.score != a.score ? b.score.compareTo(a.score) : (a.ends ?? DateTime(9999)).compareTo(b.ends ?? DateTime(9999)));
}
