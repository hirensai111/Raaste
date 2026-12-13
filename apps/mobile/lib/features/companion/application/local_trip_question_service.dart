import 'package:raaste/features/destination/domain/models/destination_guide.dart';
import 'package:raaste/features/trip/domain/models/saved_trip.dart';

class LocalTripQuestionService {
  const LocalTripQuestionService();

  String? answer({
    required SavedTrip trip,
    required String question,
    DateTime? now,
  }) {
    final normalized = _normalize(question);
    if (normalized.isEmpty ||
        _looksLikeEdit(normalized) ||
        _looksLikeAlternativeRequest(normalized)) {
      return null;
    }

    final guide = trip.guide;
    final askedDay = _requestedDayNumber(
      normalized,
      guide.itineraryDays.length,
    );

    if (_asksForStay(normalized)) return _stayAnswer(guide);
    if (_asksForTripBasics(normalized)) return _tripBasicsAnswer(trip);
    if (_asksForMealPlan(normalized)) {
      return _mealPlanAnswer(guide, requestedDay: askedDay);
    }
    if (_asksForToday(normalized)) {
      return _relativeDayAnswer(
        trip,
        guide,
        now ?? DateTime.now(),
        offsetDays: 0,
      );
    }
    if (_asksForTomorrow(normalized)) {
      return _relativeDayAnswer(
        trip,
        guide,
        now ?? DateTime.now(),
        offsetDays: 1,
      );
    }
    if (_asksForNext(normalized)) {
      return _nextStopAnswer(trip, guide, now ?? DateTime.now());
    }

    final matchedStop = _matchedStop(guide, normalized);
    if (matchedStop != null && _asksForStopDetail(normalized)) {
      return _stopDetailAnswer(matchedStop);
    }

    if (askedDay != null) return _dayPlanAnswer(guide, askedDay);
    if (_asksForFullPlan(normalized)) return _fullPlanAnswer(guide);

    return null;
  }

  bool _looksLikeEdit(String text) {
    return RegExp(
      r'\b(replace|swap|edit|update|modify|switch|substitute|instead|remove|skip|move|retime|add|use|put|change|regenerate|revise|reroute|optimi[sz]e)\b',
    ).hasMatch(text);
  }

  bool _looksLikeAlternativeRequest(String text) {
    return RegExp(
      r'\b(alternative|alternatives|option|options|suggest|recommend|find another|show another|other places|other restaurants|other malls)\b',
    ).hasMatch(text);
  }

  bool _asksForStay(String text) {
    return RegExp(
      r'\b(stay|hotel|base|where am i staying|where are we staying)\b',
    ).hasMatch(text);
  }

  bool _asksForTripBasics(String text) {
    return RegExp(
      r'\b(date|dates|arrival|arrive|landing|departure|depart|people|travellers|travelers|pace|interest|interests|diet|dietary|travel mode)\b',
    ).hasMatch(text);
  }

  bool _asksForMealPlan(String text) {
    return RegExp(
      r'\b(food|meal|meals|breakfast|lunch|dinner|snack|restaurant|restaurants|cafe|cafes|eat)\b',
    ).hasMatch(text);
  }

  bool _asksForToday(String text) {
    return RegExp(
      r"\b(today|tonight|this evening|todays|today's)\b",
    ).hasMatch(text);
  }

  bool _asksForTomorrow(String text) {
    return RegExp(r"\b(tomorrow|tomorrows|tomorrow's)\b").hasMatch(text);
  }

  bool _asksForNext(String text) {
    return RegExp(
      r'\b(next|now|after this|what should i do now|what is next)\b',
    ).hasMatch(text);
  }

  bool _asksForStopDetail(String text) {
    return RegExp(
      r'\b(when|time|timing|where|what|tell me|details?|planned|schedule)\b',
    ).hasMatch(text);
  }

  bool _asksForFullPlan(String text) {
    return RegExp(
      r'\b(plan|itinerary|schedule|what are we doing|where are we going|places planned|trip overview|overview)\b',
    ).hasMatch(text);
  }

  String _stayAnswer(DestinationGuide guide) {
    final stay = guide.intake.stayNameOrAddress.trim();
    if (stay.isEmpty) {
      return 'I do not see a saved stay or hotel for this trip yet.';
    }
    return 'Your saved stay/base is $stay.';
  }

