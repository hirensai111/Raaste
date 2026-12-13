import 'package:geolocator/geolocator.dart';
import 'package:raaste/features/destination/domain/models/destination_guide.dart';
import 'package:raaste/features/trip/domain/models/saved_trip.dart';

class LocalLocationQuestionService {
  const LocalLocationQuestionService();

  bool isLocationQuestion(String question) {
    final text = _normalize(question);
    return text.contains('near me') ||
        text.contains('nearby') ||
        text.contains('around me') ||
        text.contains('from my location') ||
        text.contains('from here') ||
        text.contains('current location') ||
        RegExp(
          r'\b(how do i|how can i|how to)\s+(reach|get to|go to)\b',
        ).hasMatch(text) ||
        RegExp(r'\b(direction|directions|route|navigate)\b').hasMatch(text);
  }

  LocalLocationAnswer answer({
    required SavedTrip trip,
    required Map<String, dynamic> researchContext,
    required String question,
    required double userLat,
    required double userLon,
  }) {
    final normalized = _normalize(question);
    final candidates = _buildCandidates(trip, researchContext);

    if (_asksForNearbyFood(normalized)) {
      return _nearbyFoodAnswer(
        trip: trip,
        candidates: candidates,
        question: normalized,
        userLat: userLat,
        userLon: userLon,
      );
    }

    if (_asksForNearbyPlaces(normalized)) {
      return _nearbyPlacesAnswer(
        trip: trip,
        candidates: candidates,
        userLat: userLat,
        userLon: userLon,
      );
    }

    return _routeAnswer(
      trip: trip,
      candidates: candidates,
      question: question,
      normalizedQuestion: normalized,
      userLat: userLat,
      userLon: userLon,
      researchContext: researchContext,
    );
  }

  LocalLocationAnswer _nearbyFoodAnswer({
    required SavedTrip trip,
    required List<_LocationCandidate> candidates,
    required String question,
    required double userLat,
    required double userLon,
  }) {
    final wantsCafe = RegExp(
      r'\b(cafe|cafes|coffee|chai|tea|bakery|bakeries)\b',
    ).hasMatch(question);
    final wantsRestaurant = RegExp(
      r'\b(restaurant|restaurants|restraunt|restraunts|food|eat|lunch|dinner|breakfast)\b',
    ).hasMatch(question);
    final queryType =
        wantsCafe && !wantsRestaurant
            ? 'cafes'
            : wantsRestaurant && !wantsCafe
            ? 'restaurants'
            : 'cafes and restaurants';
    final nearby =
        _rankByDistance(
          candidates
              .where(
                (candidate) =>
                    candidate.hasCoordinates && candidate.matchesFoodIntent,
              )
              .toList(),
          userLat,
          userLon,
        ).take(3).toList();
    final researched =
        candidates
            .where(
              (candidate) =>
                  candidate.matchesFoodIntent &&
                  candidate.mapsQuery.trim().isNotEmpty,
            )
            .toList();
    final namedResearch = _dedupeByTitle(researched).take(4).toList();

    final lines = <String>[
      'I got your current location. For live $queryType near you, Google Maps is best because cafe/restaurant availability changes minute to minute.',
    ];

    if (nearby.isNotEmpty) {
      lines.add('Closest saved Raaste food stops I can verify:');
      for (var i = 0; i < nearby.length; i++) {
        final candidate = nearby[i];
        lines.add(
          '${i + 1}. ${candidate.title} - ${_distanceLabel(candidate.distanceMeters!)} away${_areaSuffix(candidate)}.',
        );
      }
    }

    if (namedResearch.isNotEmpty) {
      lines.add('Researched ${trip.destinationName} picks to compare:');
      for (var i = 0; i < namedResearch.length; i++) {
        final item = namedResearch[i];
        lines.add('${i + 1}. ${item.title}${_areaSuffix(item)}');
      }
    }

    final mapsQuery = '$queryType near $userLat,$userLon';
    return LocalLocationAnswer(
      text: lines.join('\n'),
      action: LocalLocationAction.search(
        label: 'Open $queryType near me',
        query: mapsQuery,
        originLat: userLat,
        originLon: userLon,
      ),
    );
  }

