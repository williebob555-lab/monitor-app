import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../remote/session.dart';
import 'desktop_auctions.dart';
import 'up_close.dart';

const _teal = Color(0xff007e80);
const _silver = Color(0xffc7c8c4);
const _navy = Color(0xff141d5c);
const _ink = Color(0xff171c23);
const _edge = Color(0xff555a60);
const _white = Color(0xfffbfbf4);

enum _Tool {
  terminal('Terminal', Icons.terminal, Color(0xff80efd0)),
  desktop('Remote Desktop', Icons.desktop_windows, Color(0xffa3c9ff)),
  auctions('Goodwill Auctions', Icons.gavel, Color(0xffffcd76)),
  deals('Deal Sorter', Icons.sort, Color(0xfff4b4d8)),
  system('System', Icons.monitor_heart_outlined, Color(0xffb5ed9b)),
  files('Files', Icons.folder_open, Color(0xffffd070));

  const _Tool(this.label, this.icon, this.color);
  final String label;
  final IconData icon;
  final Color color;
}

/// The room monitor's 640×480 desktop. The shell also fits a smaller in-app viewport.
class MonitorDesktop extends StatefulWidget {
  const MonitorDesktop({
    super.key,
    required this.exit,
    required this.terminal,
    required this.endTerminal,
    required this.startTerminal,
    required this.openRemoteDesktop,
    required this.remoteNote,
    required this.desktopNote,
    required this.sshReason,
    required this.desktopAvailable,
    required this.scrape,
    required this.scrapeTargets,
    required this.systemName,
    required this.systemStatus,
    required this.readings,
    required this.openSystem,
    required this.syncedFolder,
    required this.fileServices,
    required this.openLink,
  });

  final VoidCallback exit, endTerminal;
  final Widget? terminal;
  final VoidCallback? startTerminal, openSystem;
  final VoidCallback openRemoteDesktop;
  final String? remoteNote, desktopNote, sshReason;
  final bool desktopAvailable;
  final Future<AuctionRun?> Function(RemoteTarget, AuctionCategory) scrape;
  final List<RemoteTarget> scrapeTargets;
  final String? systemName, systemStatus, syncedFolder;
  final List<Readout> readings;
  final List<(String, Uri)> fileServices;
  final Future<bool> Function(Uri) openLink;

  @override
  State<MonitorDesktop> createState() => _MonitorDesktopState();
}

class _MonitorDesktopState extends State<MonitorDesktop> {
  final _tasks = <_Tool>{};
  _Tool? _active;
  bool _startOpen = false, _running = false;
  AuctionCategory _category = AuctionCategory.guitars;
  AuctionRun? _run;
  String? _hostId, _scrapeMessage, _linkMessage, _copyMessage;

  void _select(_Tool? tool, {bool close = false}) {
    if (_active == _Tool.terminal && tool != _Tool.terminal) {
      widget.endTerminal();
    }
    setState(() {
      if (close) _tasks.remove(_active);
      if (tool != null) _tasks.add(tool);
      _active = tool;
      _startOpen = false;
    });
  }

