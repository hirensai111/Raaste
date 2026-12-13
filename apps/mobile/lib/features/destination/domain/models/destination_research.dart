class DestinationResearch {
  final String destinationName;
  final String sourceId;
  final String assetPath;
  final Map<String, dynamic> data;
  final String? restaurantAssetPath;
  final Map<String, dynamic>? restaurantData;
  final List<Map<String, dynamic>> provenance;

  const DestinationResearch({
    required this.destinationName,
    required this.sourceId,
    required this.assetPath,
    required this.data,
    this.restaurantAssetPath,
    this.restaurantData,
    this.provenance = const [],
  });

  Map<String, dynamic> toPromptJson() => {
    'destinationName': destinationName,
    'sourceId': sourceId,
    'assetPath': assetPath,
    'research': data,
    if (restaurantAssetPath != null && restaurantData != null)
      'restaurantAssetPath': restaurantAssetPath,
    if (restaurantData != null) 'restaurantResearch': restaurantData,
  };

  DestinationResearch forDiet(String preference) {
    final diet = preference.toLowerCase();
    final requiredTag = switch (diet) {
      _ when diet.contains('jain') => 'jain_available',
      _ when diet.contains('halal') => 'halal',
      _ when diet.contains('vegan') => 'vegan_options',
      _ when diet.contains('non') && diet.contains('veg') =>
        'non_veg_available',
      _ when diet.contains('veg') => 'veg_only',
      _ => '',
    };
    final food = restaurantData;
    if (food == null || requiredTag.isEmpty) return this;
    final rows =
        (food['restaurants'] as List? ?? []).whereType<Map<String, dynamic>>();
    final matches =
        rows.where((row) {
          final tags = row['dietary_tags'];
          if (tags is! Map || tags[requiredTag] != true) return false;
          final statuses = row['dietary_status'];
          if (statuses is Map) {
            return const {
              'restaurant_confirmed',
              'certified',
            }.contains(statuses[requiredTag]);
          }
          // Legacy city-wide notes do not substantiate individual halal claims.
          return requiredTag != 'halal' && provenance.isEmpty;
        }).toList();
    return DestinationResearch(
      destinationName: destinationName,
      sourceId: sourceId,
      assetPath: assetPath,
      data: Map.of(data)..remove('food'),
      restaurantAssetPath: restaurantAssetPath,
      restaurantData: {'restaurants': matches},
      provenance: provenance,
    );
  }

  /// Keep the complete catalogue for local curation. Send only relevant
  /// records and guidance when an AI planning call is actually necessary.
  Map<String, dynamic> planningContext({String query = '', int days = 3}) {
    final terms =
        query
            .toLowerCase()
            .split(RegExp(r'[^a-z0-9]+'))
            .where((t) => t.length > 3)
            .toSet();
    List<dynamic> best(Object? rows, int count) {
      if (rows is! List) return [];
      final scores =
          rows.indexed.map((entry) {
              final text = entry.$2.toString().toLowerCase();
              return (entry.$1, terms.where(text.contains).length);
            }).toList()
            ..sort(
              (a, b) =>
                  b.$2 == a.$2 ? a.$1.compareTo(b.$1) : b.$2.compareTo(a.$2),
            );
      return scores.take(count).map((s) => rows[s.$1]).toList();
    }

    return {
      'destinationName': destinationName,
      'sourceId': sourceId,
      'research': {
        for (final field in const [
          'destination',
          'local_transport',
          'how_to_reach',
          'local_knowledge',
          'safety',
          'money',
          'accommodation',
          'itinerary_framework',
          'data_quality',
          'when_to_visit',
          'packing',
        ])
          if (data.containsKey(field)) field: data[field],
        'attractions': best(data['attractions'], (days * 6).clamp(10, 60)),
        for (final field in ['shopping', 'nightlife'])
          if (data.containsKey(field) && query.toLowerCase().contains(field))
            field: data[field],
      },
      if (restaurantData != null)
        'restaurantResearch': {
          'restaurants': best(
            restaurantData!['restaurants'],
            (days * 4).clamp(6, 40),
          ),
        },
    };
  }
}
