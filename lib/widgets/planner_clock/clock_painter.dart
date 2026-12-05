import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../models/block.dart';
import '../category_timeline_bar.dart';
import 'clock_geometry.dart';
import 'clock_model.dart';

/// Colours for the clock, derived from the theme once per build so the
/// painters never look at the theme themselves.
class ClockPalette {
  final Color track;
  final Color tick;
  final Color numeral;
  final Color surface;
  final Color outline;
  final Color commitment;
  final Color rest;
  final Color quick;
  final Color hand;
  final Color selection;
  final Color fallback;

  const ClockPalette({
    required this.track,
    required this.tick,
    required this.numeral,
    required this.surface,
    required this.outline,
    required this.commitment,
    required this.rest,
    required this.quick,
    required this.hand,
    required this.selection,
    required this.fallback,
  });

  factory ClockPalette.of(ThemeData theme) {
    final s = theme.colorScheme;
    return ClockPalette(
      track: s.onSurface.withValues(alpha: 0.07),
      tick: s.onSurface.withValues(alpha: 0.45),
      numeral: s.onSurface.withValues(alpha: 0.75),
      surface: s.surface,
      outline: s.outline,
      commitment: s.onSurface.withValues(alpha: 0.5),
      rest: s.onSurface.withValues(alpha: 0.4),
      quick: s.tertiary,
      hand: s.error,
      selection: s.onSurface,
      fallback: s.primary,
    );
  }

  Color _category(ClockItem item) =>
      item.colorIndex >= 0 ? categoryColor(item.colorIndex) : fallback;

  Color colorFor(ClockItem item) => switch (item.kind) {
    ClockItemKind.block => _category(item),
    ClockItemKind.plan => _category(item),
    ClockItemKind.commitment => commitment,
    ClockItemKind.liveBreak => rest,
    ClockItemKind.quick => quick,
  };

  @override
  bool operator ==(Object other) =>
      other is ClockPalette &&
      other.track == track &&
      other.tick == tick &&
      other.numeral == numeral &&
      other.surface == surface &&
      other.outline == outline &&
      other.commitment == commitment &&
      other.rest == rest &&
      other.quick == quick &&
      other.hand == hand &&
      other.selection == selection &&
      other.fallback == fallback;

  @override
  int get hashCode => Object.hash(track, tick, numeral, surface, outline,
      commitment, rest, quick, hand, selection, fallback);
}

double _rad(double degrees) => (degrees - 90) * math.pi / 180;

Path _sector(ClockLayout l, double inner, double outer, double start, double sweep) {
  final rect = Rect.fromCircle(center: l.center, radius: outer);
  final innerRect = Rect.fromCircle(center: l.center, radius: inner);
  final a = _rad(start);
  final w = sweep * math.pi / 180;
  return Path()
    ..arcTo(rect, a, w, true)
    ..arcTo(innerRect, a + w, -w, false)
    ..close();
}

/// The part of the clock that only changes when the day's data does: tracks,
/// ticks, numerals and the coloured sectors. It does not listen to the clock.
class ClockFacePainter extends CustomPainter {
  final ClockData data;
  final ClockPalette palette;
  final String? selectedId;
  final int currentRing;
  final TextStyle numeralStyle;
  final void Function(String itemId) onSemanticTap;
  final String Function(ClockItem item) describe;

  ClockFacePainter({
    required this.data,
    required this.palette,
    required this.selectedId,
    required this.currentRing,
    required this.numeralStyle,
    required this.onSemanticTap,
    required this.describe,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final l = ClockLayout.of(size);
    _tracks(canvas, l);
    _ticks(canvas, l);
    _numerals(canvas, l);
    for (final arc in data.arcs) {
      final item = data.itemById(arc.itemId);
      if (item != null) _arc(canvas, l, item, arc);
    }
  }

  void _tracks(Canvas canvas, ClockLayout l) {
    final paint = Paint()..color = palette.track;
    for (var ring = 0; ring < 2; ring++) {
      final band = l.ringBand(ring);
      final path = Path()
        ..addOval(Rect.fromCircle(center: l.center, radius: band.outer))
        ..addOval(Rect.fromCircle(center: l.center, radius: band.inner))
        ..fillType = PathFillType.evenOdd;
      canvas.drawPath(path, paint);
    }
  }

  void _ticks(Canvas canvas, ClockLayout l) {
    final minor = Paint()
      ..color = palette.tick.withValues(alpha: 0.5)
      ..strokeWidth = 1;
    final major = Paint()
      ..color = palette.tick
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 60; i++) {
      final hour = i % 5 == 0;
      final a = _rad(i * 6.0);
      final inner = hour ? l.hourTickInner : l.minuteTickInner;
      canvas.drawLine(
        l.center + Offset(math.cos(a), math.sin(a)) * inner,
        l.center + Offset(math.cos(a), math.sin(a)) * l.tickOuter,
        hour ? major : minor,
      );
    }
  }

