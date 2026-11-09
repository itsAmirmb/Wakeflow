import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

/// One piece of an item on one ring: where it starts (degrees clockwise from
/// 12 o'clock) and how far it sweeps. A lane splits a ring's band when items
/// overlap in time, so nothing is hidden and no duration is distorted.
class ClockArc {
  final String itemId;
  final int ring;
  final double startAngle;
  final double sweep;
  final int lane;
  final int laneCount;

  const ClockArc({
    required this.itemId,
    required this.ring,
    required this.startAngle,
    required this.sweep,
    this.lane = 0,
    this.laneCount = 1,
  });
}

/// A part of a time span that falls on one ring.
class RingSpan {
  final int ring;
  final double startAngle;
  final double sweep;
  final DateTime from;
  final DateTime to;

  const RingSpan({
    required this.ring,
    required this.startAngle,
    required this.sweep,
    required this.from,
    required this.to,
  });
}

/// The 24-hour logical day shown as two 12-hour rings.
///
/// The face is an ordinary 12-hour clock: 12 at the top, 30 degrees per hour,
/// 0.5 degrees per minute, read from the wall clock. Ring 0 covers the first
/// 12 hours from [start] (the logical-day start, e.g. 04:00), ring 1 the next
/// 12. So the rings begin and end at the angle of [start], and a block that
/// crosses [start] + 12 h is split into one piece per ring at that seam.
class ClockWindow {
  /// Start of the logical day (not necessarily midnight).
  final DateTime start;

  const ClockWindow(this.start);

  /// The logical day whose calendar [date] is given, starting at
  /// [resetMinutes] after midnight.
  factory ClockWindow.forDay(DateTime date, int resetMinutes) =>
      ClockWindow(DateTime(date.year, date.month, date.day, 0, resetMinutes));

  static const int minutesPerRing = 720;
  static const double degreesPerMinute = 0.5;

  DateTime _plus(int minutes) => DateTime(
    start.year,
    start.month,
    start.day,
    start.hour,
    start.minute + minutes,
  );

  DateTime get end => _plus(2 * minutesPerRing);
  DateTime ringStart(int ring) => _plus(ring * minutesPerRing);

  /// Angle of a moment on the face, in degrees [0, 360).
  static double angleOf(DateTime t) {
    final minutes = t.hour * 60 + t.minute + t.second / 60.0;
    return (minutes % minutesPerRing) * degreesPerMinute;
  }

  /// 0 or 1, or null when [t] is outside the logical day.
  int? ringOf(DateTime t) {
    if (t.isBefore(start) || !t.isBefore(end)) return null;
    return t.difference(start).inMinutes ~/ minutesPerRing;
  }

  /// The ring the "now" marker sits on; before or after the window it stays
  /// on the nearest ring.
  int markerRing(DateTime now) => ringOf(now) ?? (now.isBefore(start) ? 0 : 1);

  /// Splits [from]..[to] into one span per ring, clipped to the window.
  List<RingSpan> split(DateTime from, DateTime to) {
    final a = from.isBefore(start) ? start : from;
    final b = to.isAfter(end) ? end : to;
    if (!b.isAfter(a)) return const [];
    final spans = <RingSpan>[];
    for (var ring = 0; ring < 2; ring++) {
      final ringFrom = ringStart(ring);
      final ringTo = ring == 1 ? end : ringStart(1);
      final s = a.isAfter(ringFrom) ? a : ringFrom;
      final e = b.isBefore(ringTo) ? b : ringTo;
      if (!e.isAfter(s)) continue;
      spans.add(
        RingSpan(
          ring: ring,
          startAngle: angleOf(s),
          sweep: e.difference(s).inSeconds / 60.0 * degreesPerMinute,
          from: s,
          to: e,
        ),
      );
    }
    return spans;
  }
}

/// Radii of everything on the face, as fractions of the clock radius, so the
/// drawing and the hit testing always agree.
class ClockLayout {
  final Offset center;
  final double radius;

  const ClockLayout({required this.center, required this.radius});

  factory ClockLayout.of(Size size) =>
      ClockLayout(center: size.center(Offset.zero), radius: size.shortestSide / 2);

  double get tickOuter => radius;
  double get hourTickInner => radius * 0.925;
  double get minuteTickInner => radius * 0.955;
  double get numeralRadius => radius * 0.47;
  double get hubRadius => radius * 0.36;

  /// Ring 0 is the outer ring.
  ({double inner, double outer}) ringBand(int ring) => ring == 0
      ? (inner: radius * 0.74, outer: radius * 0.905)
      : (inner: radius * 0.545, outer: radius * 0.715);

  /// A lane is an equal slice of the ring band; lane 0 is the outermost.
  ({double inner, double outer}) laneBand(int ring, int lane, int laneCount) {
    final band = ringBand(ring);
    final step = (band.outer - band.inner) / laneCount;
    final outer = band.outer - step * lane;
    return (inner: outer - step, outer: outer);
  }
}

class ClockHit {
  final String itemId;
  final int ring;
  const ClockHit(this.itemId, this.ring);
}

abstract final class ClockHitTester {
  /// Which item is under [point]. Arcs and rings thinner than [minTouch] are
  /// treated as [minTouch] wide, so a thin block is still easy to tap. Null
  /// for empty space (the hub, the gap outside the rings, uncovered time).
  static ClockHit? hitTest(
    Offset point,
    ClockLayout layout,
    List<ClockArc> arcs, {
    double minTouch = 48,
  }) {
    final delta = point - layout.center;
    final r = delta.distance;
    var degrees = math.atan2(delta.dx, -delta.dy) * 180 / math.pi;
    if (degrees < 0) degrees += 360;

    // Nearest ring, within the touch slop around its band.
    int? ring;
    var best = double.infinity;
    for (var i = 0; i < 2; i++) {
      final band = layout.ringBand(i);
      final slop = math.max(0.0, (minTouch - (band.outer - band.inner)) / 2);
      final d = r < band.inner
          ? band.inner - r
          : r > band.outer
          ? r - band.outer
          : 0.0;
      if (d <= slop && d < best) {
        best = d;
        ring = i;
      }
    }
    if (ring == null) return null;

    final exact = <ClockArc>[];
    final padded = <ClockArc>[];
    final minSweep = r <= 0 ? 360.0 : minTouch / r * 180 / math.pi;
    for (final arc in arcs.where((a) => a.ring == ring)) {
      if (_contains(degrees, arc.startAngle, arc.sweep)) {
        exact.add(arc);
      } else if (arc.sweep < minSweep) {
        final extra = (minSweep - arc.sweep) / 2;
        if (_contains(degrees, arc.startAngle - extra, minSweep)) {
          padded.add(arc);
        }
      }
    }
    final candidates = exact.isNotEmpty ? exact : padded;
    if (candidates.isEmpty) return null;

    // Prefer the lane under the finger; otherwise the topmost (last drawn).
    for (final arc in candidates.reversed) {
      final band = layout.laneBand(ring, arc.lane, arc.laneCount);
      if (r >= band.inner && r <= band.outer) {
        return ClockHit(arc.itemId, ring);
      }
    }
    return ClockHit(candidates.last.itemId, ring);
  }

  static bool _contains(double degrees, double start, double sweep) {
    if (sweep >= 360) return true;
    final offset = ((degrees - start) % 360 + 360) % 360;
    return offset <= sweep;
  }
}