  LocalLocationAnswer _nearbyPlacesAnswer({
    required SavedTrip trip,
    required List<_LocationCandidate> candidates,
    required double userLat,
    required double userLon,
  }) {
    final nearby =
        _rankByDistance(
          candidates.where((candidate) => candidate.hasCoordinates).toList(),
          userLat,
          userLon,
        ).take(4).toList();

    if (nearby.isEmpty) {
      return LocalLocationAnswer(
        text:
            'I got your current location, but this saved research does not have enough verified coordinates to rank nearby places. I can open Google Maps around you instead.',
        action: LocalLocationAction.search(
          label: 'Open places near me',
          query: 'places to visit near $userLat,$userLon',
          originLat: userLat,
          originLon: userLon,
        ),
      );
    }

    final lines = <String>[
      'Closest saved Raaste places near your current location:',
    ];
    for (var i = 0; i < nearby.length; i++) {
      final item = nearby[i];
      lines.add(
        '${i + 1}. ${item.title} - ${_distanceLabel(item.distanceMeters!)} away${_areaSuffix(item)}',
      );
    }
    return LocalLocationAnswer(
      text: lines.join('\n'),
      action: LocalLocationAction.search(
        label: 'Open nearby places',
        query: 'places to visit near $userLat,$userLon',
        originLat: userLat,
        originLon: userLon,
      ),
    );
  }

  LocalLocationAnswer _routeAnswer({
    required SavedTrip trip,
    required List<_LocationCandidate> candidates,
    required String question,
    required String normalizedQuestion,
    required double userLat,
    required double userLon,
    required Map<String, dynamic> researchContext,
  }) {
    final target = _extractRouteTarget(question);
    final matched = _bestRouteMatch(candidates, target, normalizedQuestion);
    final destinationQuery =
        matched?.mapsDestinationQuery ??
        [
          target.trim().isEmpty ? question.trim() : target.trim(),
          trip.destinationName,
        ].where((part) => part.trim().isNotEmpty).join(', ');
    final placeName =
        matched?.title ??
        (target.trim().isEmpty ? destinationQuery : target.trim());
    final transportNote = _transportNote(researchContext);
    final source =
        matched == null
            ? 'I do not have a confident saved-research match for "$placeName", so I will hand it to Google Maps as a search destination.'
            : 'I found $placeName in your saved ${trip.destinationName} trip/research.';

    final lines = <String>[
      source,
      'Tap directions and Google Maps will route from your current location.',
    ];
    if (matched?.hasCoordinates == true) {
      lines.add(
        'Saved coordinate distance: ${_distanceLabel(_distanceMeters(userLat, userLon, matched!.lat!, matched.lon!))} straight-line, so road travel will be longer.',
      );
    }
    if (transportNote.isNotEmpty) lines.add(transportNote);

    return LocalLocationAnswer(
      text: lines.join('\n'),
      action: LocalLocationAction.directions(
        label: 'Open directions',
        query: destinationQuery,
        originLat: userLat,
        originLon: userLon,
      ),
    );
  }

  bool _asksForNearbyFood(String text) {
    final asksNear =
        text.contains('near me') ||
        text.contains('nearby') ||
        text.contains('around me');
    final food = RegExp(
      r'\b(cafe|cafes|coffee|chai|tea|restaurant|restaurants|restraunt|restraunts|food|eat|lunch|dinner|breakfast|bakery|bakeries)\b',
    ).hasMatch(text);
    return asksNear && food;
  }

  bool _asksForNearbyPlaces(String text) {
    final asksNear =
        text.contains('near me') ||
        text.contains('nearby') ||
        text.contains('around me');
    return asksNear;
  }

  List<_LocationCandidate> _buildCandidates(
    SavedTrip trip,
    Map<String, dynamic> researchContext,
  ) {
    final items = <_LocationCandidate>[];
    _collectGuideCandidates(trip.guide, items);
    _collectResearchCandidates(researchContext, 'research', items);
    return _dedupeByTitle(items).toList();
  }

  void _collectGuideCandidates(
    DestinationGuide guide,
    List<_LocationCandidate> items,
  ) {
    for (final day in guide.itineraryDays) {
      for (final stop in day.stops) {
        final title = stop.title.trim();
        if (title.isEmpty) continue;
        items.add(
          _LocationCandidate(
            title: title,
            category: _categoryFromText(
              '${stop.type} ${stop.title} ${stop.description}',
            ),
            description: stop.description,
            area: 'Day ${day.dayNumber}',
            mapsQuery:
                stop.lat != null && stop.lon != null
                    ? '${stop.lat},${stop.lon}'
                    : '$title, ${guide.destinationName}',
            lat: stop.lat,
            lon: stop.lon,
            sourceRank: 0,
          ),
        );
      }
    }
  }

