import 'dart:io';

import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'desktop.dart';
import 'icons.dart';
import 'retro.dart';

/// Whether pages can open inside the desktop on this device: Android (its
/// system WebView) and Windows (Edge WebView2). Linux has only a beta
/// engine (WPE WebKit) so far; there links open in the real browser.
/// (Tests replace it.)
bool Function() inAppBrowser = () => Platform.isAndroid || Platform.isWindows;

/// Whether the window scrolls the page itself from the wheel and the
/// trackpad ([BrowserScroller]): Windows, where the page is a texture.
/// (Tests replace it.)
bool Function() browserOwnScroll = () => Platform.isWindows;

/// The page engine inside the browser window (tests replace it).
Widget Function(Uri start, BrowserViewState view) browserEngine = (start, view) => Builder(
      builder: (context) => PlatformInAppWebViewWidget(PlatformInAppWebViewWidgetCreationParams(
        initialUrlRequest: URLRequest(url: WebUri.uri(start)),
        initialSettings: InAppWebViewSettings(javaScriptEnabled: true, supportZoom: true, useHybridComposition: true, scrollMultiplier: browserOwnScroll() ? 0 : 1),
        onWebViewCreated: (c) => view.controller = c as PlatformInAppWebViewController,
        onLoadStart: (c, u) => view.loading(u?.uriValue, true),
        onLoadStop: (c, u) {
          view.loading(u?.uriValue, false);
          view.applyZoom();
        },
        onProgressChanged: (c, p) => view.progressed(p),
        onTitleChanged: (c, t) => view.titled(t),
      )).build(context),
    );

/// Opens [u] in a Web Browser window on the desktop, or in the device's
/// own browser where pages can't open inside the app ([inAppBrowser]).
Future<void> browse(DeskState desk, Uri u, {required Future<bool> Function(Uri) external}) async {
  if (!inAppBrowser()) {
    await external(u);
    return;
  }
  // The browser window already open takes the page; else a new one.
  final open = desk.windows.where((w) => w.app.id == 'browser').lastOrNull;
  if (open != null) {
    desk.bringForward(open);
    open.data['url'] = u;
    (open.data['view'] as BrowserViewState?)?.go(u);
    return;
  }
  desk.open('browser')?.data['url'] = u;
}

/// The Web Browser window (Wilson 2026-12-12: links "keep it in the app on
/// the desktop", in a window that moves around the screen): toolbar,
/// address bar, the page, a status bar with load progress.
class BrowserView extends StatefulWidget {
  const BrowserView({super.key, required this.desk, required this.win, this.home});
  final DeskState desk;
  final DeskWindow win;
  final Uri? home;
  @override
  State<BrowserView> createState() => BrowserViewState();
}

class BrowserViewState extends State<BrowserView> {
  PlatformInAppWebViewController? controller;
  late Uri url;
  final address = TextEditingController();
  bool busy = false;
  int progress = 0;
  String? title;

  Uri get _home => widget.home ?? Uri.https('shopgoodwill.com', '/');

  @override
  void initState() {
    super.initState();
    widget.win.data['view'] = this;
    url = widget.win.data['url'] as Uri? ?? _home;
    address.text = '$url';
  }

  @override
  void dispose() {
    address.dispose();
    super.dispose();
  }

  void loading(Uri? u, bool on) {
    if (!mounted) return;
    setState(() {
      busy = on;
      if (u != null) {
        url = u;
        address.text = '$u';
      }
    });
  }

  void progressed(int p) {
    if (mounted) setState(() => progress = p);
  }

  void titled(String? t) {
    if (!mounted) return;
    title = t;
    widget.desk.retitle(widget.win, t == null || t.isEmpty ? null : '$t - Web Browser');
  }

  /// Goes to [u] (http and https only).
  void go(Uri u) {
    if (u.scheme != 'https' && u.scheme != 'http') return;
    setState(() {
      url = u;
      address.text = '$u';
    });
    controller?.loadUrl(urlRequest: URLRequest(url: WebUri.uri(u)));
  }

