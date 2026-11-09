import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:wakeflow/widgets/planner_clock/clock_geometry.dart';

DateTime at(int h, [int m = 0, int s = 0, int dayOffset = 0]) =>
    DateTime(2026, 3, 10 + dayOffset, h, m, s);

void main() {
  group('time to angle', () {
    test('12:00 and 00:00 are at the top', () {
      expect(ClockWindow.angleOf(at(12)), 0);
      expect(ClockWindow.angleOf(at(0)), 0);
    });

    test('30 degrees per hour, 0.5 per minute', () {
      expect(ClockWindow.angleOf(at(3)), 90);
      expect(ClockWindow.angleOf(at(15, 30)), 105);
      expect(ClockWindow.angleOf(at(6, 1)), 180.5);
    });

    test('seconds move the hand smoothly', () {
      expect(ClockWindow.angleOf(at(12, 0, 30)), closeTo(0.25, 1e-9));
    });
  });

  group('ring mapping', () {
    final w = ClockWindow.forDay(DateTime(2026, 3, 10), 240); // 04:00

    test('logical day starting at 04:00', () {
      expect(w.ringOf(at(4)), 0);
      expect(w.ringOf(at(15, 59)), 0);
      expect(w.ringOf(at(16)), 1);
      expect(w.ringOf(at(3, 59, 0, 1)), 1);
    });

    test('outside the window has no ring', () {
      expect(w.ringOf(at(3, 59)), isNull);
      expect(w.ringOf(at(4, 0, 0, 1)), isNull);
    });

    test('marker stays on the nearest ring outside the window', () {
      expect(w.markerRing(at(2)), 0);
      expect(w.markerRing(at(5, 0, 0, 1)), 1);
      expect(w.markerRing(at(16)), 1);
    });

    test('rings start at the same angle as the logical day', () {
      expect(ClockWindow.angleOf(w.ringStart(0)), 120);
      expect(ClockWindow.angleOf(w.ringStart(1)), 120);
    });
  });

  group('splitting', () {
    test('inside one ring', () {
      final w = ClockWindow.forDay(DateTime(2026, 3, 10), 0);
      final spans = w.split(at(9), at(10, 30));
      expect(spans, hasLength(1));
      expect(spans.single.ring, 0);
      expect(spans.single.startAngle, 270);
      expect(spans.single.sweep, 45);
    });

    test('across the ring boundary', () {
      final w = ClockWindow.forDay(DateTime(2026, 3, 10), 240);
      final spans = w.split(at(15), at(17));
      expect(spans, hasLength(2));
      expect(spans[0].ring, 0);
      expect(spans[0].startAngle, 90);
      expect(spans[0].sweep, 30);
      expect(spans[1].ring, 1);
      expect(spans[1].startAngle, 120);
      expect(spans[1].sweep, 30);
    });

    test('across midnight with a 04:00 day start stays on one ring', () {
      final w = ClockWindow.forDay(DateTime(2026, 3, 10), 240);
      final spans = w.split(at(23), at(1, 0, 0, 1));
      expect(spans, hasLength(1));
      expect(spans.single.ring, 1);
      expect(spans.single.startAngle, 330);
      expect(spans.single.sweep, 60);
    });

    test('across midnight with a midnight day start is clipped', () {
      final w = ClockWindow.forDay(DateTime(2026, 3, 10), 0);
      final spans = w.split(at(23), at(1, 0, 0, 1));
      expect(spans, hasLength(1));
      expect(spans.single.ring, 1);
      expect(spans.single.startAngle, 330);
      expect(spans.single.sweep, 30);
    });

    test('a full ring sweeps 360', () {
      final w = ClockWindow.forDay(DateTime(2026, 3, 10), 240);
      final spans = w.split(at(4), at(16));
      expect(spans, hasLength(1));
      expect(spans.single.sweep, 360);
    });

    test('empty or reversed spans give nothing', () {
      final w = ClockWindow.forDay(DateTime(2026, 3, 10), 240);
      expect(w.split(at(9), at(9)), isEmpty);
      expect(w.split(at(10), at(9)), isEmpty);
    });
  });

  group('hit testing', () {
    const size = Size(320, 320);
    final layout = ClockLayout.of(size);
    Offset pt(double r, double degrees) {
      final a = degrees * math.pi / 180;
      return layout.center + Offset(math.sin(a), -math.cos(a)) * r;
    }

    const arc = ClockArc(itemId: 'a', ring: 0, startAngle: 90, sweep: 30);

    test('inside the arc', () {
      expect(ClockHitTester.hitTest(pt(131, 100), layout, [arc])?.itemId, 'a');
    });

    test('outside the arc angle', () {
      expect(ClockHitTester.hitTest(pt(131, 140), layout, [arc]), isNull);
    });

    test('wrong ring', () {
      expect(ClockHitTester.hitTest(pt(100, 100), layout, [arc]), isNull);
    });

    test('arc that wraps past 360', () {
      const wrap = ClockArc(itemId: 'w', ring: 0, startAngle: 350, sweep: 30);
      expect(ClockHitTester.hitTest(pt(131, 5), layout, [wrap])?.itemId, 'w');
      expect(ClockHitTester.hitTest(pt(131, 355), layout, [wrap])?.itemId, 'w');
      expect(ClockHitTester.hitTest(pt(131, 30), layout, [wrap]), isNull);
    });

    test('a very thin arc still has a touch target', () {
      const thin = ClockArc(itemId: 't', ring: 0, startAngle: 100, sweep: 1);
      expect(ClockHitTester.hitTest(pt(131, 105), layout, [thin])?.itemId, 't');
      expect(ClockHitTester.hitTest(pt(131, 130), layout, [thin]), isNull);
    });

    test('the hub is empty space', () {
      expect(ClockHitTester.hitTest(layout.center, layout, [arc]), isNull);
    });

    test('outside the clock is empty space', () {
      expect(ClockHitTester.hitTest(pt(400, 100), layout, [arc]), isNull);
    });

    test('overlapping lanes pick the one under the finger', () {
      const outer = ClockArc(
        itemId: 'outer',
        ring: 0,
        startAngle: 90,
        sweep: 30,
        lane: 0,
        laneCount: 2,
      );
      const inner = ClockArc(
        itemId: 'inner',
        ring: 0,
        startAngle: 90,
        sweep: 30,
        lane: 1,
        laneCount: 2,
      );
      expect(
        ClockHitTester.hitTest(pt(140, 100), layout, [outer, inner])?.itemId,
        'outer',
      );
      expect(
        ClockHitTester.hitTest(pt(122, 100), layout, [outer, inner])?.itemId,
        'inner',
      );
    });
  });

  group('current time position', () {
    test('the hand sits at the wall-clock angle on the right ring', () {
      final w = ClockWindow.forDay(DateTime(2026, 3, 10), 240);
      final now = at(16);
      expect(w.markerRing(now), 1);
      expect(ClockWindow.angleOf(now), 120);
    });
  });
}
