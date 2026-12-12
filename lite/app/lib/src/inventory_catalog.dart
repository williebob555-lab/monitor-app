import 'package:monitor_core/monitor_core.dart';

enum InventoryOrder {
  name('Name A–Z'),
  reverse('Name Z–A'),
  recentlyUpdated('Recently updated'),
  kind('Kind');

  const InventoryOrder(this.label);
  final String label;
}

Map<String, Object>? _inventoryPower(Object? raw) {
  if (raw is! Map) return null;
  final values = <String, Object>{
    for (final name in ['v', 'vMin', 'a'])
      if (raw[name] case final num value when value.isFinite && value > 0)
        name: value,
    if (raw['polarity'] case final String value when value.isNotEmpty)
      'polarity': value,
  };
  return values.isEmpty ? null : values;
}

class InventoryPort {
  InventoryPort(this.raw)
    : port = Port(
        (raw['label'] as String?) ?? '${raw['id'] ?? raw['kind']}',
        raw['kind'] as String,
        gender: raw['gender'] is String ? raw['gender'] as String : null,
        dir: raw['dir'] is String ? raw['dir'] as String : 'both',
        signals: raw['signals'] is List
            ? (raw['signals'] as List).whereType<String>().toList()
            : null,
        power: _inventoryPower(raw['power']),
      );
  final Map<String, Object?> raw;
  final Port port;
  String? get end => switch (raw['end']) {
    'a' => 'A',
    'b' => 'B',
    _ => null,
  };
  bool get declaredDirection =>
      const {'in', 'out', 'both'}.contains(raw['dir']);
}

Iterable<InventoryPort> inventoryPorts(Item item) => [
  for (final p in item.ports)
    if (p['kind'] is String && (p['kind'] as String).trim().isNotEmpty)
      InventoryPort({
        ...p,
        if (p['label'] is! String) 'label': '${p['id'] ?? p['kind']}',
      }),
];

String inventoryLabel(String value) => value.isEmpty
    ? value
    : '${value[0].toUpperCase()}${value.substring(1).replaceAll(RegExp(r'[._-]'), ' ')}';

String connectorLabel(Library library, String id) =>
    library.connectors[id]?.label ?? id;

String portDirection(String dir) => switch (dir) {
  'in' => 'Input',
  'out' => 'Output',
  'both' => 'Both',
  _ => 'Unspecified',
};

class PortNeed {
  const PortNeed(this.connector, {this.dir, this.end});
  final String connector;
  final String? dir, end;
  bool matches(InventoryPort p) =>
      p.port.connector.toLowerCase() == connector.toLowerCase() &&
      (dir == null ||
          (p.declaredDirection &&
              (p.port.dir == dir || p.port.dir == 'both'))) &&
      (end == null || p.end == end);

  String label(Library library) => [
    connectorLabel(library, connector),
    if (dir != null) portDirection(dir!),
    if (end != null) 'End $end',
  ].join(' · ');
}

/// Distinct requirements consume distinct connectors, including repeated
/// requirements for two or more sockets of the same type.
bool hasInventoryPorts(Item item, List<PortNeed> needs) {
  if (needs.isEmpty) return true;
  final ports = inventoryPorts(item).toList();
  if (needs.length > ports.length) return false;
  final assigned = List<int?>.filled(ports.length, null);
  bool assign(int need, Set<int> visited) {
    for (var i = 0; i < ports.length; i++) {
      if (!needs[need].matches(ports[i]) || !visited.add(i)) continue;
      final prior = assigned[i];
      if (prior == null || assign(prior, visited)) {
        assigned[i] = need;
        return true;
      }
    }
    return false;
  }

  for (var i = 0; i < needs.length; i++) {
    if (!assign(i, <int>{})) return false;
  }
  return true;
}

String? inventoryFunction(Item item) {
  final prop = item.props['function'];
  return prop?.src == 'unknown' || prop?.value is! String
      ? null
      : prop!.value as String;
}

Iterable<String> _wordsFromProps(Map<String, Prop> props) sync* {
  for (final entry in props.entries) {
    final p = entry.value;
    if (p.src == 'unknown' || p.value == null) continue;
    if (p.value is String ||
        p.value is num ||
        p.value is bool ||
        p.value is List) {
      yield '${inventoryLabel(entry.key)} ${p.value} ${p.unit ?? ''}';
    }
  }
}

bool matchesInventoryText(
  Item item,
  Product? product,
  Library library,
  String query,
) {
  final index = [
    item.name,
    inventoryLabel(item.type),
    item.state,
    product?.name,
    product?.maker,
    product?.model,
    ..._wordsFromProps(item.props),
    ..._wordsFromProps(product?.specs ?? const {}),
    for (final p in inventoryPorts(item)) ...[
      p.port.name,
      p.port.connector,
      connectorLabel(library, p.port.connector),
      if (p.declaredDirection) portDirection(p.port.dir),
      for (final signal in p.port.signals ?? const <String>[])
        library.signals[signal]?.label ?? signal,
    ],
  ].whereType<String>().join(' ').toLowerCase();
  return query.trim().toLowerCase().split(RegExp(r'\s+')).every(index.contains);
}

