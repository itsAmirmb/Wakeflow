/// One occurrence of a [PlanSlot] on a given calendar day.
typedef PlanOccurrence = ({PlanSlot slot, DateTime start, DateTime end});

/// All the time ranges the user gave one category on the same weekdays. Slots
/// are stored one per range; slots with the same category and weekdays are
/// shown and edited together as one entry.
class PlanEntry {
  final String categoryId;
  final Set<int> weekdays;

  /// Sorted by start time.
  final List<PlanSlot> slots;

  const PlanEntry({
    required this.categoryId,
    required this.weekdays,
    required this.slots,
  });

  int get totalMinutes => slots.fold(0, (sum, s) => sum + s.durationMinutes);

  static String _key(PlanSlot s) =>
      '${s.categoryId}|${(s.weekdays.toList()..sort()).join(',')}';

  /// Groups slots into entries, ordered by their earliest start.
  static List<PlanEntry> group(Iterable<PlanSlot> slots) {
    final byKey = <String, List<PlanSlot>>{};
    for (final s in slots) {
      byKey.putIfAbsent(_key(s), () => []).add(s);
    }
    final entries = [
      for (final list in byKey.values)
        PlanEntry(
          categoryId: list.first.categoryId,
          weekdays: list.first.weekdays,
          slots: [...list]
            ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes)),
        ),
    ]..sort((a, b) => a.slots.first.startMinutes.compareTo(
        b.slots.first.startMinutes,
      ));
    return entries;
  }
}

/// A suggestion for how to spend part of the day: "on these weekdays, from
/// this time to that time, work on this category". It is only a hint shown on
/// the clock; it never creates blocks or changes the routine.
///
/// Times are minutes after midnight. An end that is not after the start means
/// the slot runs past midnight (22:00-01:00); equal times are not allowed.
class PlanSlot {
  final String id;
  final String categoryId;
  final int startMinutes;
  final int endMinutes;

  /// DateTime.weekday values (1 = Monday ... 7 = Sunday) the slot starts on.
  final Set<int> weekdays;

  const PlanSlot({
    required this.id,
    required this.categoryId,
    required this.startMinutes,
    required this.endMinutes,
    this.weekdays = const {},
  });

  static const int _day = 24 * 60;

  bool get endsNextDay => endMinutes <= startMinutes;

  /// Length in minutes (0 only for an invalid slot with equal times).
  int get durationMinutes =>
      endsNextDay ? endMinutes + _day - startMinutes : endMinutes - startMinutes;

  bool get isValid => startMinutes != endMinutes && weekdays.isNotEmpty;

  bool occursOn(DateTime day) => weekdays.contains(day.weekday);

  /// The time span of the occurrence that starts on [day].
  ({DateTime start, DateTime end}) intervalOn(DateTime day) {
    final start = DateTime(
      day.year,
      day.month,
      day.day,
      startMinutes ~/ 60,
      startMinutes % 60,
    );
    return (start: start, end: start.add(Duration(minutes: durationMinutes)));
  }

  /// Every occurrence that overlaps [from]..[to]. Occurrences are looked up by
  /// the calendar day they start on, starting one day early so a slot that
  /// began before midnight is not missed. Sorted by start time.
  static List<PlanOccurrence> occurrencesBetween(
    Iterable<PlanSlot> slots,
    DateTime from,
    DateTime to,
  ) {
    final found = <PlanOccurrence>[];
    for (var i = -1; i < 3; i++) {
      final day = DateTime(from.year, from.month, from.day + i);
      if (!day.isBefore(to)) break;
      for (final slot in slots) {
        if (!slot.isValid || !slot.occursOn(day)) continue;
        final span = slot.intervalOn(day);
        if (span.end.isAfter(from) && span.start.isBefore(to)) {
          found.add((slot: slot, start: span.start, end: span.end));
        }
      }
    }
    found.sort((a, b) => a.start.compareTo(b.start));
    return found;
  }

  /// True when the two slots share time on some weekday (including a slot
  /// that runs past midnight into the next day).
  bool overlaps(PlanSlot other) {
    for (final a in weekdays) {
      for (final b in other.weekdays) {
        // Where `other` starts relative to the day `this` starts on.
        final shift = switch ((b - a) % 7) {
          0 => 0,
          1 => _day,
          6 => -_day,
          _ => null,
        };
        if (shift == null) continue;
        final aStart = startMinutes;
        final aEnd = startMinutes + durationMinutes;
        final bStart = other.startMinutes + shift;
        final bEnd = bStart + other.durationMinutes;
        if (aStart < bEnd && bStart < aEnd) return true;
      }
    }
    return false;
  }

  PlanSlot copyWith({
    String? categoryId,
    int? startMinutes,
    int? endMinutes,
    Set<int>? weekdays,
  }) => PlanSlot(
    id: id,
    categoryId: categoryId ?? this.categoryId,
    startMinutes: startMinutes ?? this.startMinutes,
    endMinutes: endMinutes ?? this.endMinutes,
    weekdays: weekdays ?? this.weekdays,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'categoryId': categoryId,
    'startMinutes': startMinutes,
    'endMinutes': endMinutes,
    'weekdays': (weekdays.toList()..sort()).join(','),
  };

  factory PlanSlot.fromMap(Map<String, Object?> map) => PlanSlot(
    id: map['id'] as String,
    categoryId: map['categoryId'] as String,
    startMinutes: map['startMinutes'] as int,
    endMinutes: map['endMinutes'] as int,
    weekdays: {
      for (final part in ((map['weekdays'] as String?) ?? '').split(','))
        if (int.tryParse(part) case final day? when day >= 1 && day <= 7) day,
    },
  );
}