  void _numerals(Canvas canvas, ClockLayout l) {
    for (var h = 1; h <= 12; h++) {
      final tp = TextPainter(
        text: TextSpan(text: '$h', style: numeralStyle.copyWith(color: palette.numeral)),
        textDirection: TextDirection.ltr,
      )..layout();
      final a = _rad(h * 30.0);
      final p = l.center + Offset(math.cos(a), math.sin(a)) * l.numeralRadius;
      tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
    }
  }

  void _arc(Canvas canvas, ClockLayout l, ClockItem item, ClockArc arc) {
    final band = l.laneBand(arc.ring, arc.lane, arc.laneCount);
    final gap = arc.laneCount > 1 ? 1.0 : 0.0;
    final inner = band.inner + gap;
    final outer = band.outer - gap;
    // Leave a hairline between neighbours; keep very short arcs visible.
    final trim = arc.sweep > 3 ? 0.4 : 0.0;
    final start = arc.startAngle + trim;
    final sweep = math.max(arc.sweep - 2 * trim, 0.8);
    final path = _sector(l, inner, outer, start, sweep);
    // A negative current ring (a day other than today) dims nothing.
    final dim = currentRing < 0 || arc.ring == currentRing ? 1.0 : 0.55;
    final color = palette.colorFor(item);
    final selected = item.id == selectedId;

    final fill = Paint()..style = PaintingStyle.fill;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = selected ? 3 : 1.5
      ..color = (selected ? palette.selection : color).withValues(alpha: dim);

    switch (item.kind) {
      case ClockItemKind.plan:
        // A suggestion: much fainter than anything that really happened.
        fill.color = color.withValues(alpha: 0.22 * dim);
        canvas.drawPath(path, fill);
        canvas.drawPath(
          path,
          line
            ..strokeWidth = selected ? 3 : 1
            ..color = (selected ? palette.selection : color).withValues(
              alpha: (selected ? 1.0 : 0.5) * dim,
            ),
        );
      case ClockItemKind.commitment:
        fill.color = color.withValues(alpha: 0.12 * dim);
        canvas.drawPath(path, fill);
        _hatch(canvas, path, inner, outer, start, sweep, color.withValues(alpha: 0.5 * dim), cross: true);
        line.color = (selected ? palette.selection : color).withValues(alpha: 0.6 * dim);
        canvas.drawPath(path, line..strokeWidth = selected ? 3 : 1);
      case ClockItemKind.liveBreak:
        fill.color = color.withValues(alpha: 0.12 * dim);
        canvas.drawPath(path, fill);
        _dashed(canvas, path, line);
      case ClockItemKind.quick:
        fill.color = color.withValues(alpha: 0.9 * dim);
        canvas.drawPath(path, fill);
        if (selected) canvas.drawPath(path, line);
      case ClockItemKind.block:
        _block(canvas, path, item, color, dim, fill, line, inner, outer, start, sweep);
    }
  }

  void _block(Canvas canvas, Path path, ClockItem item, Color color, double dim,
      Paint fill, Paint line, double inner, double outer, double start, double sweep) {
    final selected = item.id == selectedId;
    switch (item.status) {
      case BlockStatus.completed:
        fill.color = color.withValues(alpha: 0.92 * dim);
        canvas.drawPath(path, fill);
        if (selected) canvas.drawPath(path, line);
      case BlockStatus.partial:
        fill.color = color.withValues(alpha: 0.28 * dim);
        canvas.drawPath(path, fill);
        _hatch(canvas, path, inner, outer, start, sweep, color.withValues(alpha: 0.9 * dim));
        canvas.drawPath(path, line..color = (selected ? palette.selection : color).withValues(alpha: dim));
      case BlockStatus.skipped:
        fill.color = color.withValues(alpha: 0.08 * dim);
        canvas.drawPath(path, fill);
        _dashed(canvas, path, line..color = (selected ? palette.selection : color).withValues(alpha: 0.6 * dim));
      case BlockStatus.active:
        fill.color = color.withValues(alpha: 0.35 * dim);
        canvas.drawPath(path, fill);
        canvas.drawPath(path, line..strokeWidth = selected ? 3.5 : 2.5);
      case BlockStatus.pending:
      case BlockStatus.paused:
      case BlockStatus.cancelled:
      case null:
        fill.color = color.withValues(alpha: 0.3 * dim);
        canvas.drawPath(path, fill);
        canvas.drawPath(path, line);
    }
  }

