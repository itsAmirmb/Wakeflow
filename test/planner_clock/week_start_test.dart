import 'package:flutter_test/flutter_test.dart';
import 'package:wakeflow/models/plan_slot.dart';
import 'package:wakeflow/services/week_start.dart';

PlanSlot slot(String id, String cat, int start, int end, Set<int> days) =>
    PlanSlot(
      id: id,
      categoryId: cat,
      startMinutes: start,
      endMinutes: end,
      weekdays: days,
    );

void main() {
  group('week order', () {
    test('Saturday first', () {
      expect(WeekStart.orderFrom(6), [6, 7, 1, 2, 3, 4, 5]);
    });

    test('Sunday first', () {
      expect(WeekStart.orderFrom(7), [7, 1, 2, 3, 4, 5, 6]);
    });

    test('Monday first', () {
      expect(WeekStart.orderFrom(1), [1, 2, 3, 4, 5, 6, 7]);
    });

    test('only known settings are accepted', () {
      expect(WeekStart.sanitize(6), 6);
      expect(WeekStart.sanitize(0), 0);
      expect(WeekStart.sanitize(3), 0);
      expect(WeekStart.sanitize('x'), 0);
      expect(WeekStart.sanitize(null), 0);
    });
  });

  group('plan entries', () {
    test('ranges of one category and weekday set form one entry', () {
      final entries = PlanEntry.group([
        slot('b', 'work', 14 * 60, 16 * 60, {2, 3}),
        slot('a', 'work', 9 * 60, 11 * 60, {3, 2}),
        slot('c', 'work', 8 * 60, 9 * 60, {2}),
        slot('d', 'study', 20 * 60, 21 * 60, {2, 3}),
      ]);
      expect(entries, hasLength(3));
      // Ordered by earliest start: work{2}, work{2,3}, study{2,3}.
      expect(entries[0].slots.map((s) => s.id), ['c']);
      expect(entries[1].slots.map((s) => s.id), ['a', 'b']);
      expect(entries[1].totalMinutes, 240);
      expect(entries[2].categoryId, 'study');
    });
  });
}