  String _tripBasicsAnswer(SavedTrip trip) {
    final intake = trip.guide.intake;
    final dates = _firstNonEmpty([trip.dates, intake.dates], 'Not saved');
    final interests =
        intake.interests.isEmpty
            ? 'Not specified'
            : intake.interests.join(', ');
    final dietary =
        intake.dietaryPreference.trim().isEmpty
            ? 'Not specified'
            : intake.dietaryPreference.trim();

    return [
      'Trip basics for ${trip.destinationName}:',
      'Dates: $dates',
      'Arrival: ${_emptyAs(intake.landingTime, 'Not saved')}',
      'Departure: ${_emptyAs(intake.departureTime, 'Not saved')}',
      'Travellers: ${trip.peopleCount}',
      'Travel mode: ${_emptyAs(intake.travelMode, 'Not specified')}',
      'Pace: ${_emptyAs(intake.pacePreference, 'Not specified')}',
      'Interests: $interests',
      'Dietary preference: $dietary',
    ].join('\n');
  }

  String _mealPlanAnswer(DestinationGuide guide, {int? requestedDay}) {
    final days =
        requestedDay == null
            ? guide.itineraryDays
            : guide.itineraryDays
                .where((day) => day.dayNumber == requestedDay)
                .toList();
    final lines = <String>[];

    for (final day in days) {
      final meals = day.stops.where(_isMealStop).toList();
      if (meals.isEmpty) continue;
      lines.add('Day ${day.dayNumber}:');
      for (final stop in meals) {
        lines.add('${_timePrefix(stop)}${stop.title}');
      }
    }

    if (lines.isEmpty) {
      final suffix =
          requestedDay == null ? 'this itinerary' : 'Day $requestedDay';
      return 'I do not see a dedicated meal stop saved for $suffix.';
    }

    return 'Saved meal plan:\n${lines.join('\n')}';
  }

  String _relativeDayAnswer(
    SavedTrip trip,
    DestinationGuide guide,
    DateTime now, {
    required int offsetDays,
  }) {
    final range = _parseTripDateRange(
      _firstNonEmpty([trip.dates, guide.intake.dates], ''),
      now,
    );
    final target = _dateOnly(now.add(Duration(days: offsetDays)));
    if (range == null) {
      return 'I can answer that, but I cannot safely map ${offsetDays == 0 ? 'today' : 'tomorrow'} to a trip day from the saved dates. Ask me "what is the plan for Day 1" or any specific day number.';
    }
    if (!range.contains(target)) {
      return 'Your saved trip dates are ${_firstNonEmpty([trip.dates, guide.intake.dates], 'not saved')}, so ${offsetDays == 0 ? 'today' : 'tomorrow'} is not inside this trip. Ask for a specific day like "Day 1 plan" and I will show it.';
    }
    return _dayPlanAnswer(guide, range.dayNumber(target));
  }

  String _nextStopAnswer(SavedTrip trip, DestinationGuide guide, DateTime now) {
    final range = _parseTripDateRange(
      _firstNonEmpty([trip.dates, guide.intake.dates], ''),
      now,
    );
    final today = _dateOnly(now);
    final dayNumber =
        range != null && range.contains(today) ? range.dayNumber(today) : 1;
    var day = _dayByNumber(guide, dayNumber);
    if (day == null && guide.itineraryDays.isNotEmpty) {
      day = guide.itineraryDays.first;
    }
    final selectedDay = day;
    if (selectedDay == null || selectedDay.stops.isEmpty) {
      return 'I do not see any saved stops in this itinerary yet.';
    }

    final currentMinutes = now.hour * 60 + now.minute;
    final next = selectedDay.stops.firstWhere((stop) {
      final minutes = _startMinutes(stop.time);
      return minutes != null && minutes >= currentMinutes;
    }, orElse: () => selectedDay.stops.first);
    return 'Next in the saved itinerary: Day ${selectedDay.dayNumber}, ${_timePrefix(next)}${next.title}. ${_shortDescription(next)}';
  }

  String _stopDetailAnswer(_MatchedStop match) {
    final stop = match.stop;
    return 'Day ${match.day.dayNumber}: ${_timePrefix(stop)}${stop.title}. ${_shortDescription(stop)}';
  }

