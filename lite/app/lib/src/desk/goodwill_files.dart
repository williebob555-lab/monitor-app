import 'dart:io';

/// Goodwill results in the shared folder (lite/FORMAT.md, "Goodwill
/// results"): whichever device scraped (goodwill_scrape.dart), every device
/// reads them.
class GoodwillFiles {
  GoodwillFiles(String folder) : dir = '$folder/goodwill';
  final String dir;

  /// The newest result set: (file name, its JSON text), or null if none yet.
  /// Pass [name] to read one result set by its file name.
  (String, String)? latest({String? name}) {
    final d = Directory('$dir/results');
    if (!d.existsSync()) return null;
    File? f;
    if (name != null) {
      if (!RegExp(r'^[a-z0-9-]+-\d{8}-\d{6}\.json$').hasMatch(name)) return null;
      f = File('${d.path}/$name');
      if (!f.existsSync()) return null;
    } else {
      // Names end in -YYYYMMDD-HHMMSS: newest by that stamp, not by mtime
      // (Syncthing sets mtimes as it copies).
      String stamp(File x) => x.uri.pathSegments.last.replaceFirst(RegExp(r'^.*-(\d{8}-\d{6})\.json$'), r'$1');
      final all = d.listSync().whereType<File>().where((x) => RegExp(r'^[a-z0-9-]+-\d{8}-\d{6}\.json$').hasMatch(x.uri.pathSegments.last)).toList()
        ..sort((a, b) => stamp(b).compareTo(stamp(a)));
      if (all.isEmpty) return null;
      f = all.first;
    }
    return (f.uri.pathSegments.last, f.readAsStringSync());
  }
}