int compareInventory(Item a, Item b, InventoryOrder order) {
  final primary = switch (order) {
    InventoryOrder.name => 0,
    InventoryOrder.reverse => b.name.toLowerCase().compareTo(
      a.name.toLowerCase(),
    ),
    InventoryOrder.recentlyUpdated =>
      (b.time?.millisecondsSinceEpoch ?? 0).compareTo(
        a.time?.millisecondsSinceEpoch ?? 0,
      ),
    InventoryOrder.kind => a.type.compareTo(b.type),
  };
  if (primary != 0) return primary;
  final name = a.name.toLowerCase().compareTo(b.name.toLowerCase());
  return name == 0 ? a.id.compareTo(b.id) : name;
}

class InventoryFit {
  const InventoryFit(this.label, this.detail, this.verified);
  final String label, detail;
  final bool verified;
}

/// Only inventoried single-connector ends can be checked as a two-ended
/// path. A splitter's sockets do not describe its internal wiring.
Iterable<Link> inventoryCableLinks(
  Iterable<Item> items,
  Library library,
) sync* {
  for (final cable in items.where(
    (i) => i.type == 'cable' && i.state == 'owned',
  )) {
    final ports = inventoryPorts(cable).toList();
    if (ports.length != 2 ||
        ports.where((p) => p.end == 'A').length != 1 ||
        ports.where((p) => p.end == 'B').length != 1) {
      continue;
    }
    final a = ports.firstWhere((p) => p.end == 'A').port;
    final b = ports.firstWhere((p) => p.end == 'B').port;
    if (a.gender == null ||
        b.gender == null ||
        a.dir != 'both' ||
        b.dir != 'both') {
      continue;
    }
    final declared = a.signals != null && b.signals != null;
    final passes = declared
        ? a.signals!.where(b.signals!.contains).toList()
        : null;
    final current = cable.props['maxA'];
    final maxA =
        current?.src != 'unknown' &&
            current?.unit == 'A' &&
            current?.value is num
        ? (current!.value as num).toDouble()
        : null;
    final power = library
        .common(a.connector, b.connector)
        .any((s) => s.kind == 'power');
    // Check only declared passive paths. A cable rating remains required
    // where the selected signal can carry power.
    if (power &&
        maxA == null &&
        (passes == null ||
            passes.any((s) => library.signals[s]?.kind == 'power'))) {
      continue;
    }
    yield Link(
      cable.name,
      a.connector,
      b.connector,
      aGender: a.gender!,
      bGender: b.gender!,
      passes: passes,
      maxA: maxA,
    );
    yield Link(
      cable.name,
      b.connector,
      a.connector,
      aGender: b.gender!,
      bGender: a.gender!,
      passes: passes,
      maxA: maxA,
    );
  }
}

InventoryFit? inventoryFit(
  Item item,
  Item other,
  Library library,
  Iterable<Link> cables, {
  String? targetPort,
}) {
  if (item.id == other.id) return null;
  final left = inventoryPorts(item).toList();
  final right = inventoryPorts(other)
      .where((p) => targetPort == null || p.raw['id'] == targetPort)
      .toList();
  if (left.isEmpty || right.isEmpty) {
    return const InventoryFit(
      'Specs needed',
      'One item has no matching recorded ports.',
      false,
    );
  }
  final singleEnd = item.type == 'cable' || other.type == 'cable';
  final paths = [
    const <Link>[],
    if (!singleEnd)
      for (final link in cables) [link],
  ];
  InventoryFit? uncertain;
  for (final l in left) {
    for (final r in right) {
      for (final (from, to) in [(l, r), (r, l)]) {
        if ((from.declaredDirection && from.port.dir == 'in') ||
            (to.declaredDirection && to.port.dir == 'out')) {
          continue;
        }
        for (final path in paths) {
          final result = checkChain(from.port, path, to.port, library: library);
          if (result.verdict == 'fail') continue;
          final description =
              '${from.port.name} → ${to.port.name}${path.isEmpty ? '' : ' via ${path.single.name}'}';
          final shared = (from.port.signals ?? const <String>[])
              .where(
                (s) =>
                    to.port.signals?.contains(s) == true &&
                    (path.isEmpty || path.single.passes?.contains(s) == true),
              )
              .where(library.signals.containsKey)
              .toList();
          final completePower =
              !shared.any((s) => library.signals[s]?.kind == 'power') ||
              [from.port.power, to.port.power].every(
                (p) =>
                    p?['v'] is num &&
                    p?['a'] is num &&
                    (shared.every((s) => !s.contains('dc')) ||
                        p?['polarity'] != null),
              );
          final verified =
              result.verdict == 'ok' &&
              shared.isNotEmpty &&
              completePower &&
              result.layers.every((l) => l.evidence == 'verified') &&
              from.declaredDirection &&
              to.declaredDirection &&
              from.port.gender != null &&
              to.port.gender != null;
          if (verified) {
            if (singleEnd) {
              return InventoryFit(
                'Connector matches',
                '$description. Checks this connector only.',
                true,
              );
            }
            return InventoryFit(
              path.isEmpty ? 'Direct match' : 'Cable match',
              description,
              true,
            );
          }
          final reasons = result.layers
              .where((l) => l.verdict == 'unknown' || l.evidence != 'verified')
              .expand((l) => l.reasons);
          uncertain ??= InventoryFit(
            'Specs needed',
            '$description. ${reasons.take(2).join(' · ')}',
            false,
          );
        }
      }
    }
  }
  return uncertain;
}
