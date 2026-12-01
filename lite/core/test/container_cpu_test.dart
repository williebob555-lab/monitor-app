import 'package:monitor_core/src/agent/containers.dart';
import 'package:test/test.dart';

Map<String, Object?> sample(num total, num system, {Map? pre}) => {
      'cpu_stats': {
        'cpu_usage': {'total_usage': total},
        'system_cpu_usage': system,
        'online_cpus': 4,
      },
      'precpu_stats': pre ?? {'cpu_usage': {}},
    };

void main() {
  test('one-shot sample: CPU from the previous sample', () {
    final s = sample(1500, 20000);
    expect(Containers.cpuPercent(s, null), isNull);
    expect(Containers.cpuTotals(s), (1500, 20000));
    // 500 of 10000 system ticks on 4 CPUs = 20 %.
    expect(Containers.cpuPercent(s, (1000, 10000)), 20.0);
  });

  test('Docker\'s own previous reading wins when it gives one', () {
    final s = sample(1500, 20000, pre: {
      'cpu_usage': {'total_usage': 1400},
      'system_cpu_usage': 19000,
    });
    expect(Containers.cpuPercent(s, (0, 1)), 40.0);
  });

  test('a restarted container (counter went back) is no sample', () {
    expect(Containers.cpuPercent(sample(10, 20000), (1000, 10000)), isNull);
    expect(Containers.cpuPercent(null, (1000, 10000)), isNull);
  });
}
