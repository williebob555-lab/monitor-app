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
      for (final x in j.whereType<Map>()) {
        yield x.cast<String, Object?>();
      }
    }
  }

  List<Deal> load() => merge(_saved());

  // Only send plain listing data and a path to the worker. Reading and
  // decoding the synced history must not block pointer or keyboard input.
  static Future<List<Deal>> read(String? folder, List<Map<String, Object?>> current) =>
      Isolate.run(() => merge(folder == null ? current : DealBook(folder)._saved().followedBy(current)));

  static List<Deal> merge(Iterable<Map<String, Object?>> rows) {
    final byId = <String, Deal>{};
    for (final r in rows) {
      final u = Uri.tryParse('${r['url'] ?? ''}');
      if (u == null || u.scheme != 'https' || u.host != 'shopgoodwill.com' || u.userInfo.isNotEmpty || u.hasPort || !RegExp(r'^/item/[0-9]+$').hasMatch(u.path)) continue;
      final deal = byId.putIfAbsent(u.path, () => Deal(r));
      final c = DateTime.tryParse('${r['captured_utc'] ?? ''}');
      final p = r['price_value'] is num ? (r['price_value'] as num).toDouble() : parsePrice('${r['price'] ?? ''}');
      if (c != null && (deal.captured == null || !c.isBefore(deal.captured!))) deal.row = r;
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
enum DealView { matches, endingSoon, cheapest, rising, all }

extension DealViewLabel on DealView {
  String get label => switch (this) {
        DealView.matches => 'Matches',
        DealView.endingSoon => 'Ending soon',
        DealView.cheapest => 'Cheapest',
        DealView.rising => 'Price rising',
        DealView.all => 'All',
      };
}

/// The listings for [view]: ended ones left out, then filtered and sorted.
List<Deal> sortDeals(List<Deal> all, DealView view, List<Want> wants, DateTime now) {
  final live = all.where((d) => d.ends == null || d.ends!.isAfter(now)).toList();
  int byEnd(Deal a, Deal b) => (a.ends ?? DateTime(9999)).compareTo(b.ends ?? DateTime(9999));
  switch (view) {
    case DealView.matches:
      return live.where((d) => wants.any((w) => w.matches(d))).toList()..sort(byEnd);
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
