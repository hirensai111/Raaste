import 'dart:convert';

import 'package:raaste/features/destination/domain/models/destination_research.dart';
import 'package:raaste/features/destination/domain/models/place_suggestion.dart';
import 'package:raaste/features/research/research_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Download a small version index first. A removed, expired or superseded
/// document may never silently replace a newer version in offline mode.
class PublishedCatalog {
  final ResearchApi api;
  final SharedPreferences storage;
  late final String _key = 'research.v1.${api.cacheScope}';
  List<Json> _rows = [];
  DateTime? _checked;
  Future<void>? _inFlight;

  PublishedCatalog(this.api, this.storage) {
    try {
      _rows =
          (jsonDecode(storage.getString(_key) ?? '[]') as List)
              .whereType<Json>()
              .where(_valid)
              .toList();
    } on Object {
      _rows = [];
    }
  }

  bool _valid(Json item) {
    final expiry = DateTime.tryParse('${item['expires_on']}T00:00:00Z');
    return item['name'] is String &&
        item['slug'] is String &&
        item['run_id'] is String &&
        item['state'] is String &&
        expiry != null &&
        expiry.isAfter(DateTime.now().toUtc());
  }

  Iterable<PlaceSuggestion> get destinations => _rows.where(_valid).map((row) {
    final state = row['state'] as String;
    return PlaceSuggestion(
      name: row['name'],
      sourceId: row['slug'],
      description: state.isEmpty ? 'India' : '$state, India',
      displayAddress: [
        row['name'],
        if (state.isNotEmpty) state,
        'India',
      ].join(', '),
      lat: (row['lat'] as num?)?.toDouble(),
      lon: (row['lon'] as num?)?.toDouble(),
    );
  });

  void invalidate() => _checked = null;

  Future<void> refresh() {
    final last = _checked;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 2)) {
      return Future.value();
    }
    return _inFlight ??= _download().whenComplete(() => _inFlight = null);
  }

  Future<void> _download() async {
    try {
      final rows = (await api.catalog()).where(_valid).toList();
      final previous = _rows;
      _rows = rows;
      await storage.setString(_key, jsonEncode(rows));
      for (final old in previous) {
        if (!rows.any((r) => r['run_id'] == old['run_id'])) {
          await storage.remove('$_key.${old['slug']}');
        }
      }
      _checked = DateTime.now();
    } on Object {
      // Keep only still-current cached editions while offline.
      _checked = DateTime.now().subtract(const Duration(seconds: 105));
    }
  }

  Future<Json?> document(String slug) async {
    await refresh();
    final meta = _rows.where((r) => r['slug'] == slug && _valid(r)).firstOrNull;
    if (meta == null) return null;
    final path = '$_key.$slug';
    try {
      Json? row;
      final raw = storage.getString(path);
      if (raw != null) {
        try {
          row = jsonDecode(raw) as Json;
        } on Object {
          await storage.remove(path);
        }
      }
      if (row == null || row['run_id'] != meta['run_id'] || !_valid(row)) {
        row = await api.guide(slug);
        if (!_valid(row) || row['slug'] != slug) return null;
        if (row['run_id'] != meta['run_id']) {
          invalidate();
          await refresh();
        }
        // A concurrent refresh may already have withdrawn this edition.
        if (!_rows.any(
          (r) =>
              r['slug'] == slug && r['run_id'] == row!['run_id'] && _valid(r),
        )) {
          return null;
        }
        await storage.setString(path, jsonEncode(row));
      }
      return row;
    } on Object {
      return null;
    }
  }

  Future<DestinationResearch?> load(PlaceSuggestion destination) async {
    final slug = destination.sourceId;
    final row = await document(slug);
    if (row == null) return null;
    try {
      final document = row['document'] as Json;
      return DestinationResearch(
        destinationName: destination.name,
        sourceId: slug,
        assetPath: 'catalog/$slug',
        data: document['research'] as Json,
        restaurantData: document['restaurantResearch'] as Json?,
        provenance:
            (document['provenance'] as List? ?? []).whereType<Json>().toList(),
      );
    } on Object {
      return null;
    }
  }
}