  void _typed(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    final u = Uri.tryParse(t.contains('://') ? t : 'https://$t');
    if (u != null && u.host.isNotEmpty) go(u);
  }

  // ---- zoom ----

  /// Page zoom steps (Ctrl and the wheel, or the toolbar).
  static const zooms = [0.5, 0.67, 0.75, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0];
  double get zoom => (widget.win.data['zoom'] as double?) ?? 1.0;

  void zoomStep(int by) {
    final i = zooms.indexWhere((z) => z >= zoom - 1e-6);
    setZoom(zooms[((i < 0 ? zooms.length - 1 : i) + by).clamp(0, zooms.length - 1)]);
  }

  void setZoom(double z) {
    setState(() => widget.win.data['zoom'] = z);
    applyZoom();
  }

  /// The page's own zoom (CSS zoom: both page engines are Chromium), put
  /// back after each page loads.
  void applyZoom() => run("document.documentElement.style.zoom = '${zoom == 1.0 ? '' : zoom}';");

  /// Where the window's own scripts go: the page (tests catch them).
  Future<void> Function(String js)? scripts;
  Future<void> run(String js) async {
    if (scripts != null) return scripts!(js);
    await controller?.evaluateJavascript(source: js);
  }

  // ---- scrolling ----

  // Windows draws the page on a texture and the plugin turns a trackpad's
  // two-finger move into whole wheel units, so small moves (most of them)
  // round to nothing (Wilson 2026-12-14: no trackpad scrolling). Here the
  // wheel and the trackpad both scroll the page in page pixels, following
  // the fingers one to one; whatever sits under the pointer scrolls (a
  // list inside the page, else the page).
  double _dx = 0, _dy = 0;
  Offset _at = Offset.zero;
  bool _flushing = false;

  /// Scrolls at [at] (fractions of the page view) by [fx], [fy]
  /// (fractions of its width and height), batched to one call a frame.
  void scrollBy(Offset at, double fx, double fy) {
    _at = at;
    _dx += fx;
    _dy += fy;
    if (_flushing) return;
    _flushing = true;
    Future<void>.delayed(const Duration(milliseconds: 16), _flush);
  }

  Future<void> _flush() async {
    final (dx, dy, at) = (_dx, _dy, _at);
    _dx = _dy = 0;
    try {
      if (dx != 0 || dy != 0) await run(scrollJs(at.dx, at.dy, dx, dy));
    } finally {
      _flushing = false;
      if (_dx != 0 || _dy != 0) scrollBy(_at, 0, 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    Widget page = browserEngine(url, this);
    if (browserOwnScroll()) page = BrowserScroller(view: this, child: page);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // One thin row: the buttons, the address, the zoom (Wilson
      // 2026-12-14: the window took far more room than the page).
      Padding(
        padding: const EdgeInsets.all(1),
        child: Row(children: [
          _tool(DeskIcon.back, 'Back', c == null ? null : () => c.goBack()),
          _tool(DeskIcon.forward, 'Forward', c == null ? null : () => c.goForward()),
          busy ? _tool(DeskIcon.stop, 'Stop', c == null ? null : () => c.stopLoading()) : _tool(DeskIcon.refresh, 'Refresh', c == null ? null : () => c.reload()),
          _tool(DeskIcon.places, 'Home', () => go(_home)),
          const SizedBox(width: 2),
          Expanded(child: RTextBox(address, onSubmitted: _typed)),
          const SizedBox(width: 2),
          RButton(key: const ValueKey('zoom-out'), height: 20, width: 18, padding: EdgeInsets.zero, onPressed: zoom > zooms.first ? () => zoomStep(-1) : null, child: const RText('-')),
          RButton(
            key: const ValueKey('zoom-reset'),
            height: 20,
            width: 38,
            padding: EdgeInsets.zero,
            onPressed: zoom == 1.0 ? null : () => setZoom(1.0),
            child: RText('${(zoom * 100).round()}%', key: const ValueKey('zoom')),
          ),
          RButton(key: const ValueKey('zoom-in'), height: 20, width: 18, padding: EdgeInsets.zero, onPressed: zoom < zooms.last ? () => zoomStep(1) : null, child: const RText('+')),
        ]),
      ),
      // Load progress: a thin line instead of a status bar.
      SizedBox(
        height: 2,
        child: Align(alignment: Alignment.centerLeft, child: FractionallySizedBox(widthFactor: busy ? progress.clamp(5, 100) / 100 : 0, child: Container(color: W.navy))),
      ),
      Expanded(child: Bevelled(bevel: Bevel.thinSunken, fill: W.white, child: ClipRect(child: page))),
    ]);
  }

