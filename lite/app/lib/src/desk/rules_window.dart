import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../state.dart';
import 'desktop.dart';
import 'icons.dart';
import 'retro.dart';

typedef _Block = Map<String, dynamic>;
typedef _Move = ({_Block item, List? from, bool action});

DeskApp rulesApp(AppState app) => DeskApp(
  id: 'rules',
  title: 'Rules',
  icon: DeskIcon.events,
  size: const Size(595, 392),
  build: (desk, win) => _Rules(app, desk, key: ValueKey(app.folder.root)),
);

class _Rules extends StatefulWidget {
  const _Rules(this.app, this.desk, {super.key});
  final AppState app;
  final DeskState desk;
  @override
  State<_Rules> createState() => _RulesState();
}

String _describe(Map w) => switch (w['type']) {
  'logic' => describeLogic(w['expr'] as Map),
  'value' => describeLogic(w),
  'event' => 'Event ${w['event']}',
  'offline' => 'Offline for ${w['for'] ?? 600} s',
  _ => 'Unusual reading',
};
String _action(Map a) => switch (a['type']) {
  'control' =>
    'Request ${a['target']} via ${a['host']} / ${a['key']} = ${a['value']}',
  'notify' => 'Notify ${a['on'] ?? "all devices"}: ${a['text'] ?? "reason"}',
  _ => 'Annotate history',
};

class _RulesState extends State<_Rules> {
  AppState get app => widget.app;
  DeskState get desk => widget.desk;
  String get root => app.folder.root;
  late RuleSet rules = RuleSet.load(root);
  Rule? original;
  _Block? expr;
  List actions = [];
  Map<String, List<String>> scope = {};
  final name = TextEditingController(),
      hold = TextEditingController(),
      cooldown = TextEditingController();
  String error = '';
  @override
  void dispose() {
    camera.dispose();
    name.dispose();
    hold.dispose();
    cooldown.dispose();
    super.dispose();
  }

  String get target => scope.isEmpty
      ? 'All devices and things'
      : scope.entries
            .map(
              (e) =>
                  '${e.key}: ${e.value.map((id) => app.names[id] ?? id).join(", ")}',
            )
            .join(' / ');

  void edit([Rule? r]) {
    owner = null;
    selected = null;
    timing = false;
    original = r;
    error = '';
    name.text = r?.name ?? '';
    hold.text = '${r?.when["for"] ?? 0}';
    cooldown.text = '${r?.cooldown ?? 3600}';
    scope =
        r?.scope ??
        {
          'devices': [app.host.id],
        };
    expr = r == null
        ? {'type': 'and', 'children': []}
        : r.trigger == 'logic'
        ? jsonDecode(jsonEncode(r.when['expr']))
        : {
            'type': 'and',
            'children': [Map<String, dynamic>.from(r.when)..remove('for')],
          };
    if (expr!['type'] == 'value') {
      expr = {
        'type': 'and',
        'children': [expr!],
      };
    }
    arrange();
    actions = r == null ? [] : jsonDecode(jsonEncode(r.then));
    setState(() {});
  }

  Future<void> save(Rule rule, Rule? before) async {
    final problems = validateRule(rule.toJson());
    if (problems.isNotEmpty) {
      setState(() => error = problems.join(' '));
      return;
    }
    if (rule.enabled) {
      final text = [
        rule.name,
        _describe(rule.when),
        'Scope: ${rule.scope.isEmpty ? "All" : rule.scope}',
        'Hold: ${rule.when["for"] ?? 0} s / Cooldown: ${rule.cooldown} s',
        ...rule.then.map(_action),
        'This applies to the shared folder.',
      ].join('\n');
      if (await desk.message(
                'Enable this rule?',
                text,
                buttons: ['Cancel', 'Enable'],
              ) !=
              'Enable' ||
          !mounted) {
        return;
      }
    }
    try {
      final latest = RuleSet.load(root);
      final prior = latest.rules.where((e) => e.id == rule.id).firstOrNull;
      if (!app.folder.exists ||
          latest.problems.containsKey('${rule.id}.json') ||
          jsonEncode(prior?.toJson()) != jsonEncode(before?.toJson())) {
        setState(
          () => error = 'The folder or rule changed. Reload before saving.',
        );
        return;
      }
      RuleSet.save(root, rule);
      setState(() {
        rules = RuleSet.load(root);
        expr = null;
        error = '';
      });
    } catch (_) {
      setState(() => error = 'Could not save to the Monitor folder.');
    }
  }