  String _dayPlanAnswer(DestinationGuide guide, int dayNumber) {
    final day = _dayByNumber(guide, dayNumber);
    if (day == null) {
      return 'I do not see Day $dayNumber in this saved itinerary.';
    }

    final lines = <String>[
      'Day ${day.dayNumber}: ${_emptyAs(day.title, 'Saved plan')}',
    ];
    if (day.subtitle.trim().isNotEmpty) lines.add(day.subtitle.trim());
    for (final stop in day.stops) {
      lines.add('${_timePrefix(stop)}${stop.title}');
    }
    return lines.join('\n');
  }

  String _fullPlanAnswer(DestinationGuide guide) {
    if (guide.itineraryDays.isEmpty) {
      return 'I do not see any saved itinerary days for this trip yet.';
    }

    final lines = <String>[];
    final summary = guide.overview.summary.trim();
    if (summary.isNotEmpty) lines.add(summary);
    for (final day in guide.itineraryDays) {
      final firstStops = day.stops
          .take(3)
          .map((stop) => stop.title.trim())
          .where((title) => title.isNotEmpty);
      final stopSummary =
          firstStops.isEmpty ? 'No stops saved' : firstStops.join(' -> ');
      lines.add(
        'Day ${day.dayNumber}: ${_emptyAs(day.title, 'Plan')} - $stopSummary',
      );
    }
    return lines.join('\n');
  }

  int? _requestedDayNumber(String text, int maxDays) {
    final numeric = RegExp(r'\bday\s*(\d{1,2})\b').firstMatch(text);
    final value = int.tryParse(numeric?.group(1) ?? '');
    if (value != null) return value;

    final shortNumeric = RegExp(r'\bd\s*(\d{1,2})\b').firstMatch(text);
    final shortValue = int.tryParse(shortNumeric?.group(1) ?? '');
    if (shortValue != null) return shortValue;

    const ordinals = {
      'first': 1,
      'second': 2,
      'third': 3,
      'fourth': 4,
      'fifth': 5,
      'sixth': 6,
      'seventh': 7,
      'eighth': 8,
      'ninth': 9,
      'tenth': 10,
    };
    for (final entry in ordinals.entries) {
      if (RegExp('\\b${entry.key}\\s+day\\b').hasMatch(text)) {
        return entry.value;
      }
    }
    if (RegExp(r'\b(last|final)\s+day\b').hasMatch(text)) return maxDays;
    return null;
  }

  ItineraryDay? _dayByNumber(DestinationGuide guide, int dayNumber) {
    for (final day in guide.itineraryDays) {
      if (day.dayNumber == dayNumber) return day;
    }
    return null;
  }

  _MatchedStop? _matchedStop(DestinationGuide guide, String text) {
    final tokens = _queryTokens(text);
    if (tokens.isEmpty) return null;
    _MatchedStop? best;
    var bestScore = 0;

    for (final day in guide.itineraryDays) {
      for (final stop in day.stops) {
        final title = _normalize(stop.title);
        final description = _normalize(stop.description);
        var score = 0;
        for (final token in tokens) {
          if (title.split(' ').contains(token)) score += 3;
          if (description.contains(token)) score += 1;
        }
        if (score > bestScore) {
          bestScore = score;
          best = _MatchedStop(day: day, stop: stop);
        }
      }
    }

    return bestScore >= 3 ? best : null;
  }

  List<String> _queryTokens(String text) {
    const stopWords = {
      'what',
      'when',
      'where',
      'time',
      'timing',
      'is',
      'are',
      'am',
      'we',
      'i',
      'my',
      'our',
      'the',
      'a',
      'an',
      'to',
      'for',
      'on',
      'in',
      'at',
      'of',
      'planned',
      'plan',
      'details',
      'tell',
      'me',
      'about',
      'day',
    };
    return text
        .split(RegExp(r'[^a-z0-9]+'))
        .where((token) => token.length > 2 && !stopWords.contains(token))
        .toList();
  }