  void _collectResearchCandidates(
    Object? value,
    String path,
    List<_LocationCandidate> items,
  ) {
    if (value is List) {
      for (var i = 0; i < value.length; i++) {
        _collectResearchCandidates(value[i], '$path[$i]', items);
      }
      return;
    }

    if (value is! Map) return;
    final map = Map<String, dynamic>.from(value);
    final title = _titleForMap(map);
    if (title != null && _looksLikePlace(map, path)) {
      final location = _map(map['location']);
      final coordinates = _map(map['coordinates']);
      final text = _mapText(map);
      items.add(
        _LocationCandidate(
          title: title,
          category: _categoryFromText('$path $text'),
          description: _firstText(map, const [
            'raaste_recommendation_reason',
            'why_worth_it',
            'description',
            'speciality',
            'local_tip',
            'why',
          ]),
          area: _firstText(location, const ['area', 'landmark', 'address']),
          mapsQuery:
              _firstText(location, const [
                    'google_maps_searchable',
                    'google_maps_query',
                    'address',
                  ]).trim().isNotEmpty
                  ? _firstText(location, const [
                    'google_maps_searchable',
                    'google_maps_query',
                    'address',
                  ])
                  : title,
          lat: _asDouble(coordinates['lat']) ?? _asDouble(location['lat']),
          lon:
              _asDouble(coordinates['lon']) ??
              _asDouble(coordinates['lng']) ??
              _asDouble(location['lon']) ??
              _asDouble(location['lng']),
          sourceRank: path.contains('restaurantResearch') ? 1 : 2,
        ),
      );
    }

    for (final entry in map.entries) {
      _collectResearchCandidates(entry.value, '$path.${entry.key}', items);
    }
  }

  _LocationCandidate? _bestRouteMatch(
    List<_LocationCandidate> candidates,
    String target,
    String normalizedQuestion,
  ) {
    final targetTokens = _tokens(target.isEmpty ? normalizedQuestion : target);
    if (targetTokens.isEmpty) return null;
    _LocationCandidate? best;
    var bestScore = 0;

    for (final candidate in candidates) {
      final title = _normalize(candidate.title);
      final haystack = _normalize(
        '${candidate.title} ${candidate.area} ${candidate.description}',
      );
      var score = 0;
      for (final token in targetTokens) {
        if (title.split(' ').contains(token)) score += 4;
        if (title.contains(token)) score += 2;
        if (haystack.contains(token)) score += 1;
      }
      if (score > bestScore) {
        bestScore = score;
        best = candidate;
      }
    }

    return bestScore >= 3 ? best : null;
  }

  String _extractRouteTarget(String question) {
    var target = question;
    target = target.replaceAll(
      RegExp(
        r'\b(how do i|how can i|how to|best way to|directions?|route|navigate|go|get|reach|travel)\b',
        caseSensitive: false,
      ),
      ' ',
    );
    target = target.replaceAll(
      RegExp(
        r'\b(from my location|from here|from current location|my current location|current location|near me|to|the|please)\b',
        caseSensitive: false,
      ),
      ' ',
    );
    return target.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  List<_LocationCandidate> _rankByDistance(
    List<_LocationCandidate> candidates,
    double userLat,
    double userLon,
  ) {
    final ranked =
        candidates
            .map(
              (candidate) => candidate.copyWithDistance(
                _distanceMeters(
                  userLat,
                  userLon,
                  candidate.lat!,
                  candidate.lon!,
                ),
              ),
            )
            .toList();
    ranked.sort((a, b) {
      final distance = a.distanceMeters!.compareTo(b.distanceMeters!);
      if (distance != 0) return distance;
      return a.sourceRank.compareTo(b.sourceRank);
    });
    return ranked;
  }

  Iterable<_LocationCandidate> _dedupeByTitle(
    Iterable<_LocationCandidate> candidates,
  ) {
    final seen = <String>{};
    final results = <_LocationCandidate>[];
    for (final candidate in candidates) {
      final key = _normalize(candidate.title);
      if (key.isEmpty || seen.contains(key)) continue;
      seen.add(key);
      results.add(candidate);
    }
    return results;
  }

  String _transportNote(Map<String, dynamic> researchContext) {
    final research = _map(researchContext['research']);
    final transport = _map(research['local_transport']);
    final primary = _asText(transport['primary_recommendation']);
    final reality = _asText(transport['transport_reality_check']);
    if (primary.isEmpty && reality.isEmpty) return '';
    final combined = [
      primary,
      reality,
    ].where((part) => part.isNotEmpty).join(' ');
    if (combined.length <= 220) return combined;
    return '${combined.substring(0, 217).trimRight()}...';
  }

  bool _looksLikePlace(Map<String, dynamic> map, String path) {
    final text = _mapText(map);
    return path.contains('attraction') ||
        path.contains('hidden') ||
        path.contains('restaurant') ||
        path.contains('malls') ||
        path.contains('shopping') ||
        path.contains('market') ||
        map.containsKey('coordinates') ||
        _map(map['location']).containsKey('google_maps_searchable') ||
        RegExp(
          r'\b(cafe|restaurant|hotel|market|bazaar|mall|fort|temple|museum|lake|park|ghat|point|viewpoint)\b',
        ).hasMatch(_normalize(text));
  }

  String? _titleForMap(Map<String, dynamic> map) {
    for (final key in const [
      'name',
      'title',
      'place',
      'area',
      'restaurant',
      'mall',
      'market',
      'attraction',
      'item',
    ]) {
      final value = _asText(map[key]);
      if (value.isNotEmpty && value.length <= 80) return value;
    }
    return null;
  }

  String _categoryFromText(String value) {
    final text = _normalize(value);
    if (RegExp(r'\b(cafe|coffee|chai|tea|bakery|ice cream)\b').hasMatch(text)) {
      return 'cafe';
    }
    if (RegExp(
      r'\b(restaurant|biryani|kebab|food|meal|lunch|dinner|breakfast|eatery|hotel|dhaba)\b',
    ).hasMatch(text)) {
      return 'restaurant';
    }
    if (RegExp(r'\b(mall|shopping|shop|market|bazaar)\b').hasMatch(text)) {
      return 'shopping';
    }
    return 'place';
  }

  List<String> _tokens(String value) {
    const stopWords = {
      'how',
      'reach',
      'directions',
      'direction',
      'route',
      'from',
      'here',
      'location',
      'current',
      'near',
      'please',
      'can',
      'get',
      'travel',
    };
    return _normalize(value)
        .split(RegExp(r'[^a-z0-9]+'))
        .where((token) => token.length > 2 && !stopWords.contains(token))
        .toList();
  }

  double _distanceMeters(
    double startLat,
    double startLon,
    double endLat,
    double endLon,
  ) {
    return Geolocator.distanceBetween(startLat, startLon, endLat, endLon);
  }

  String _distanceLabel(double meters) {
    if (meters < 1000) return '${meters.round()} m';
    return '${(meters / 1000).toStringAsFixed(1)} km';
  }

  String _areaSuffix(_LocationCandidate candidate) {
    final area = candidate.area.trim();
    return area.isEmpty ? '' : ' ($area)';
  }

  Map<String, dynamic> _map(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return const {};
  }

  String _firstText(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = _asText(map[key]);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  String _mapText(Map<String, dynamic> map) {
    final buffer = StringBuffer();
    void visit(Object? value) {
      if (value is Map) {
        for (final entry in value.entries) {
          visit(entry.value);
        }
      } else if (value is List) {
        for (final item in value) {
          visit(item);
        }
      } else {
        final text = _asText(value);
        if (text.isNotEmpty) buffer.write(' $text');
      }
    }

    visit(map);
    return buffer.toString();
  }

  String _asText(Object? value) => value?.toString().trim() ?? '';

  double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '');
  }