  /// Diagonal lines clipped to the sector.
  void _hatch(Canvas canvas, Path path, double inner, double outer, double start,
      double sweep, Color color, {bool cross = false}) {
    final size = outer * 2 + 4;
    final center = path.getBounds().center;
    canvas.save();
    canvas.clipPath(path);
    final p = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var pass = 0; pass < (cross ? 2 : 1); pass++) {
      for (var d = -size; d < size; d += 5) {
        final dir = pass == 0 ? 1.0 : -1.0;
        canvas.drawLine(
          center + Offset(d.toDouble(), -size * dir),
          center + Offset(d + size, size * dir),
          p,
        );
      }
    }
    canvas.restore();
  }

  void _dashed(Canvas canvas, Path path, Paint paint) {
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, math.min(d + 4, metric.length)), paint);
        d += 7;
      }
    }
  }

  @override
  bool shouldRepaint(ClockFacePainter old) =>
      old.data != data ||
      old.palette != palette ||
      old.selectedId != selectedId ||
      old.currentRing != currentRing ||
      old.numeralStyle != numeralStyle;

  @override
  SemanticsBuilderCallback get semanticsBuilder => (Size size) {
    final l = ClockLayout.of(size);
    final nodes = <CustomPainterSemantics>[];
    for (final arc in data.arcs) {
      final item = data.itemById(arc.itemId);
      if (item == null) continue;
      final band = l.laneBand(arc.ring, arc.lane, arc.laneCount);
      final path = _sector(l, band.inner, band.outer, arc.startAngle, arc.sweep);
      nodes.add(
        CustomPainterSemantics(
          key: ValueKey('${arc.itemId}#${arc.ring}'),
          rect: path.getBounds(),
          properties: SemanticsProperties(
            label: describe(item),
            button: true,
            selected: item.id == selectedId,
            onTap: () => onSemanticTap(item.id),
          ),
        ),
      );
    }
    return nodes;
  };

  @override
  bool shouldRebuildSemantics(ClockFacePainter old) =>
      old.data != data || old.selectedId != selectedId;
}

/// The moving part: live fill of a running block and the current-time hand.
/// Repaints on every tick of [now] and nothing else.
class ClockHandPainter extends CustomPainter {
  final ClockData data;
  final ClockPalette palette;
  final ValueListenable<DateTime> now;

  ClockHandPainter({
    required this.data,
    required this.palette,
    required this.now,
  }) : super(repaint: now);

  @override
  void paint(Canvas canvas, Size size) {
    final l = ClockLayout.of(size);
    final t = now.value;
    final window = data.window;

    for (final item in data.items) {
      final from = item.liveFrom;
      if (from == null) continue;
      final color = palette.colorFor(item);
      for (final span in window.split(from, t)) {
        final band = l.laneBand(span.ring,
            item.lane, item.laneCount);
        // The quick session's arc is already solid in the face layer.
        if (item.kind != ClockItemKind.block) continue;
        canvas.drawPath(
          _sector(l, band.inner, band.outer, span.startAngle, math.max(span.sweep, 0.5)),
          Paint()..color = color.withValues(alpha: 0.85),
        );
      }
    }

    final ring = window.markerRing(t);
    final band = l.ringBand(ring);
    final a = _rad(ClockWindow.angleOf(t));
    final dir = Offset(math.cos(a), math.sin(a));
    final tail = l.center + dir * l.hubRadius;
    final tip = l.center + dir * (band.outer + l.radius * 0.02);
    canvas.drawLine(
      tail,
      tip,
      Paint()
        ..color = palette.surface
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      tail,
      tip,
      Paint()
        ..color = palette.hand
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round,
    );
    final dot = l.center + dir * ((band.inner + band.outer) / 2);
    canvas.drawCircle(dot, 6, Paint()..color = palette.surface);
    canvas.drawCircle(dot, 4, Paint()..color = palette.hand);
  }

  @override
  bool shouldRepaint(ClockHandPainter old) =>
      old.data != data || old.palette != palette || old.now != now;
}
