import 'package:material_ui/material_ui.dart';

/// The retro desktop's look (Wilson 2026-12-11: "heavy early Windows
/// styling", his reference /mnt/project-files/retro-desktop/style-reference.png):
/// grey 3D bevels, navy gradient title bars, a teal desktop and a pixel
/// font. Everything here is drawn in desktop pixels; [RetroScreen] scales
/// one desktop pixel to a whole number of device pixels.
class W {
  static const desktop = Color(0xFF008080);
  static const face = Color(0xFFC0C0C0);
  static const light = Color(0xFFDFDFDF);
  static const white = Color(0xFFFFFFFF);
  static const shadow = Color(0xFF808080);
  static const dark = Color(0xFF000000);
  static const navy = Color(0xFF000080);
  static const navyEnd = Color(0xFF1084D0);
  static const greyTitle = Color(0xFF808080);
  static const greyTitleEnd = Color(0xFFB5B5B5);
  static const field = Color(0xFFFFFFFF);
  static const lcd = Color(0xFF000000);
  static const lcdOn = Color(0xFF30E030);
  static const lcdOff = Color(0xFF0E3A0E);
  static const tooltip = Color(0xFFFFFFE1);
  static const ok = Color(0xFF00C000);
  static const warn = Color(0xFFE0B000);
  static const fault = Color(0xFFE00000);
}

/// The desktop's text: the app's terminal pixel font (it has lower case), one font pixel = one
/// desktop pixel. Bold is the same glyph drawn twice a pixel apart, as
/// the old system fonts did, so it stays crisp.
TextStyle rs({Color color = W.dark, bool bold = false, double size = 8}) => TextStyle(
      fontFamily: 'MonitorTerminal',
      decoration: TextDecoration.none,
      fontFamilyFallback: const ['Inter'],
      fontSize: size,
      height: 1.25,
      color: color,
      letterSpacing: 0,
      shadows: bold ? [Shadow(color: color, offset: const Offset(1, 0))] : null,
    );

class RText extends StatelessWidget {
  const RText(this.text, {super.key, this.color = W.dark, this.bold = false, this.size = 8, this.maxLines = 1, this.align});
  final String text;
  final Color color;
  final bool bold;
  final double size;
  final int? maxLines;
  final TextAlign? align;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: rs(color: color, bold: bold, size: size), maxLines: maxLines, overflow: maxLines == null ? null : TextOverflow.ellipsis, softWrap: maxLines != 1, textAlign: align);
}

enum Bevel { raised, pressed, window, sunken, field, thin, thinSunken, none }

/// A 3D edge: two rings of light and shadow, the way the old grey
/// controls were drawn.
class BevelPainter extends CustomPainter {
  const BevelPainter(this.bevel, {this.fill = W.face});
  final Bevel bevel;
  final Color? fill;

  @override
  void paint(Canvas c, Size s) {
    final p = Paint()..isAntiAlias = false;
    if (fill != null) c.drawRect(Offset.zero & s, p..color = fill!);
    void ring(double i, Color tl, Color br) {
      final w = s.width - i * 2, h = s.height - i * 2;
      if (w <= 0 || h <= 0) return;
      p.color = tl;
      c.drawRect(Rect.fromLTWH(i, i, w - 1, 1), p);
      c.drawRect(Rect.fromLTWH(i, i, 1, h - 1), p);
      p.color = br;
      c.drawRect(Rect.fromLTWH(i, i + h - 1, w, 1), p);
      c.drawRect(Rect.fromLTWH(i + w - 1, i, 1, h), p);
    }

    switch (bevel) {
      case Bevel.raised:
        ring(0, W.white, W.dark);
        ring(1, W.light, W.shadow);
      case Bevel.window:
        ring(0, W.light, W.dark);
        ring(1, W.white, W.shadow);
      case Bevel.pressed:
        ring(0, W.dark, W.white);
        ring(1, W.shadow, W.light);
      case Bevel.sunken:
      case Bevel.field:
        ring(0, W.shadow, W.white);
        ring(1, W.dark, W.light);
      case Bevel.thin:
        ring(0, W.white, W.shadow);
      case Bevel.thinSunken:
        ring(0, W.shadow, W.white);
      case Bevel.none:
        break;
    }
  }

  @override
  bool shouldRepaint(BevelPainter old) => old.bevel != bevel || old.fill != fill;
}

class Bevelled extends StatelessWidget {
  const Bevelled({super.key, required this.child, this.bevel = Bevel.raised, this.fill = W.face, this.padding});
  final Widget child;
  final Bevel bevel;
  final Color? fill;
  final EdgeInsets? padding;
  @override
  Widget build(BuildContext context) {
    final edge = switch (bevel) { Bevel.thin || Bevel.thinSunken => 1.0, Bevel.none => 0.0, _ => 2.0 };
    return CustomPaint(
      painter: BevelPainter(bevel, fill: fill),
      child: Padding(padding: EdgeInsets.all(edge) + (padding ?? EdgeInsets.zero), child: child),
    );
  }
}

