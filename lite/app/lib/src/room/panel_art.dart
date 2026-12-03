import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'pixels.dart';

/// A reading by key, or a field by path, with the percentages the room
/// view shows worked out (mem.pct, disk.pct, ups.onBattery).
Object? readValue(Report? r, String key) {
  if (r == null) return null;
  switch (key) {
    case 'mem.pct':
      return r.memUsed != null && (r.memTotal ?? 0) > 0
          ? r.memUsed! * 100 / r.memTotal!
          : null;
    case 'disk.pct':
      return r.diskUsed != null && (r.diskTotal ?? 0) > 0
          ? r.diskUsed! * 100 / r.diskTotal!
          : null;
    case 'cpu.pct':
      return r.cpuPct;
    case 'ups.onBattery':
      return switch (readValue(r, 'ups.status')) {
        'mains' => false,
        'battery' || 'battery, low' => true,
        _ => null,
      };
  }
  for (final x in r.readings) {
    if (x.key == key) return x.src == 'unknown' ? null : x.value;
  }
  return r.field(key);
}

/// Panel art loaded for drawing: its info and its picture.
class PanelArt {
  PanelArt(this.info, this.image);
  final PanelInfo info;
  final ui.Image image;

  static final _cache = <String, (DateTime, DateTime, PanelInfo, Future<PanelArt?>)>{};
  static PanelArt? _motu828Front;

  /// Artwork for the explicitly selected 2024 model when the room has no
  /// linked panel in the Monitor folder.
  static PanelArt? bundledFor(RackSlot slot) {
    if (slot.product != 'motu-828-2024' || slot.face != 'front') return null;
    final image = Textures.shapeFace('motu-828-2024-front');
    if (image == null) return null;
    return _motu828Front ??= PanelArt(
      PanelInfo(dir: '', scale: 1, widthPx: image.width, heightPx: image.height, sizeMm: (482, 44), parts: const []),
      image,
    );
  }

  /// Reloads when either the artwork or its metadata changes during sync.
  static Future<PanelArt?> load(String dir) {
    final cached = _cache[dir];
    final DateTime metadataRevision;
    try {
      metadataRevision = File('$dir/panel.json').lastModifiedSync();
    } on FileSystemException {
      return Future.value(null);
    }
    final info = cached?.$1 == metadataRevision ? cached!.$3 : PanelInfo.read(dir);
    if (info == null || info.widthPx <= 0 || info.heightPx <= 0) {
      return Future.value(null);
    }
    final imageFile = File(info.image);
    final DateTime imageRevision;
    try {
      imageRevision = imageFile.lastModifiedSync();
    } on FileSystemException {
      return Future.value(null);
    }
    if (cached != null && cached.$1 == metadataRevision && cached.$2 == imageRevision) {
      return cached.$4;
    }
    final fut = () async {
      try {
        final codec = await ui.instantiateImageCodec(
          await imageFile.readAsBytes(),
        );
        try {
          final frame = await codec.getNextFrame();
          return PanelArt(info, frame.image);
        } finally {
          codec.dispose();
        }
      } catch (_) {
        return null;
      }
    }();
    _cache[dir] = (metadataRevision, imageRevision, info, fut);
    return fut;
  }

  /// Draws the unsmoothed artwork with the same live overlay in every view.
  void paint(
    Canvas c,
    Rect r, {
    Level? level,
    Object? Function(String key)? read,
  }) {
    final img = image;
    c.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      r,
      Paint()
        ..filterQuality = FilterQuality.none
        ..isAntiAlias = false,
    );
    if (read == null) return;
    final sx = r.width / info.widthPx, sy = r.height / info.heightPx;
    // Off, unplugged or not reporting: every light out, screens dark.
    final dark = level == null || level == Level.inactive;
    for (final p in info.parts) {
      final box = Rect.fromLTWH(
        r.left + p.px.$1 * sx,
        r.top + p.px.$2 * sy,
        p.px.$3 * sx,
        p.px.$4 * sy,
      );
      if (dark) {
        if (p.kind == 'led') {
          c.drawRect(box, fill(p.off == null ? px('grey', 2) : rgb(p.off!)));
        }
        if (p.kind == 'screen') c.drawRect(box, fill(px('grey', 0)));
        continue;
      }
      if (p.kind == 'led') {
        final bound = p.bind == null ? null : _truthy(read(p.bind!));
        final on =
            bound ??
            (p.bind == null && p.id.contains('status')
                ? level == Level.ok
                : null);
        if (on == null) {
          if (p.bind != null) c.drawRect(box, fill(px('grey', 2)));
          continue;
        }
        final colour = on ? p.on : p.off;
        if (colour != null) c.drawRect(box, fill(rgb(colour)));
      } else if (p.kind == 'screen' && p.bind != null) {
        final v = read(p.bind!);
        c.drawRect(box, fill(rgb(p.glass ?? 0x0c3a40)));
        if (v == null) continue;
        final text = _short(v, p.bind!);
        final dot = math.min(
          box.height / 9,
          box.width / (font5x7.widthOf(text) + 2),
        );
        pixelText(
          c,
          text,
          box.left + dot,
          box.top + (box.height - 7 * dot) / 2,
          dot,
          rgb(p.ink ?? 0x6fd6dc),
        );
      }
    }
  }

  static bool? _truthy(Object? v) => switch (v) {
    bool b => b,
    num n => n != 0,
    String s => s == 'true' || s == 'on' || s.startsWith('battery'),
    _ => null,
  };

  static String _short(Object v, String key) {
    if (v is num) {
      return key.endsWith('charge') ||
              key.endsWith('pct') ||
              key.endsWith('load')
          ? '${v.round()}%'
          : '${v.round()}';
    }
    final s = v.toString().toUpperCase();
    return s.length > 8 ? s.substring(0, 8) : s;
  }
}