  bool _isMealStop(ItineraryStop stop) {
    final text = _normalize('${stop.type} ${stop.title} ${stop.description}');
    return RegExp(
      r'\b(food|meal|breakfast|lunch|dinner|snack|restaurant|cafe|biryani|eatery|sweet|ice cream|confection)\b',
    ).hasMatch(text);
  }

  String _timePrefix(ItineraryStop stop) {
    final time = stop.time.trim();
    return time.isEmpty ? '' : '$time - ';
  }

  String _shortDescription(ItineraryStop stop) {
    final description = stop.description.trim();
    if (description.isEmpty) return 'No extra detail is saved for this stop.';
    if (description.length <= 180) return description;
    return '${description.substring(0, 177).trimRight()}...';
  }

  int? _startMinutes(String time) {
    final match = RegExp(
      r'\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b',
      caseSensitive: false,
    ).firstMatch(time);
    if (match == null) return null;
    var hour = int.tryParse(match.group(1) ?? '');
    final minute = int.tryParse(match.group(2) ?? '0') ?? 0;
    final period = match.group(3)?.toLowerCase();
    if (hour == null || hour < 1 || hour > 12 || minute > 59) return null;
    if (period == 'pm' && hour != 12) hour += 12;
    if (period == 'am' && hour == 12) hour = 0;
    return hour * 60 + minute;
  }

  String _firstNonEmpty(List<String> values, String fallback) {
    for (final value in values) {
      final trimmed = value.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return fallback;
  }

  String _emptyAs(String value, String fallback) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? fallback : trimmed;
  }