  String _normalize(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

class LocalLocationAnswer {
  final String text;
  final LocalLocationAction? action;

  const LocalLocationAnswer({required this.text, this.action});
}

class LocalLocationAction {
  final LocalLocationActionType type;
  final String label;
  final String query;
  final double originLat;
  final double originLon;

  const LocalLocationAction._({
    required this.type,
    required this.label,
    required this.query,
    required this.originLat,
    required this.originLon,
  });

  factory LocalLocationAction.directions({
    required String label,
    required String query,
    required double originLat,
    required double originLon,
  }) {
    return LocalLocationAction._(
      type: LocalLocationActionType.directions,
      label: label,
      query: query,
      originLat: originLat,
      originLon: originLon,
    );
  }

  factory LocalLocationAction.search({
    required String label,
    required String query,
    required double originLat,
    required double originLon,
  }) {
    return LocalLocationAction._(
      type: LocalLocationActionType.search,
      label: label,
      query: query,
      originLat: originLat,
      originLon: originLon,
    );
  }
}

enum LocalLocationActionType { directions, search }

class _LocationCandidate {
  final String title;
  final String category;
  final String description;
  final String area;
  final String mapsQuery;
  final double? lat;
  final double? lon;
  final int sourceRank;
  final double? distanceMeters;

  const _LocationCandidate({
    required this.title,
    required this.category,
    required this.description,
    required this.area,
    required this.mapsQuery,
    required this.lat,
    required this.lon,
    required this.sourceRank,
    this.distanceMeters,
  });

  bool get hasCoordinates => lat != null && lon != null;

  bool get matchesFoodIntent => category == 'cafe' || category == 'restaurant';

  String get mapsDestinationQuery {
    if (hasCoordinates) return '$lat,$lon';
    if (mapsQuery.trim().isNotEmpty) return mapsQuery.trim();
    return title;
  }

  _LocationCandidate copyWithDistance(double meters) {
    return _LocationCandidate(
      title: title,
      category: category,
      description: description,
      area: area,
      mapsQuery: mapsQuery,
      lat: lat,
      lon: lon,
      sourceRank: sourceRank,
      distanceMeters: meters,
    );
  }
}
