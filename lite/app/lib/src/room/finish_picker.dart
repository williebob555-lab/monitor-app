import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../theme.dart';
import 'pixels.dart';

Future<({String finish, bool bothWalls})?> pickFinish(
  BuildContext context, {
  required bool floor,
  required String current,
  required String title,
}) => showModalBottomSheet<({String finish, bool bothWalls})>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) =>
      _FinishPicker(floor: floor, current: current, title: title),
);

class _FinishPicker extends StatefulWidget {
  const _FinishPicker({
    required this.floor,
    required this.current,
    required this.title,
  });

  final bool floor;
  final String current;
  final String title;

  @override
  State<_FinishPicker> createState() => _FinishPickerState();
}

class _FinishPickerState extends State<_FinishPicker> {
  late final _patterns = Textures.loadAll();
  Map<String, String> get _options =>
      widget.floor ? floorFinishes : wallFinishes;
  late String _selected = _options.containsKey(widget.current)
      ? widget.current
      : _options.keys.first;
  bool _bothWalls = false;

  Widget _sample(String id) => CustomPaint(
    painter: _FinishSample(
      widget.floor ? Textures.floor(id) : Textures.wall(id),
      MediaQuery.devicePixelRatioOf(context),
    ),
    child: const SizedBox.expand(),
  );

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
    child: SafeArea(
      top: false,
      child: FutureBuilder<void>(
        future: _patterns,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Text(widget.title, style: pixelTitle),
            ),
            Flexible(
              child: CustomScrollView(
                shrinkWrap: true,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    sliver: SliverToBoxAdapter(
                      child: Semantics(
                        label: 'Finish preview: ${_options[_selected]}',
                        child: SizedBox(
                          height: 86,
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              border: panelBorder,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: _sample(_selected),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    sliver: SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 142,
                            mainAxisExtent: 104,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                          ),
                      delegate: SliverChildListDelegate([
                        for (final entry in _options.entries)
                          _swatch(entry.key, entry.value),
                      ]),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: C.edge),
            if (!widget.floor)
              CheckboxListTile(
                title: const Text('Both walls'),
                value: _bothWalls,
                onChanged: (value) =>
                    setState(() => _bothWalls = value ?? false),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: _selected != widget.current || _bothWalls
                        ? () => Navigator.pop(context, (
                            finish: _selected,
                            bothWalls: _bothWalls,
                          ))
                        : null,
                    child: const Text('Apply finish'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _swatch(String id, String name) {
    final selected = _selected == id;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: C.bg,
        shape: Border.all(color: selected ? C.focus : C.edge, width: 2),
        child: InkWell(
          onTap: () => setState(() => _selected = id),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _sample(id)),
                const SizedBox(height: 6),
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: pixelLabel.copyWith(
                    color: selected ? C.text : C.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FinishSample extends CustomPainter {
  const _FinishSample(this.image, this.pixelRatio);

  final ui.Image? image;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final texture = image;
    final pixel = (2 * pixelRatio).round() / pixelRatio;
    canvas.drawRect(
      Offset.zero & size,
      texture == null ? fill(C.raised) : Textures.tiled(texture, pixel),
    );
  }

  @override
  bool shouldRepaint(_FinishSample old) =>
      old.image != image || old.pixelRatio != pixelRatio;
}