  String _normalize(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  _TripDateRange? _parseTripDateRange(String raw, DateTime now) {
    var text = raw.trim().toLowerCase();
    if (text.isEmpty) return null;

    text = text
        .replaceAll(',', ' ')
        .replaceAll('.', ' ')
        .replaceAll('until', 'to')
        .replaceAll('till', 'to')
        .replaceAll('through', 'to')
        .replaceAll('–', '-')
        .replaceAll('—', '-')
        .replaceAllMapped(
          RegExp(r'(\d)(st|nd|rd|th)([a-z])'),
          (m) => '${m[1]}${m[2]} ${m[3]}',
        )
        .replaceAllMapped(
          RegExp(r'(\d)(?!st\b|nd\b|rd\b|th\b)([a-z])'),
          (m) => '${m[1]} ${m[2]}',
        )
        .replaceAll(RegExp(r'\s+'), ' ');

    final fallbackYear = _extractYear(text) ?? now.year;
    final isoMatches =
        RegExp(
          r'\b(20\d{2})[-/](\d{1,2})[-/](\d{1,2})\b',
        ).allMatches(text).toList();
    if (isoMatches.length >= 2) {
      return _buildDateRange(
        _intValue(isoMatches.first.group(1)),
        _intValue(isoMatches.first.group(2)),
        _intValue(isoMatches.first.group(3)),
        _intValue(isoMatches[1].group(1)),
        _intValue(isoMatches[1].group(2)),
        _intValue(isoMatches[1].group(3)),
      );
    }

    final numericRange = RegExp(
      r'\b(\d{1,2})[/-](\d{1,2})(?:[/-](\d{2,4}))?\s*(?:-|to)\s*(\d{1,2})[/-](\d{1,2})(?:[/-](\d{2,4}))?\b',
    ).firstMatch(text);
    if (numericRange != null) {
      final startYear = _normalizeYear(numericRange.group(3), fallbackYear);
      final endYear = _normalizeYear(numericRange.group(6), startYear);
      return _buildDateRange(
        startYear,
        _intValue(numericRange.group(2)),
        _intValue(numericRange.group(1)),
        endYear,
        _intValue(numericRange.group(5)),
        _intValue(numericRange.group(4)),
      );
    }

    final dayMonthRange = RegExp(
      '\\b(\\d{1,2})(?:st|nd|rd|th)?\\s+($_monthPattern)\\s*(?:-|to)\\s*(\\d{1,2})(?:st|nd|rd|th)?(?:\\s+($_monthPattern))?\\b',
    ).firstMatch(text);
    if (dayMonthRange != null) {
      final startMonth = _monthNumber(dayMonthRange.group(2));
      final endMonth = _monthNumber(dayMonthRange.group(4)) ?? startMonth;
      if (startMonth != null && endMonth != null) {
        return _buildDateRange(
          fallbackYear,
          startMonth,
          _intValue(dayMonthRange.group(1)),
          fallbackYear,
          endMonth,
          _intValue(dayMonthRange.group(3)),
        );
      }
    }

    final dayRangeMonth = RegExp(
      '\\b(\\d{1,2})(?:st|nd|rd|th)?\\s*(?:-|to)\\s*(\\d{1,2})(?:st|nd|rd|th)?\\s+($_monthPattern)\\b',
    ).firstMatch(text);
    if (dayRangeMonth != null) {
      final month = _monthNumber(dayRangeMonth.group(3));
      if (month != null) {
        return _buildDateRange(
          fallbackYear,
          month,
          _intValue(dayRangeMonth.group(1)),
          fallbackYear,
          month,
          _intValue(dayRangeMonth.group(2)),
        );
      }
    }

    final singleDay = RegExp(
      '\\b(\\d{1,2})(?:st|nd|rd|th)?\\s+($_monthPattern)\\b',
    ).firstMatch(text);
    if (singleDay != null) {
      final month = _monthNumber(singleDay.group(2));
      if (month != null) {
        return _buildDateRange(
          fallbackYear,
          month,
          _intValue(singleDay.group(1)),
          fallbackYear,
          month,
          _intValue(singleDay.group(1)),
        );
      }
    }

    return null;
  }

  int? _extractYear(String text) {
    final match = RegExp(r'\b(20\d{2}|19\d{2})\b').firstMatch(text);
    return int.tryParse(match?.group(1) ?? '');
  }

  int _normalizeYear(String? rawYear, int fallbackYear) {
    final parsed = int.tryParse(rawYear ?? '');
    if (parsed == null) return fallbackYear;
    return parsed < 100 ? 2000 + parsed : parsed;
  }

  int _intValue(String? value) => int.tryParse(value ?? '') ?? 1;

  _TripDateRange? _buildDateRange(
    int startYear,
    int startMonth,
    int startDay,
    int endYear,
    int endMonth,
    int endDay,
  ) {
    final start = _safeDate(startYear, startMonth, startDay);
    var end = _safeDate(endYear, endMonth, endDay);
    if (start == null || end == null) return null;
    if (end.isBefore(start)) {
      end = _safeDate(end.year + 1, end.month, end.day);
    }
    if (end == null) return null;
    return _TripDateRange(start: start, end: end);
  }

  DateTime? _safeDate(int year, int month, int day) {
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final value = DateTime(year, month, day);
    if (value.year != year || value.month != month || value.day != day) {
      return null;
    }
    return _dateOnly(value);
  }

  DateTime _dateOnly(DateTime value) {
    return DateTime(value.year, value.month, value.day);
  }
}

class _MatchedStop {
  final ItineraryDay day;
  final ItineraryStop stop;

  const _MatchedStop({required this.day, required this.stop});
}

class _TripDateRange {
  final DateTime start;
  final DateTime end;

  const _TripDateRange({required this.start, required this.end});

  int get totalDays => end.difference(start).inDays + 1;

  bool contains(DateTime value) {
    final day = DateTime(value.year, value.month, value.day);
    return !day.isBefore(start) && !day.isAfter(end);
  }

  int dayNumber(DateTime value) {
    final day = DateTime(value.year, value.month, value.day);
    return (day.difference(start).inDays + 1).clamp(1, totalDays).toInt();
  }
}

const _monthPattern =
    'jan|january|feb|february|mar|march|apr|april|may|jun|june|jul|july|aug|august|sep|sept|september|oct|october|nov|november|dec|december';

const _monthNumbers = {
  'jan': 1,
  'january': 1,
  'feb': 2,
  'february': 2,
  'mar': 3,
  'march': 3,
  'apr': 4,
  'april': 4,
  'may': 5,
  'jun': 6,
  'june': 6,
  'jul': 7,
  'july': 7,
  'aug': 8,
  'august': 8,
  'sep': 9,
  'sept': 9,
  'september': 9,
  'oct': 10,
  'october': 10,
  'nov': 11,
  'november': 11,
  'dec': 12,
  'december': 12,
};

int? _monthNumber(String? value) => _monthNumbers[value?.trim().toLowerCase()];