/// A push button: raised, pressed while held, a dotted focus ring off.
class RButton extends StatefulWidget {
  const RButton({super.key, required this.child, this.onPressed, this.width, this.height = 23, this.padding = const EdgeInsets.symmetric(horizontal: 8), this.down = false, this.flat = false});
  RButton.text(String label, {Key? key, VoidCallback? onPressed, double? width, bool bold = false})
      : this(key: key, onPressed: onPressed, width: width ?? 75, padding: const EdgeInsets.symmetric(horizontal: 2), child: _Label(label, onPressed != null, bold));
  final Widget child;
  final VoidCallback? onPressed;
  final double? width, height;
  final EdgeInsets padding;

  /// Shown held down (a toggled taskbar button).
  final bool down;

  /// A toolbar button: no edge until the pointer is over it.
  final bool flat;
  @override
  State<RButton> createState() => _RButtonState();
}

class _Label extends StatelessWidget {
  const _Label(this.text, this.enabled, this.bold);
  final String text;
  final bool enabled, bold;
  @override
  Widget build(BuildContext context) => enabled
      ? RText(text, bold: bold)
      : Stack(children: [
          Transform.translate(offset: const Offset(1, 1), child: RText(text, color: W.white)),
          RText(text, color: W.shadow),
        ]);
}