  Widget _tool(DeskIcon icon, String label, VoidCallback? on) => Tooltip(
        message: label,
        child: RButton(
          key: ValueKey('tool-$label'),
          flat: true,
          height: 20,
          width: 22,
          padding: EdgeInsets.zero,
          onPressed: on,
          child: Opacity(opacity: on == null ? 0.4 : 1, child: DeskIconView(icon)),
        ),
      );
}

/// Scrolls the point [x], [y] (fractions of the page view) by [dx], [dy]
/// (fractions of its width and height): the innermost thing under the
/// point that can still scroll that way, else the page.
String scrollJs(double x, double y, double dx, double dy) => '''
(function(fx, fy, ddx, ddy) {
  var dx = ddx * innerWidth, dy = ddy * innerHeight;
  var e = document.elementFromPoint(fx * innerWidth, fy * innerHeight);
  function can(el) {
    var s = getComputedStyle(el), ry = /(auto|scroll|overlay)/.test(s.overflowY), rx = /(auto|scroll|overlay)/.test(s.overflowX);
    if (dy && ry && el.scrollHeight > el.clientHeight + 1 && (dy > 0 ? el.scrollTop + el.clientHeight < el.scrollHeight - 1 : el.scrollTop > 0)) return true;
    if (dx && rx && el.scrollWidth > el.clientWidth + 1 && (dx > 0 ? el.scrollLeft + el.clientWidth < el.scrollWidth - 1 : el.scrollLeft > 0)) return true;
    return false;
  }
  for (; e && e !== document.body && e !== document.documentElement; e = e.parentElement) {
    if (can(e)) { e.scrollBy(dx, dy); return 1; }
  }
  (document.scrollingElement || document.documentElement).scrollBy(dx, dy);
  return 0;
})($x, $y, $dx, $dy)''';

/// Wheel and trackpad over the page, turned into page scrolls (and Ctrl
/// with the wheel into zoom) by the window itself.
class BrowserScroller extends StatelessWidget {
  const BrowserScroller({super.key, required this.view, required this.child});
  final BrowserViewState view;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final size = box.biggest;
          // Global (logical) pixels per local pixel: the desktop is drawn
          // scaled up, and a wheel's delta is in global pixels.
          double perLocal() {
            final r = context.findRenderObject() as RenderBox?;
            if (r == null || !r.hasSize) return 1;
            return (r.localToGlobal(const Offset(1, 0)) - r.localToGlobal(Offset.zero)).dx.abs().clamp(0.01, 100).toDouble();
          }

          Offset frac(Offset local) => Offset((local.dx / size.width).clamp(0.0, 1.0), (local.dy / size.height).clamp(0.0, 1.0));
          return Listener(
            behavior: HitTestBehavior.translucent,
            onPointerSignal: (e) {
              if (e is! PointerScrollEvent) return;
              if (HardwareKeyboard.instance.isControlPressed) {
                // The page's zoom, not the desktop's size.
                if (e.scrollDelta.dy != 0) GestureBinding.instance.pointerSignalResolver.register(e, (_) => view.zoomStep(e.scrollDelta.dy < 0 ? 1 : -1));
                return;
              }
              final k = perLocal();
              view.scrollBy(frac(e.localPosition), e.scrollDelta.dx / k / size.width, e.scrollDelta.dy / k / size.height);
            },
            // Fingers up: the page moves up with them (scrolls down).
            onPointerPanZoomUpdate: (e) => view.scrollBy(frac(e.localPosition), -e.localPanDelta.dx / size.width, -e.localPanDelta.dy / size.height),
            child: child,
          );
        },
      );
}
