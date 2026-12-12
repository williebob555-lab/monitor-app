import 'dart:io';

import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:material_ui/material_ui.dart';

import 'desktop.dart';
import 'icons.dart';
import 'retro.dart';

/// Whether pages can open inside the desktop on this device: Android (its
/// system WebView) and Windows (Edge WebView2). Linux has only a beta
/// engine (WPE WebKit) so far; there links open in the real browser.
/// (Tests replace it.)
bool Function() inAppBrowser = () => Platform.isAndroid || Platform.isWindows;

/// The page engine inside the browser window (tests replace it).
Widget Function(Uri start, BrowserViewState view) browserEngine = (start, view) => Builder(
      builder: (context) => PlatformInAppWebViewWidget(PlatformInAppWebViewWidgetCreationParams(
        initialUrlRequest: URLRequest(url: WebUri.uri(start)),
        initialSettings: InAppWebViewSettings(javaScriptEnabled: true, supportZoom: true, useHybridComposition: true),
        onWebViewCreated: (c) => view.controller = c as PlatformInAppWebViewController,
        onLoadStart: (c, u) => view.loading(u?.uriValue, true),
        onLoadStop: (c, u) => view.loading(u?.uriValue, false),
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

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Groove(),
      Padding(
        padding: const EdgeInsets.all(2),
        child: Row(children: [
          _tool(DeskIcon.back, 'Back', c == null ? null : () => c.goBack()),
          _tool(DeskIcon.forward, 'Forward', c == null ? null : () => c.goForward()),
          _tool(DeskIcon.stop, 'Stop', c == null || !busy ? null : () => c.stopLoading()),
          _tool(DeskIcon.refresh, 'Refresh', c == null ? null : () => c.reload()),
          _tool(DeskIcon.places, 'Home', () => go(_home)),
          const Spacer(),
          // The spinning-world corner, busy while a page loads.
          Bevelled(bevel: Bevel.thinSunken, fill: W.navy, padding: const EdgeInsets.all(3), child: Opacity(opacity: busy ? 1 : 0.6, child: const DeskIconView(DeskIcon.network, scale: 2))),
        ]),
      ),
      const Groove(),
      Padding(
        padding: const EdgeInsets.fromLTRB(3, 3, 3, 3),
        child: Row(children: [
          const RText('Address '),
          Expanded(child: RTextBox(address, onSubmitted: _typed)),
          const SizedBox(width: 3),
          RButton.text('Go', width: 30, onPressed: () => _typed(address.text)),
        ]),
      ),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Bevelled(bevel: Bevel.field, fill: W.white, child: ClipRect(child: browserEngine(url, this))),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(3, 2, 16, 0),
        child: Row(children: [
          Expanded(flex: 3, child: Bevelled(bevel: Bevel.thinSunken, padding: const EdgeInsets.fromLTRB(3, 2, 3, 1), child: RText(busy ? 'Opening page ${url.host}...' : 'Done'))),
          const SizedBox(width: 2),
          Expanded(
            child: Bevelled(
              bevel: Bevel.thinSunken,
              padding: const EdgeInsets.all(2),
              child: SizedBox(
                height: 9,
                child: Align(alignment: Alignment.centerLeft, child: FractionallySizedBox(widthFactor: busy ? progress / 100 : 0, child: Container(color: W.navy))),
              ),
            ),
          ),
        ]),
      ),
    ]);
  }

  Widget _tool(DeskIcon icon, String label, VoidCallback? on) => RButton(
        flat: true,
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        onPressed: on,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Opacity(opacity: on == null ? 0.4 : 1, child: DeskIconView(icon)),
          const SizedBox(height: 2),
          RText(label, color: on == null ? W.shadow : W.dark),
        ]),
      );
}
