import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raaste/features/destination/data/services/destination_research_service.dart';
import 'package:raaste/features/destination/data/services/destination_search_service.dart';
import 'package:raaste/features/destination/domain/models/trip_intake.dart';
import 'package:raaste/features/research/published_catalog.dart';
import 'package:raaste/features/research/research_api.dart';
import 'package:raaste/features/research/research_studio.dart';
import 'package:raaste/features/research/trip_report.dart';
import 'package:raaste/features/trip/domain/models/saved_trip.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FixtureApi extends ResearchApi {
  FixtureApi()
    : super(dio: Dio(BaseOptions(baseUrl: 'https://example.test/api/v1')));
  bool offline = false, removed = false, published = false;
  int downloads = 0;
  String? answer;
  final Json item = {
    'name': 'Jaipur',
    'slug': 'jaipur-rajasthan',
    'state': 'Rajasthan',
    'run_id': 'edition1',
    'expires_on': '2099-01-01',
  };
  final Json claim = {
    'section': 'attractions',
    'field': 'why_worth_it',
    'subject': 'City Palace',
    'value': 'A museum in the old city',
    'status': 'official',
    'decision': 'pending',
    'eligible': true,
    'places': <String, dynamic>{},
    'checked_on': '2026-12-13',
    'expires_on': '2099-01-01',
    'id': 'fact',
    'evidence': [
      {
        'url': 'https://www.tourism.rajasthan.gov.in/city-palace.html',
        'matched': true,
        'excerpt': 'walled city',
      },
    ],
  };

  @override
  Future<List<Json>> catalog() async {
    if (offline) throw const ResearchException('Offline');
    return removed ? [] : [item];
  }

  @override
  Future<Json> guide(String slug) async {
    if (offline) throw const ResearchException('Offline');
    downloads++;
    return {
      ...item,
      'document': <String, dynamic>{
        'research': <String, dynamic>{
          'attractions': [
            <String, dynamic>{
              'name': 'City Palace',
              'why_worth_it': 'Old city',
            },
          ],
        },
        'restaurantResearch': <String, dynamic>{
          'restaurants': [
            for (final status in ['community_reported', 'certified', 'unknown'])
              <String, dynamic>{
                'name': status,
                'dietary_tags': {'halal': true},
                'dietary_status': {'halal': status},
              },
          ],
        },
        'provenance': [
          <String, dynamic>{
            'field': 'why_worth_it',
            'subject': 'City Palace',
            'status': 'verified',
            'checked_on': '2026-12-13',
            'sources': ['https://example.test/'],
          },
        ],
      },
    };
  }

  @override
  Future<List<Json>> runs() async => [];
  @override
  Future<Json> reports() async => {'pending': [], 'signals': []};
  @override
  Future<Json> start(String destination, String languages) async => {
    'id': 'draft',
  };
  @override
  Future<Json> run(String id) async => {
    'destination': 'Jaipur',
    'id': id,
    'languages': 'English, Hindi',
    'version': 1,
    'status': 'review',
    'errors': <String, dynamic>{},
    'sections': <String, dynamic>{'attractions': 'done'},
    'claims': [claim],
    'counts': {claim['decision']: 1},
  };
  @override
  Future<Json> action(Json run, String action, [Json? fields]) async {
    if (action == 'review') claim['decision'] = fields!['decision'];
    if (action == 'preview') return guide('jaipur');
    if (action == 'publish') published = true;
    return {};
  }

  @override
  Future<void> sendReport(
    String tripId,
    String subject,
    String topic,
    String answer,
  ) async {
    this.answer = answer;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('index, dietary evidence, offline reuse, expiry and removal', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = FixtureApi();
    final catalog = PublishedCatalog(api, prefs);
    final service = DestinationResearchService(catalog: catalog);
    final search = DestinationSearchService(researchService: service);
    expect((await search.autocomplete('jaip')).single.name, 'Jaipur');
    expect((await search.autocomplete('kashi')).single.name, 'Varanasi');
    final intake = TripIntake.fromJson({
      'destination': 'Jaipur',
      'sourceId': 'jaipur-rajasthan',
      'dietaryPreference': 'Halal',
    });
    final guide = await service.loadForIntake(intake);
    expect(guide!.restaurantData!['restaurants'].single['name'], 'certified');
    expect(
      guide.planningContext().toString(),
      isNot(contains('community_reported')),
    );
    expect(guide.provenance, hasLength(1));
    api.offline = true;
    final restored = PublishedCatalog(api, prefs);
    await restored.refresh();
    expect(
      (await restored.load(restored.destinations.single))!.destinationName,
      'Jaipur',
    );
    expect(api.downloads, 1);
    api.offline = false;
    api.item['run_id'] = 'edition2';
    catalog.invalidate();
    await service.loadForIntake(intake);
    expect(api.downloads, 2);
    api.item['expires_on'] = '2001-01-01';
    catalog.invalidate();
    expect(await search.autocomplete('jaip'), isEmpty);
    expect(await service.loadForIntake(intake), isNull);
    api.removed = true;
    catalog.invalidate();
    expect(await search.autocomplete('jaip'), isEmpty);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('research, approve, preview, publish on $platform', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
      });
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = FixtureApi();
      var refresh = false;
      await tester.pumpWidget(
        MaterialApp(
          home: ResearchStudio(api: api, onPublished: () => refresh = true),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        final found = find.text(text);
        await tester.ensureVisible(found);
        await tester.pumpAndSettle();
        await tester.tap(found);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tap('Research a destination');
      await tester.enterText(find.byType(TextField).first, 'Jaipur');
      await tap('Start research');
      expect(find.text('City Palace'), findsOneWidget);
      await tap('Approve');
      await tap('Confirm approval');
      await tap('Preview guide');
      await tap('Publish guide');
      await tap('Publish');
      expect(api.published, isTrue);
      expect(refresh, isTrue);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('traveller report on $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
      });
      final api = FixtureApi();
      final trip = SavedTrip.fromSupabase({
        'id': 'trip',
        'destination_name': 'Jaipur',
      });
      await tester.pumpWidget(
        MaterialApp(home: TripReport(api: api, trip: trip)),
      );
      await tester.tap(find.text('Send for review'));
      await tester.pump();
      expect(find.text('Add your observation first.'), findsOneWidget);
      await tester.tap(find.text('15–30 min'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send for review'));
      await tester.pumpAndSettle();
      expect(api.answer, '15–30 min');
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