  Future<void> _scrape(RemoteTarget host) async {
    setState(() {
      _running = true;
      _scrapeMessage = 'Waiting for ${host.name}…';
    });
    try {
      final run = await widget.scrape(host, _category);
      if (!mounted) return;
      setState(() {
        if (run != null) {
          _run = run;
          _copyMessage = null;
        }
        _scrapeMessage = run == null ? 'Scrape canceled.' : null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _scrapeMessage = switch (e) {
            FormatException() =>
              'The computer returned an invalid auction report.',
            RemoteRefused(:final message) => message,
            _ => 'The scrape connection failed. Open Terminal to check the computer.',
          };
        });
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _open(Uri uri) async {
    bool opened;
    try {
      opened = await widget.openLink(uri);
    } catch (_) {
      opened = false;
    }
    if (mounted) {
      setState(
        () => _linkMessage = opened
            ? null
            : 'Could not open ${uri.scheme == 'file' ? 'the sync folder' : uri.host}.',
      );
    }
  }

  Widget _paragraph(String value) =>
      Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(value));

  Widget _body(_Tool tool) {
    switch (tool) {
      case _Tool.terminal:
        return _pane([
          _paragraph(
            widget.remoteNote ??
                widget.sshReason ??
                'Open an SSH session to ${widget.systemName ?? 'the linked computer'}.',
          ),
          _Button('Connect', onPressed: widget.startTerminal),
        ]);
      case _Tool.desktop:
        return _pane([
          _paragraph(
            widget.desktopNote ??
                (widget.desktopAvailable
                    ? 'Connect to ${widget.systemName} through Guacamole in your browser.'
                    : 'Remote Desktop is unavailable for this computer.'),
          ),
          _Button(
            'Open connection',
            onPressed: widget.desktopAvailable
                ? widget.openRemoteDesktop
                : null,
          ),
        ]);
      case _Tool.auctions:
        final host =
            widget.scrapeTargets.where((h) => h.id == _hostId).firstOrNull ??
            widget.scrapeTargets
                .where((h) => h.name == widget.systemName)
                .firstOrNull ??
            widget.scrapeTargets.firstOrNull;
        return _pane([
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (host != null)
                DropdownButton<String>(
                  value: host.id,
                  items: [
                    for (final target in widget.scrapeTargets)
                      DropdownMenuItem(
                        value: target.id,
                        child: Text(target.name),
                      ),
                  ],
                  onChanged: _running
                      ? null
                      : (id) => setState(() => _hostId = id),
                ),
              DropdownButton<AuctionCategory>(
                value: _category,
                items: [
                  for (final category in AuctionCategory.values)
                    DropdownMenuItem(
                      value: category,
                      child: Text(category.label),
                    ),
                ],
                onChanged: _running
                    ? null
                    : (value) => setState(() => _category = value!),
              ),
              _Button(
                _running ? 'Running…' : 'Run scrape',
                onPressed: _running || host == null
                    ? null
                    : () => _scrape(host),
              ),
            ],
          ),
          if (host == null)
            _paragraph(
              'No allowed SSH computer is reporting a tailnet address.',
            ),
          if (_scrapeMessage case final message?) _paragraph(message),
          if (_run case final run?) ...[
            _paragraph(
              '${run.listings.length} listings · ${run.category.label} · ${run.host}'
              ' · ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(run.finished))}',
            ),
            if (run.listings.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowHeight: 32,
                  dataRowMinHeight: 34,
                  dataRowMaxHeight: 42,
                  columnSpacing: 15,
                  horizontalMargin: 8,
                  headingRowColor: WidgetStatePropertyAll(
                    _silver.withAlpha(160),
                  ),
                  columns: const [
                    DataColumn(label: Text('Title')),
                    DataColumn(label: Text('Price')),
                    DataColumn(label: Text('Bids')),
                    DataColumn(label: Text('Approx. end')),
                    DataColumn(label: Text('Buy now')),
                  ],
                  rows: [
                    for (final row in run.listings)
                      DataRow(
                        cells: [
                          DataCell(
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 240),
                              child: Text(
                                row.title,
                                style: const TextStyle(
                                  color: _navy,
                                  decoration: TextDecoration.underline,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            onTap: () => _open(row.url),
                          ),
                          DataCell(Text(row.price)),
                          DataCell(Text(row.bids)),
                          DataCell(Text(row.ends)),
                          DataCell(Text(row.buyNow ? 'Yes' : '')),
                        ],
                      ),
                  ],
                ),
              )
            else
              _paragraph('The scraper found no listings on this page.'),
            if (_linkMessage case final message?) _paragraph(message),
          ] else if (!_running)
            _paragraph(
              'Run a scrape to load the first page of auction results.',
            ),
        ]);
      case _Tool.deals:
        final run = _run;
        if (run == null || run.listings.isEmpty) {
          return _pane([
            _paragraph(
              'Copy a review prompt for ChatGPT after a scrape returns listings.',
            ),
            _Button(
              'Open Goodwill Auctions',
              onPressed: () => _select(_Tool.auctions),
            ),
          ]);
        }
        return _pane([
          _paragraph(
            '${run.listings.length} listings from ${run.category.label}. Copy the list with a review prompt and paste it into ChatGPT with your budget and what you need.',
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _Button(
                'Copy for ChatGPT',
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: run.chatGptPrompt),
                  );
                  if (mounted) {
                    setState(
                      () => _copyMessage =
                          'Copied. Paste into ChatGPT to start the review.',
                    );
                  }
                },
              ),
              _Button(
                'Open ChatGPT',
                onPressed: () => _open(Uri.https('chatgpt.com', '')),
              ),
            ],
          ),
          if (_copyMessage case final message?) _paragraph(message),
          if (_linkMessage case final message?) _paragraph(message),
        ]);
      case _Tool.system:
        return _pane([
          _paragraph(
            widget.systemName ?? 'This monitor has no linked computer.',
          ),
          if (widget.systemStatus case final status?) _paragraph(status),
          if (widget.readings.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final reading in widget.readings)
                  Container(
                    constraints: const BoxConstraints(minWidth: 95),
                    padding: const EdgeInsets.all(8),
                    decoration: _bevel(inset: true, color: _silver),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          reading.label,
                          style: const TextStyle(fontSize: 10, color: _ink),
                        ),
                        Text(
                          '${reading.estimated ? '~' : ''}${reading.value}',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            )
          else if (widget.systemName != null)
            _paragraph('No system readings are available.'),
          if (widget.openSystem != null) ...[
            const SizedBox(height: 8),
            _Button('Device details', onPressed: widget.openSystem),
          ],
        ]);
      case _Tool.files:
        return _pane([
          if (widget.syncedFolder case final folder?) ...[
            _paragraph('Monitor sync folder'),
            SelectableText(folder),
            const SizedBox(height: 8),
            if (Theme.of(context).platform != TargetPlatform.android)
              _Button(
                'Open sync folder',
                onPressed: () => _open(Uri.directory(folder)),
              ),
            const SizedBox(height: 8),
          ],
          if (widget.fileServices.isEmpty)
            _paragraph('No File Browser address has been reported.')
          else
            for (final (name, uri) in widget.fileServices)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _Button(name, onPressed: () => _open(uri)),
              ),
          if (_linkMessage case final message?) _paragraph(message),
        ]);
    }
  }

  Widget _pane(List<Widget> contents) => ColoredBox(
    color: _white,
    child: SizedBox.expand(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: contents,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final current = _active;
      return Theme(
        data: ThemeData.light().copyWith(
          platform: Theme.of(context).platform,
          visualDensity: VisualDensity.compact,
          textTheme: ThemeData.light().textTheme.apply(fontFamily: 'Inter'),
        ),
        child: Material(
          color: _teal,
          textStyle: const TextStyle(
            color: _ink,
            fontSize: 13,
            fontFamily: 'Inter',
          ),
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: LayoutBuilder(
                        builder: (context, size) {
                          final rows = size.maxWidth >= 510
                              ? 6
                              : (size.maxHeight < 250 ? 2 : 3);
                          final columns = (_Tool.values.length / rows).ceil();
                          return Align(
                            alignment: Alignment.topLeft,
                            child: SizedBox(
                              width: (columns * 94.0 + 16)
                                  .clamp(0.0, size.maxWidth)
                                  .toDouble(),
                              child: GridView.builder(
                                primary: false,
                                padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: columns,
                                      mainAxisExtent: 70,
                                    ),
                                itemCount: _Tool.values.length,
                                itemBuilder: (context, i) {
                                  final row = i ~/ columns;
                                  final tool =
                                      _Tool.values[(i % columns) * rows + row];
                                  return InkWell(
                                    onTap: () => _select(tool),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        _ShortcutIcon(tool),
                                        const SizedBox(height: 3),
                                        Text(
                                          tool.label,
                                          textAlign: TextAlign.center,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: _white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            shadows: [
                                              Shadow(
                                                color: _ink,
                                                offset: Offset(1, 1),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    if (current != null)
                      Positioned.fill(
                        left: constraints.maxWidth >= 510 ? 102 : 10,
                        top: 10,
                        right: 10,
                        bottom: 10,
                        child: Container(
                          key: ValueKey('desktop-window-${current.name}'),
                          decoration: _bevel(color: _silver),
                          padding: const EdgeInsets.all(4),
                          child: Column(
                            children: [
                              ColoredBox(
                                color: _navy,
                                child: Row(
                                  children: [
                                    const SizedBox(width: 7),
                                    Icon(
                                      current.icon,
                                      size: 17,
                                      color: current.color,
                                    ),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(
                                        current.label,
                                        style: const TextStyle(
                                          color: _white,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    _Button(
                                      'Minimize',
                                      icon: Icons.remove,
                                      onPressed: () => _select(null),
                                    ),
                                    _Button(
                                      'Close',
                                      icon: Icons.close,
                                      onPressed: () =>
                                          _select(null, close: true),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 4),
                              Expanded(
                                child:
                                    current == _Tool.terminal &&
                                        widget.terminal != null
                                    ? widget.terminal!
                                    : _body(current),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (_startOpen)
                      Positioned(
                        bottom: 0,
                        left: 3,
                        top: 3,
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          child: Container(
                            width: 208,
                            decoration: _bevel(color: _silver),
                            padding: const EdgeInsets.all(4),
                            child: SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (final tool in _Tool.values)
                                    _Button(
                                      tool.label,
                                      onPressed: () => _select(tool),
                                    ),
                                  const SizedBox(height: 4),
                                  _Button(
                                    'Back to room',
                                    onPressed: widget.exit,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                decoration: _bevel(color: _silver),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                child: Row(
                  children: [
                    _Button(
                      'Start',
                      down: _startOpen,
                      onPressed: () => setState(() => _startOpen = !_startOpen),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final tool in _tasks)
                              Padding(
                                padding: const EdgeInsets.only(right: 3),
                                child: _Button(
                                  tool.label,
                                  down: current == tool,
                                  onPressed: () =>
                                      _select(current == tool ? null : tool),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    _Button(
                      'Back to room',
                      icon: Icons.exit_to_app,
                      onPressed: widget.exit,
                    ),
                    const SizedBox(width: 4),
                    const _Clock(),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

BoxDecoration _bevel({required Color color, bool inset = false}) =>
    BoxDecoration(
      color: color,
      border: Border(
        top: BorderSide(color: inset ? _edge : _white, width: 2),
        left: BorderSide(color: inset ? _edge : _white, width: 2),
        bottom: BorderSide(color: inset ? _white : _edge, width: 2),
        right: BorderSide(color: inset ? _white : _edge, width: 2),
      ),
    );

class _ShortcutIcon extends StatelessWidget {
  const _ShortcutIcon(this.tool);
  final _Tool tool;
  @override
  Widget build(BuildContext context) => Container(
    width: 34,
    height: 30,
    decoration: _bevel(color: _navy),
    child: Icon(tool.icon, color: tool.color, size: 20),
  );
}

class _Button extends StatelessWidget {
  const _Button(this.label, {this.onPressed, this.icon, this.down = false});
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool down;

  @override
  Widget build(BuildContext context) {
    final ink = onPressed == null ? _edge : _ink;
    return Tooltip(
      message: icon == null ? '' : label,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        label: icon == null ? null : label,
        child: InkWell(
          onTap: onPressed,
          child: Container(
            decoration: _bevel(color: _silver, inset: down),
            padding: EdgeInsets.symmetric(
              horizontal: icon == null ? 8 : 4,
              vertical: 4,
            ),
            constraints: const BoxConstraints(minHeight: 32, minWidth: 28),

            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: icon == null
                  ? Text(
                      label,
                      style: TextStyle(
                        color: ink,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    )
                  : Icon(icon, color: ink, size: 16),
            ),
          ),
        ),
      ),
    );
  }
}

class _Clock extends StatefulWidget {
  const _Clock();

  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> with WidgetsBindingObserver {
  Timer? _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tick();
  }

  void _tick() {
    _timer?.cancel();
    _now = DateTime.now();
    _timer = Timer(Duration(seconds: 60 - _now.second), () => setState(_tick));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(_tick);
    } else {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
    decoration: _bevel(color: _silver, inset: true),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
    child: Text(
      MaterialLocalizations.of(context)
          .formatTimeOfDay(TimeOfDay.fromDateTime(_now)),
      style: const TextStyle(fontSize: 12, color: _ink),
    ),
  );
}