  void submit() {
    final seconds = int.tryParse(hold.text),
        delay = int.tryParse(cooldown.text);
    if (name.text.trim().isEmpty || seconds == null || delay == null) {
      setState(() => error = 'Enter a name and whole seconds for both timers.');
      return;
    }
    final r = original;
    save(
      Rule(
        id: r?.id ?? 'logic-${DateTime.now().microsecondsSinceEpoch}',
        name: name.text.trim(),
        enabled: false,
        scope: scope,
        cooldown: delay,
        extra: r?.extra,
        when: {
          if (r?.trigger == 'logic') ...r!.when,
          'type': 'logic',
          'expr': expr,
          'for': seconds,
        },
        then: actions.cast<Map<String, Object?>>(),
      ),
      r,
    );
  }

  Future<T?> pick<T>(String title, List<(T, String)> choices) => desk.dialog<T>(
    title,
    (done) => SizedBox(
      width: math.min(300, desk.size.width - 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (choices.isEmpty) const RText('No available choices.'),
          for (final (v, label) in choices)
            RButton(
              height: null,
              padding: const EdgeInsets.all(6),
              onPressed: () => done(v),
              child: Align(
                alignment: Alignment.centerLeft,
                child: RText(label, maxLines: null),
              ),
            ),
        ],
      ),
    ),
  );

  Future<void> chooseScope() async {
    final value = await pick<Map<String, List<String>>>('Apply to', [
      (<String, List<String>>{}, 'All devices and things'),
      for (final e in app.names.entries)
        (
          {
            app.things.containsKey(e.key) ? 'things' : 'devices': [e.key],
          },
          '${e.value} / ${e.key}',
        ),
      for (final type in [
        'windows',
        'linux',
        'android',
        'thing:ups',
        'thing:disk',
        'thing:container',
      ])
        (
          {
            'types': [type],
          },
          'All $type',
        ),
    ]);
    if (mounted && value != null) setState(() => scope = value);
  }

  Future<String?> input(String title, String initial) async {
    final c = TextEditingController(text: initial);
    final value = await desk.dialog<String>(
      title,
      (done) => SizedBox(
        width: math.min(260, desk.size.width - 14),
        child: Column(
          children: [
            RTextBox(c, autofocus: true, onSubmitted: done),
            RButton.text('OK', onPressed: () => done(c.text.trim())),
          ],
        ),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      c.dispose();
    });
    return value;
  }

  Future<_Block?> comparison([_Block? old]) async {
    final fields = <String>{
      'cpu.pct',
      'mem.pct',
      'disk.pct',
      'battery.pct',
      'battery.charging',
      'net.rxBps',
      'net.txBps',
      for (final r in [
        ...app.reports.values,
        ...app.things.values.map((t) => t.report),
      ])
        ...r.flatten().keys,
    };
    final path = TextEditingController(text: old?['path'] ?? 'cpu.pct');
    final value = TextEditingController(
      text: old == null ? '' : jsonEncode(old['value']),
    );
    String op = old?['op'] ?? '>';
    final result = await desk.dialog<_Block>(
      'Compare a reading',
      (done) => StatefulBuilder(
        builder: (context, update) => SizedBox(
          width: math.min(296, desk.size.width - 14),
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const RText('Field path'),
                Row(
                  children: [
                    Expanded(
                      child: RTextBox(path, key: const ValueKey('field-path')),
                    ),
                    RButton.text(
                      'Browse...',
                      onPressed: () async {
                        final selected = await pick<String>('Reported fields', [
                          for (final k in fields) (k, k),
                        ]);
                        if (selected != null) path.text = selected;
                      },
                    ),
                  ],
                ),
                Wrap(
                  children: [
                    for (final o in ['<', '<=', '==', '!=', '>=', '>'])
                      RButton(
                        width: 34,
                        down: op == o,
                        onPressed: () => update(() => op = o),
                        child: RText(o),
                      ),
                  ],
                ),
                const RText(
                  'Value (number, true, false or text)',
                  maxLines: null,
                ),
                RTextBox(value, key: const ValueKey('threshold')),
                RButton.text(
                  'Add / Apply',
                  onPressed: () {
                    final v = value.text.trim();
                    Object? parsed;
                    try {
                      parsed = jsonDecode(v);
                    } catch (_) {
                      parsed = v;
                    }
                    done(<String, dynamic>{
                      ...?old,
                      'type': 'value',
                      'path': path.text.trim(),
                      'op': op,
                      'value': parsed,
                    });
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      path.dispose();
      value.dispose();
    });
    return result;
  }

  Future<_Block?> make(String type) async {
    if (type == 'value') return comparison();
    if (type == 'notify') {
      final msg = await input('Notification (blank uses reason)', '');
      if (msg == null) return null;
      return {'type': type, if (msg.isNotEmpty) 'text': msg};
    }
    if (type == 'control') {
      final choices = <(_Block, String)>[];
      for (final r in [
        ...app.reports.values,
        ...app.things.values.map((t) => t.report),
      ]) {
        if (app.statusOf(r.id)?.fresh != true) continue;
        for (final c in r.controls) {
          if (c.confirm != null || c.key.contains('update')) continue;
          for (final option in c.options) {
            choices.add((
              {
                'type': 'control',
                'host': app.things[r.id]?.host ?? r.id,
                'target': r.id,
                'key': c.key,
                'value': option,
              },
              '${r.name} / ${c.label} = $option',
            ));
          }
        }
      }
      return pick<_Block>('Request a declared setting', choices);
    }
    return {'type': type, if (type != 'annotate') 'children': []};
  }

  bool contains(_Block node, List list) =>
      node['children'] == list ||
      (node['children'] as List? ?? []).any((child) => contains(child, list));

  Future<void> insert(_Move move, List list, int index) async {
    final item = move.from == null ? await make(move.item['type']) : move.item;
    if (item == null || !mounted) return;
    setState(() {
      if (!move.action && move.from != list) {
        bool locked(_Block node, int depth) {
          final children = node['children'] as List?;
          if (children == null) return false;
          if (children == list) {
            return depth >= 8 || node['type'] == 'not' && children.isNotEmpty;
          }
          return children.any((child) => locked(child, depth + 1));
        }

        if (locked(expr!, 1)) {
          error = 'This group is full. Select another group.';
          return;
        }
      }
      if (item['type'] == 'notify' &&
          move.from == null &&
          actions.any((a) => a['type'] == 'notify')) {
        error = 'One notification per rule. Edit its message instead.';
        return;
      }
      if (move.from == list && list.indexOf(item) < index) index--;
      move.from?.remove(item);
      list.insert(index, item);
      selected = item;
      owner = list;
      timing = false;
      arrange();
      error = '';
    });
  }

  Widget link(String text, VoidCallback tap, {bool strong = false}) =>
      Semantics(
        button: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: tap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
              child: RText(text, maxLines: null, bold: strong, color: W.navy),
            ),
          ),
        ),
      );
  final camera = TransformationController();
  final board = GlobalKey();
  _Block? selected;
  List? owner;
  bool timing = false;

  void select(_Block item, List? list) {
    setState(() {
      selected = item;
      owner = list;
      timing = false;
      error = '';
    });
  }

  void fit() {
    final render = board.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return;
    final size = render.size;
    final scale = math
        .min(1.0, math.min(view.width / size.width, view.height / size.height))
        .clamp(.25, 1.0);
    camera.value = Matrix4.identity()
      ..translateByDouble(
        (view.width - size.width * scale) / 2,
        (view.height - size.height * scale) / 2,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  Size view = Size.zero;
  void arrange() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) fit();
  });

  String title(_Block item) => switch (item['type']) {
    'and' => 'AND',
    'or' => 'OR',
    'not' => 'NOT',
    'value' => 'Compare',
    'annotate' => 'History',
    'notify' => 'Notify',
    'control' => 'Request',
    _ => 'Start',
  };
  String value(_Block item) => switch (item['type']) {
    'and' => 'All',
    'or' => 'Any',
    'not' => 'Invert',
    'value' => '${item["op"]} ${jsonEncode(item["value"])}',
    'annotate' => 'Add note',
    'notify' => item['text'] ?? 'Reason',
    'control' => '${item["value"]}',
    _ => '',
  };
  String fieldName(_Block item) =>
      const {
        'cpu.pct': 'CPU %',
        'mem.pct': 'RAM %',
        'battery.charging': 'Charging',
        'battery.pct': 'Battery %',
        'disk.pct': 'Disk %',
      }[item['path']] ??
      item['path'] ??
      title(item);
  Color band(_Block item) => switch (item['type']) {
    'value' => W.navy,
    'and' || 'or' || 'not' => const Color(0xffaf5000),
    'control' => const Color(0xff800040),
    'notify' || 'annotate' => const Color(0xff267600),
    _ => const Color(0xff006000),
  };
  DeskIcon icon(_Block item) => switch (item['type']) {
    'value' =>
      item['path']?.toString().startsWith('battery') == true
          ? DeskIcon.power
          : DeskIcon.tasks,
    'notify' => DeskIcon.audio,
    'annotate' => DeskIcon.file,
    'control' => DeskIcon.settings,
    _ => DeskIcon.network,
  };

  Widget tile(_Block item, {bool small = false}) {
    final logic = item['children'] != null;
    final color = band(item);
    final face = SizedBox(
      width: small
          ? 56
          : logic
          ? 62
          : 80,
      height: small ? 43 : 58,
      child: Bevelled(
        bevel: Bevel.raised,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: color,
              padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 3),
              child: RText(
                small ? title(item) : fieldName(item),
                align: TextAlign.center,
                color: W.white,
              ),
            ),
            Expanded(
              child: Center(
                child: logic
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PixelArt(switch (item['type']) {
                            'and' => const [
                              'kkk....',
                              'k..k...',
                              'kk..k..',
                              'k...kkk',
                              'kk..k..',
                              'k..k...',
                              'kkk....',
                            ],
                            'or' => const [
                              'kkk....',
                              '.k.kk..',
                              '..k..k.',
                              '..k...k',
                              '..k..k.',
                              '.k.kk..',
                              'kkk....',
                            ],
                            _ => const [
                              'k......',
                              'kk.....',
                              'k.kk.k.',
                              'k...k.k',
                              'k.kk.k.',
                              'kk.....',
                              'k......',
                            ],
                          }, scale: 1),
                          const SizedBox(width: 4),
                          RText(value(item)),
                        ],
                      )
                    : DeskIconView(icon(item)),
              ),
            ),
            if (!small)
              Row(
                children: [
                  const SizedBox(width: 4),
                  Expanded(
                    child: Bevelled(
                      bevel: Bevel.thinSunken,
                      fill: W.light,
                      padding: const EdgeInsets.all(2),
                      child: RText(
                        logic ? '${item["children"].length} in' : value(item),
                        align: TextAlign.center,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
              ),
          ],
        ),
      ),
    );
    return CustomPaint(foregroundPainter: _Couplers(small), child: face);
  }

  Future<void> preview() async {
    final problem = logicProblem(expr);
    if (problem != null) {
      await desk.message('Check conditions', problem);
      return;
    }
    final draft = Rule(
      id: 'preview',
      name: name.text,
      when: {'type': 'logic', 'expr': expr},
      scope: scope,
      then: [],
    );
    final lines = <String>[];
    for (final r in [
      ...app.reports.values,
      ...app.things.values.map((t) => t.report),
    ]) {
      if (!draft.covers(
        r.id,
        r.isThing ? 'thing:${r.node?.type ?? "thing"}' : r.kind,
        isThing: r.isThing,
      )) {
        continue;
      }
      final now = DateTime.now();
      final ok = logicReportCurrent(r, now) ? matchLogic(r, expr!) : null;
      lines.add(
        '${r.name}: ${switch (ok) {
          true => "Match",
          false => "No match",
          null => "Unknown or stale",
        }}',
      );
    }
    await desk.message(
      'Test conditions',
      [
        describeLogic(expr!),
        '',
        if (lines.isEmpty) 'No device in scope has a report.',
        ...lines,
        '',
        'Current values only. Timers ignored. No actions sent.',
      ].join('\n'),
    );
  }

  Widget draggable(_Move data, Widget child, VoidCallback tap) {
    return Draggable<_Move>(
      data: data,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: IgnorePointer(
        child: Transform.translate(
          offset: const Offset(8, 8),
          child: tile(data.item, small: true),
        ),
      ),
      childWhenDragging: Opacity(opacity: .35, child: child),
      child: Semantics(
        button: true,
        label: title(data.item),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: tap,
          child: child,
        ),
      ),
    );
  }

  Widget socket(List list, int index, bool action, Widget child) =>
      DragTarget<_Move>(
        onWillAcceptWithDetails: (d) =>
            d.data.action == action && !contains(d.data.item, list),
        onAcceptWithDetails: (d) => insert(d.data, list, index),
        builder: (_, over, _) => Container(
          decoration: BoxDecoration(
            border: Border.all(
              width: 2,
              color: over.isEmpty ? const Color(0x00000000) : W.navy,
            ),
          ),
          child: child,
        ),
      );

  Widget block(_Block item, List? list, int index, bool action) {
    final child = Container(
      key: ObjectKey(item),
      padding: const EdgeInsets.all(1),
      decoration: BoxDecoration(
        border: Border.all(color: selected == item ? W.navy : W.white),
      ),
      child: tile(item),
    );
    if (list == null) {
      return GestureDetector(onTap: () => select(item, null), child: child);
    }
    return socket(
      list,
      index,
      action,
      draggable(
        (item: item, from: list, action: action),
        child,
        () => select(item, list),
      ),
    );
  }

  Widget wire([double width = 12]) =>
      Container(width: width, height: 2, color: W.shadow);
  Widget end(List list, bool action) => socket(
    list,
    list.length,
    action,
    GestureDetector(
      onTap: () => add(action ? 'notify' : 'value', list),
      child: Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: W.light,
          border: Border.all(color: W.shadow),
        ),
        child: const RText('+', bold: true, color: W.navy),
      ),
    ),
  );

  Widget branch(_Block item, List? parent, int i) {
    final list = item['children'] as List;
    final count =
        list.length + (item['type'] == 'not' && list.isNotEmpty ? 0 : 1);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        block(item, parent, i, false),
        wire(8),
        IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = 0; j < count; j++)
                CustomPaint(
                  painter: _Junction(j == 0, j == count - 1),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 4,
                      horizontal: 12,
                    ),
                    child: Row(
                      children: [
                        if (j == list.length)
                          end(list, false)
                        else if (list[j]['children'] != null)
                          branch(list[j], list, j)
                        else
                          block(list[j], list, j, false),
                        Expanded(child: wire()),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        wire(8),
      ],
    );
  }

  Widget chain() => Padding(
    key: board,
    padding: const EdgeInsets.all(16),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          key: const ValueKey('preview-rule'),
          onTap: preview,
          child: const Bevelled(
            bevel: Bevel.raised,
            padding: EdgeInsets.all(6),
            child: PixelArt([
              'L.......',
              'LL......',
              'LLLL....',
              'LLLLLL..',
              'LLLLLLLL',
              'LLLLLL..',
              'LLLL....',
              'LL......',
              'L.......',
            ], scale: 2),
          ),
        ),
        wire(),
        branch(expr!, null, 0),
        const PixelArt([
          '.....k..',
          '.....kk.',
          'kkkkkkkk',
          '.....kk.',
          '.....k..',
        ]),
        wire(),
        for (final (i, b) in actions.cast<_Block>().indexed) ...[
          block(b, actions, i, true),
          wire(3),
        ],
        end(actions, true),
      ],
    ),
  );

  void add(String type, List list) {
    final action = list == actions;
    if (!action &&
        list.isNotEmpty &&
        (selected?['type'] == 'not' && selected?['children'] == list)) {
      setState(
        () => error =
            'NOT has one input. Select its parent group to add another test.',
      );
      return;
    }
    insert(
      (item: <String, dynamic>{'type': type}, from: null, action: action),
      list,
      list.length,
    );
  }

  Widget palette(String type) {
    final action = const {'notify', 'annotate', 'control'}.contains(type);
    final item = <String, dynamic>{
      'type': type,
      if (!action && type != 'value') 'children': [],
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: KeyedSubtree(
        key: ValueKey('tray-$type'),
        child: draggable(
          (item: item, from: null, action: action),
          tile(item, small: true),
          () {
            final list = action
                ? actions
                : selected?['children'] ??
                      (owner != actions ? owner : null) ??
                      expr!['children'];
            add(type, list);
          },
        ),
      ),
    );
  }

  Future<void> configure(_Block b) async {
    if (b['type'] == 'notify') {
      final text = await input('Notification', b['text'] ?? '');
      if (mounted && text != null) {
        setState(() {
          if (text.isEmpty) {
            b.remove('text');
          } else {
            b['text'] = text;
          }
        });
      }
    } else {
      final next = b['type'] == 'value'
          ? await comparison(b)
          : await make('control');
      if (mounted && next != null) setState(() => b.addAll(next));
    }
  }

  Widget inspector() {
    final item = selected;
    if (timing) {
      return Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const RText('Hold (s)'),
          RTextBox(hold, width: 48),
          const RText('Cooldown (s)'),
          RTextBox(cooldown, width: 48),
          RButton.text(
            'Done',
            width: 38,
            onPressed: () => setState(() => timing = false),
          ),
        ],
      );
    }
    if (item == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 6),
        child: RText(
          'Drag a block to a + or tap to add. Select a block to edit.',
          maxLines: null,
        ),
      );
    }
    final list = owner;
    return Wrap(
      spacing: 3,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (item['children'] != null)
          for (final t in ['and', 'or', 'not'])
            RButton(
              width: 38,
              padding: EdgeInsets.zero,
              down: item['type'] == t,
              onPressed: () => setState(() => item['type'] = t),
              child: RText(t.toUpperCase()),
            )
        else ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: RText(
              item['type'] == 'value' ? describeLogic(item) : _action(item),
              maxLines: 2,
            ),
          ),
          if (item['type'] != 'annotate')
            RButton.text('Edit', width: 38, onPressed: () => configure(item)),
        ],
        if (list != null) ...[
          for (final n in [-1, 1])
            if (list.indexOf(item) + n >= 0 &&
                list.indexOf(item) + n < list.length)
              RButton.text(
                n < 0 ? 'Earlier' : 'Later',
                width: 48,
                onPressed: () => setState(() {
                  final pos = list.indexOf(item);
                  list.removeAt(pos);
                  list.insert(pos + n, item);
                }),
              ),
          RButton.text(
            'Remove',
            width: 52,
            onPressed: () => setState(() {
              list.remove(item);
              selected = null;
              owner = null;
              arrange();
            }),
          ),
        ],
      ],
    );
  }

  Widget editor() => LayoutBuilder(
    builder: (context, box) {
      final compact = box.maxWidth < 390;
      final parts = <Widget>[
        Row(
          children: [
            const RText(' Name  '),
            Expanded(child: RTextBox(name, key: const ValueKey('Rule name'))),
            RButton.text('Save off', width: 58, onPressed: submit),
            RButton.text(
              'Cancel',
              width: 48,
              onPressed: () => setState(() {
                expr = null;
                error = '';
              }),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: RButton(
                onPressed: chooseScope,
                child: RText('On  $target'),
              ),
            ),
            RButton.text(
              'Timing...',
              width: 58,
              onPressed: () => setState(() => timing = !timing),
            ),
            RButton.text('Fit', width: 32, onPressed: fit),
            if (!compact)
              RButton.text(
                '1:1',
                width: 32,
                onPressed: () => camera.value = Matrix4.identity(),
              ),
          ],
        ),
        RField(
          child: LayoutBuilder(
            builder: (context, c) {
              if (view != c.biggest) {
                view = c.biggest;
                arrange();
              }
              return InteractiveViewer(
                transformationController: camera,
                constrained: false,
                boundaryMargin: const EdgeInsets.all(double.infinity),
                minScale: .20,
                maxScale: 2,
                child: chain(),
              );
            },
          ),
        ),
        inspector(),
        const Groove(),
        Wrap(
          children: [
            for (final t in [
              'value',
              'and',
              'or',
              'not',
              'notify',
              'annotate',
              'control',
            ])
              palette(t),
          ],
        ),
        const SizedBox(height: 4),
        Bevelled(
          bevel: Bevel.thinSunken,
          padding: const EdgeInsets.all(3),
          child: RText(
            error.isEmpty
                ? 'Off until enabled   /   Hold ${hold.text}s   /   Cooldown ${cooldown.text}s'
                : error,
            color: error.isEmpty ? W.dark : const Color(0xff800000),
            maxLines: error.isEmpty ? 1 : null,
          ),
        ),
      ];
      final short =
          box.maxHeight < 315 || box.maxWidth < 280 || error.isNotEmpty;
      final content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, w) in parts.indexed)
            if (i == 2)
              short ? SizedBox(height: 160, child: w) : Expanded(child: w)
            else
              w,
        ],
      );
      return short ? SingleChildScrollView(child: content) : content;
    },
  );

  Widget table() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        spacing: 4,
        children: [
          RButton.text('New rule', onPressed: () => edit()),
          RButton.text(
            'Reload',
            onPressed: () => setState(() {
              rules = RuleSet.load(root);
              error = '';
            }),
          ),
        ],
      ),
      const SizedBox(height: 8),
      for (final p in rules.problems.entries)
        RText('${p.key}: ${p.value.join(" ")}', maxLines: null),
      if (rules.rules.isEmpty) const RText('No rules saved.'),
      LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 400;
          return RField(
            child: Column(
              children: [
                if (wide)
                  const ColoredBox(
                    color: W.light,
                    child: Padding(
                      padding: EdgeInsets.all(5),
                      child: Row(
                        children: [
                          SizedBox(width: 40, child: RText('State')),
                          Expanded(flex: 3, child: RText('Rule')),
                          Expanded(flex: 5, child: RText('If')),
                          Expanded(flex: 4, child: RText('Then')),
                        ],
                      ),
                    ),
                  ),
                for (final r in rules.rules)
                  Container(
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: W.light)),
                    ),
                    padding: const EdgeInsets.symmetric(
                      vertical: 7,
                      horizontal: 4,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            RButton.text(
                              r.enabled ? 'On' : 'Off',
                              width: 36,
                              onPressed: () => save(
                                Rule.parse({
                                  ...r.toJson(),
                                  'enabled': !r.enabled,
                                }).$1!,
                                r,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              flex: 3,
                              child: link(
                                r.name,
                                () =>
                                    r.trigger == 'logic' || r.trigger == 'value'
                                    ? edit(r)
                                    : desk.message(
                                        r.name,
                                        '${_describe(r.when)}\nOpen Setup to edit this trigger.',
                                      ),
                                strong: true,
                              ),
                            ),
                            if (wide) ...[
                              Expanded(
                                flex: 5,
                                child: RText(_describe(r.when), maxLines: null),
                              ),
                              Expanded(
                                flex: 4,
                                child: RText(
                                  r.then.map(_action).join('\n'),
                                  maxLines: null,
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (!wide) ...[
                          RText('If  ${_describe(r.when)}', maxLines: null),
                          RText(
                            'Then  ${r.then.map(_action).join(" / ")}',
                            maxLines: null,
                          ),
                        ],
                        const SizedBox(height: 4),
                        RText(
                          '${r.scope.isEmpty ? "All" : r.scope.values.expand((v) => v).map((k) => app.names[k] ?? k).join(", ")}    Hold ${r.when["for"] ?? (r.trigger == "offline" ? 600 : 0)}s    Cooldown ${r.cooldown}s',
                          color: const Color(0xff505050),
                          maxLines: null,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(4),
    child: expr != null
        ? editor()
        : RScroll(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                table(),
                if (error.isNotEmpty)
                  RText(error, maxLines: null, color: const Color(0xff800000)),
              ],
            ),
          ),
  );
}

class _Junction extends CustomPainter {
  const _Junction(this.first, this.last);
  final bool first, last;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = W.shadow
      ..strokeWidth = 2
      ..isAntiAlias = false;
    final y = size.height / 2;
    for (final x in [1.0, size.width - 1]) {
      canvas.drawLine(
        Offset(x, first ? y : 0),
        Offset(x, last ? y : size.height),
        p,
      );
      canvas.drawLine(
        Offset(x, y),
        Offset(x == 1 ? 12 : size.width - 12, y),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_Junction old) => first != old.first || last != old.last;
}

class _Couplers extends CustomPainter {
  const _Couplers(this.small);
  final bool small;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..isAntiAlias = false;
    final y = size.height / 2;
    for (final x in [0.0, size.width]) {
      final w = small ? 3.0 : 6.0;
      canvas.drawRect(
        Rect.fromLTRB(x - w, y - 4, x + w, y + 4),
        p..color = W.shadow,
      );
      canvas.drawRect(
        Rect.fromLTRB(x - w, y - 4, x + w - 1, y + 3),
        p..color = W.white,
      );
      canvas.drawRect(
        Rect.fromLTRB(x - w + 1, y - 3, x + w - 1, y + 3),
        p..color = const Color(0xff688989),
      );
      canvas.drawLine(Offset(x, y - 3), Offset(x, y + 3), p..color = W.dark);
    }
  }

  @override
  bool shouldRepaint(_Couplers old) => small != old.small;
}