class _RButtonState extends State<RButton> {
  bool held = false, over = false;
  @override
  Widget build(BuildContext context) {
    final on = widget.onPressed != null;
    final pressed = (held && over) || widget.down;
    final bevel = widget.flat ? (pressed ? Bevel.thinSunken : (over && on ? Bevel.thin : Bevel.none)) : (pressed ? Bevel.pressed : Bevel.raised);
    return MouseRegion(
      onEnter: (_) => setState(() => over = true),
      onExit: (_) => setState(() => over = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: on ? (_) => setState(() => held = over = true) : null,
        onTapCancel: () => setState(() => held = false),
        onTapUp: on
            ? (_) {
                setState(() => held = false);
                widget.onPressed!();
              }
            : null,
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: Bevelled(
            bevel: bevel,
            fill: widget.down && !widget.flat ? W.light : W.face,
            child: Padding(
              padding: widget.padding + (pressed ? const EdgeInsets.only(left: 1, top: 1) : EdgeInsets.zero),
              child: Center(widthFactor: 1, child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

/// A pixel picture from rows of characters, each a colour in [palette]
/// ('.' or ' ' = clear). Drawn at [scale] desktop pixels a cell.
class PixelArt extends StatelessWidget {
  const PixelArt(this.rows, {super.key, this.palette = basePalette, this.scale = 1});
  final List<String> rows;
  final Map<String, Color> palette;
  final double scale;
  @override
  Widget build(BuildContext context) {
    final w = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    return CustomPaint(size: Size(w * scale, rows.length * scale), painter: _ArtPainter(rows, palette, scale));
  }
}

class _ArtPainter extends CustomPainter {
  _ArtPainter(this.rows, this.palette, this.scale);
  final List<String> rows;
  final Map<String, Color> palette;
  final double scale;
  @override
  void paint(Canvas c, Size size) {
    final p = Paint()..isAntiAlias = false;
    for (var y = 0; y < rows.length; y++) {
      final r = rows[y];
      for (var x = 0; x < r.length; x++) {
        final col = palette[r[x]];
        if (col == null) continue;
        c.drawRect(Rect.fromLTWH(x * scale, y * scale, scale, scale), p..color = col);
      }
    }
  }

  @override
  bool shouldRepaint(_ArtPainter o) => o.rows != rows || o.scale != scale || o.palette != palette;
}

/// The 16-colour set the old icons were drawn in.
const basePalette = <String, Color>{
  'k': Color(0xFF000000),
  'w': Color(0xFFFFFFFF),
  'g': Color(0xFFC0C0C0),
  'd': Color(0xFF808080),
  'r': Color(0xFFFF0000),
  'R': Color(0xFF800000),
  'y': Color(0xFFFFFF00),
  'Y': Color(0xFF808000),
  'l': Color(0xFF00FF00),
  'L': Color(0xFF008000),
  'c': Color(0xFF00FFFF),
  'C': Color(0xFF008080),
  'b': Color(0xFF0000FF),
  'B': Color(0xFF000080),
  'm': Color(0xFFFF00FF),
  'M': Color(0xFF800080),
  'o': Color(0xFFFF8000),
  'n': Color(0xFF804000),
  't': Color(0xFFFFE0A0),
};

/// A sunken white box: text fields, list panes.
class RField extends StatelessWidget {
  const RField({super.key, required this.child, this.fill = W.field, this.padding = const EdgeInsets.all(2)});
  final Widget child;
  final Color fill;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Bevelled(bevel: Bevel.field, fill: fill, padding: padding, child: child);
}

/// A one-line text box.
class RTextBox extends StatelessWidget {
  const RTextBox(this.controller, {super.key, this.width, this.obscure = false, this.onSubmitted, this.onChanged, this.autofocus = false});
  final TextEditingController controller;
  final double? width;
  final bool obscure, autofocus;
  final ValueChanged<String>? onSubmitted, onChanged;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        height: 21,
        child: RField(
          padding: const EdgeInsets.fromLTRB(3, 3, 3, 0),
          child: EditableText(
            controller: controller,
            focusNode: _nodes[controller] ??= FocusNode(),
            style: rs(),
            cursorColor: W.dark,
            backgroundCursorColor: W.shadow,
            cursorWidth: 1,
            obscureText: obscure,
            autofocus: autofocus,
            selectionColor: W.navy.withValues(alpha: 0.4),
            onSubmitted: onSubmitted,
            onChanged: onChanged,
          ),
        ),
      );
  static final _nodes = Expando<FocusNode>();
}

/// A segmented LCD readout like an old CD player's: green digits on black,
/// unlit segments faintly visible.
class Lcd extends StatelessWidget {
  const Lcd(this.text, {super.key, this.digit = 2, this.colour = W.lcdOn});
  final String text;

  /// Segment thickness in desktop pixels (a digit is 5x9 of these… cells).
  final double digit;
  final Color colour;
  @override
  Widget build(BuildContext context) {
    final w = text.length * 6 * digit + digit * 2;
    return CustomPaint(size: Size(w, 11 * digit), painter: _LcdPainter(text, digit, colour));
  }
}

class _LcdPainter extends CustomPainter {
  _LcdPainter(this.text, this.u, this.on);
  final String text;
  final double u;
  final Color on;

  // Segments a..g as in a seven-segment display.
  static const _seg = <String, String>{
    '0': 'abcdef', '1': 'bc', '2': 'abged', '3': 'abgcd', '4': 'fgbc', '5': 'afgcd', '6': 'afgedc', '7': 'abc',
    '8': 'abcdefg', '9': 'abcdfg', '-': 'g', ' ': '', 'A': 'abcefg', 'b': 'fgcde', 'C': 'afed', 'd': 'bcdeg',
    'E': 'afged', 'F': 'afge', 'H': 'fbgec', 'L': 'fed', 'n': 'egc', 'o': 'gcde', 'P': 'abfge', 'r': 'eg',
    't': 'fged', 'U': 'fbcde', 'u': 'cde', 'y': 'fbgcd', 'S': 'afgcd', 'I': 'bc', 'O': 'abcdef', 'G': 'afedc',
  };

  @override
  void paint(Canvas c, Size size) {
    final p = Paint()..isAntiAlias = false;
    var x = u;
    for (final ch in text.split('')) {
      if (ch == ':' || ch == '.') {
        p.color = on;
        if (ch == ':') c.drawRect(Rect.fromLTWH(x + u * 2, u * 3, u, u), p);
        c.drawRect(Rect.fromLTWH(x + u * 2, u * 7, u, u), p);
        x += u * 6;
        continue;
      }
      final segs = _seg[ch] ?? _seg[ch.toUpperCase()] ?? _seg[ch.toLowerCase()] ?? '';
      void s(String id, double l, double t, double w, double h) {
        p.color = segs.contains(id) ? on : W.lcdOff;
        c.drawRect(Rect.fromLTWH(x + l * u, t * u, w * u, h * u), p);
      }

      s('a', 1, 0, 3, 1);
      s('f', 0, 1, 1, 4);
      s('b', 4, 1, 1, 4);
      s('g', 1, 5, 3, 1);
      s('e', 0, 6, 1, 4);
      s('c', 4, 6, 1, 4);
      s('d', 1, 10, 3, 1);
      x += u * 6;
    }
  }

  @override
  bool shouldRepaint(_LcdPainter o) => o.text != text || o.u != u || o.on != on;
}

/// The old dotted 1-pixel rule between sections (a sunken groove).
class Groove extends StatelessWidget {
  const Groove({super.key, this.vertical = false});
  final bool vertical;
  @override
  Widget build(BuildContext context) => vertical
      ? Row(mainAxisSize: MainAxisSize.min, children: [Container(width: 1, color: W.shadow), Container(width: 1, color: W.white)])
      : Column(mainAxisSize: MainAxisSize.min, children: [Container(height: 1, color: W.shadow), Container(height: 1, color: W.white)]);
}

/// A plain list pane with a grey bevelled scroll bar.
class RScroll extends StatefulWidget {
  const RScroll({super.key, required this.child, this.horizontal = false});
  final Widget child;
  final bool horizontal;
  @override
  State<RScroll> createState() => _RScrollState();
}

class _RScrollState extends State<RScroll> {
  final c = ScrollController();
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawScrollbar(
        controller: c,
        thumbVisibility: true,
        trackVisibility: true,
        thickness: 14,
        radius: Radius.zero,
        thumbColor: W.face,
        trackColor: const Color(0xFFE0E0E0),
        trackBorderColor: W.light,
        minThumbLength: 16,
        child: ScrollConfiguration(
          behavior: const ScrollBehavior().copyWith(scrollbars: false, overscroll: false),
          child: SingleChildScrollView(controller: c, padding: const EdgeInsets.only(right: 14), child: widget.child),
        ),
      );
}
