import 'package:flutter_test/flutter_test.dart';
import 'package:wakeflow/models/plan_slot.dart';

DateTime at(int day, int h, [int m = 0]) => DateTime(2026, 3, day, h, m);

PlanSlot slot(String id, int start, int end, Set<int> days) => PlanSlot(
  id: id,
  categoryId: 'work',
  startMinutes: start,
  endMinutes: end,
  weekdays: days,
);

void main() {
  // 2026-03-10 is a Tuesday (weekday 2).
  group('length', () {
    test('same-day slot', () {
      final s = slot('a', 9 * 60, 11 * 60, {2});
      expect(s.durationMinutes, 120);
      expect(s.endsNextDay, isFalse);
    });

    test('slot past midnight', () {
      final s = slot('a', 22 * 60, 60, {2});
      expect(s.durationMinutes, 180);
      expect(s.endsNextDay, isTrue);
      final span = s.intervalOn(at(10, 0));
      expect(span.start, at(10, 22));
      expect(span.end, at(11, 1));
    });

    test('invalid slots', () {
      expect(slot('a', 600, 600, {2}).isValid, isFalse);
      expect(slot('a', 600, 700, {}).isValid, isFalse);
      expect(slot('a', 600, 700, {2}).isValid, isTrue);
    });
  });

  group('occurrences in a logical day (Tue 04:00 to Wed 04:00)', () {
    final slots = [
      slot('A', 9 * 60, 11 * 60, {2}),
      slot('B', 22 * 60, 60, {2}),
      slot('C', 2 * 60, 3 * 60, {3}),
      slot('D', 22 * 60, 6 * 60, {1}),
      slot('E', 5 * 60, 6 * 60, {3}),
      slot('F', 9 * 60, 10 * 60, {4}),
    ];

    test('picks the right ones in start order', () {
      final found = PlanSlot.occurrencesBetween(slots, at(10, 4), at(11, 4));
      expect(found.map((o) => o.slot.id), ['D', 'A', 'B', 'C']);
      expect(found.first.start, at(9, 22)); // started Monday evening
      expect(found.first.end, at(10, 6));
      expect(found[2].end, at(11, 1));
    });
  });

  group('overlap', () {
    test('overlapping and touching on the same day', () {
      final a = slot('a', 9 * 60, 11 * 60, {2});
      expect(a.overlaps(slot('b', 10 * 60, 12 * 60, {2})), isTrue);
      expect(a.overlaps(slot('b', 11 * 60, 12 * 60, {2})), isFalse);
    });

    test('different weekdays do not overlap', () {
      final a = slot('a', 9 * 60, 11 * 60, {2});
      expect(a.overlaps(slot('b', 9 * 60, 11 * 60, {3})), isFalse);
    });

    test('a slot past midnight overlaps the next day', () {
      final a = slot('a', 22 * 60, 60, {2});
      expect(a.overlaps(slot('b', 30, 2 * 60, {3})), isTrue);
      expect(slot('b', 30, 2 * 60, {3}).overlaps(a), isTrue);
    });

    test('Sunday into Monday', () {
      final a = slot('a', 23 * 60, 60, {7});
      expect(a.overlaps(slot('b', 30, 90, {1})), isTrue);
    });
  });

  test('map round trip', () {
    final s = slot('a', 9 * 60, 11 * 60, {5, 2});
    final back = PlanSlot.fromMap(s.toMap());
    expect(back.id, 'a');
    expect(back.categoryId, 'work');
    expect(back.startMinutes, 540);
    expect(back.endMinutes, 660);
    expect(back.weekdays, {2, 5});
  });
}
