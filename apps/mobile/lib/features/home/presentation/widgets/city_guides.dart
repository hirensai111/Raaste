import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:raaste/config/routes.dart';
import 'package:raaste/core/di/injection.dart';
import 'package:raaste/features/destination/data/services/destination_research_service.dart';
import 'package:raaste/features/destination/domain/models/place_suggestion.dart';
import 'package:raaste/features/research/guide_preview.dart';
import 'package:raaste/features/research/studio_ui.dart';
import 'package:raaste/shared/widgets/raaste_nav_shell.dart';
import 'package:url_launcher/url_launcher.dart';

const _photos = {
  'hyderabad': (
    'Hyderabad_-_Charminar.jpg',
    'PaviKukku',
    'CC0',
    'publicdomain/zero/1.0',
  ),
  'varanasi': (
    'View_of_the_ghats_at_Varanasi.jpg',
    'Vimalinarc',
    'CC BY 4.0',
    'licenses/by/4.0',
  ),
  'lonavala': (
    'Lonavla.jpg',
    'Karan Dhawan India',
    'CC BY-SA 4.0',
    'licenses/by-sa/4.0',
  ),
  'jaipur': (
    'Jaipur_-_Hawa_Mahal.jpg',
    'Brijesh Gosai',
    'CC BY-SA 4.0',
    'licenses/by-sa/4.0',
  ),
};

String? cityPhoto(String city) {
  final name = city.toLowerCase().split(',').first.trim();
  return _photos.containsKey(name) ? 'assets/images/city_$name.jpg' : null;
}

void showPhotoCredits(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    backgroundColor: paper,
    showDragHandle: true,
    builder:
        (c) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: [
              const Text('City photography', style: heading),
              const SizedBox(height: 8),
              const Text(
                'From Wikimedia Commons, cropped to fit each screen. Tap the city for the original photograph.',
                style: small,
              ),
              for (final entry in _photos.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.asset(
                      cityPhoto(entry.key)!,
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                    ),
                  ),
                  title: Text(label(entry.key)),
                  subtitle: Text(entry.value.$2),
                  onTap:
                      () => launchUrl(
                        Uri.parse(
                          'https://commons.wikimedia.org/wiki/File:${entry.value.$1}',
                        ),
                      ),
                  trailing: TextButton(
                    onPressed:
                        () => launchUrl(
                          Uri.parse(
                            'https://creativecommons.org/${entry.value.$4}/',
                          ),
                        ),
                    child: Text(entry.value.$3),
                  ),
                ),
            ],
          ),
        ),
  );
}

void openPlanner(BuildContext context, PlaceSuggestion place) => context.go(
  Uri(
    path: AppRoutes.destinationChat,
    queryParameters: {
      'destination': place.name,
      'sourceId': place.sourceId,
      'displayAddress': place.displayAddress,
      if (place.lat != null) 'lat': place.lat.toString(),
      if (place.lon != null) 'lon': place.lon.toString(),
    },
  ).toString(),
);

class CityGuides extends StatefulWidget {
  const CityGuides({super.key, this.full = false});
  final bool full;
  @override
  State<CityGuides> createState() => _CityGuidesState();
}

class _CityGuidesState extends State<CityGuides> {
  final service = getIt<DestinationResearchService>();
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    await service.catalog?.refresh();
    if (mounted) setState(() {});
  }

  Future<void> _openSources(PlaceSuggestion place) async {
    try {
      final record = await service.catalog?.document(place.sourceId);
      if (record == null) {
        if (mounted) notice(context, 'Connect to download the current guide.');
        return;
      }
      if (mounted) {
        await Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => GuidePreview(guide: record)),
        );
      }
    } catch (e) {
      if (mounted) notice(context, e);
    }
  }

  Widget _card(PlaceSuggestion place) {
    final image = cityPhoto(place.name);
    final live =
        service.catalog?.destinations.any(
          (p) => p.sourceId == place.sourceId,
        ) ??
        false;
    return Semantics(
      button: true,
      label: 'Plan a trip to ${place.name}',
      child: Material(
        color: ink,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (image != null)
              Image.asset(image, fit: BoxFit.cover)
            else
              const Align(
                alignment: Alignment(0.55, -0.7),
                child: Icon(
                  Icons.explore_outlined,
                  color: Color(0x477BC4AC),
                  size: 120,
                ),
              ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x120B221B),
                    Color(0x100B221B),
                    Color(0xEF071E17),
                  ],
                  stops: [0, .33, 1],
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 12,
              bottom: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    place.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: heading.copyWith(
                      color: Colors.white,
                      fontSize: 23,
                      height: 1.1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    place.displayAddress
                            .split(',')
                            .skip(1)
                            .firstOrNull
                            ?.trim() ??
                        'India',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            const Positioned(
              top: 14,
              right: 14,
              child: CircleAvatar(
                radius: 16,
                backgroundColor: paper,
                child: Icon(Icons.north_east_rounded, color: ink, size: 18),
              ),
            ),
            Material(
              color: Colors.transparent,
              child: InkWell(onTap: () => openPlanner(context, place)),
            ),
            if (live)
              Positioned(
                top: 8,
                left: 8,
                child: ActionChip(
                  backgroundColor: paper,
                  side: BorderSide.none,
                  label: const Text(
                    'Sources',
                    style: TextStyle(fontSize: 12, color: ink),
                  ),
                  onPressed: () => _openSources(place),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cities = service.availableDestinations();
    if (widget.full) {
      return RefreshIndicator(
        onRefresh: () async {
          service.catalog?.invalidate();
          await _refresh();
        },
        child: GridView.builder(
          padding: const EdgeInsets.all(18),
          physics: const AlwaysScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 300,
            mainAxisExtent: 218,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          itemCount: cities.length,
          itemBuilder: (_, i) => _card(cities[i]),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(child: Text('City guides', style: heading)),
            TextButton(
              onPressed: () => context.push(AppRoutes.popularAttractions),
              child: const Text(
                'View all',
                style: TextStyle(color: ink, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 192,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: cities.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder:
                (_, i) => SizedBox(width: 168, child: _card(cities[i])),
          ),
        ),
        TextButton.icon(
          icon: const Icon(
            Icons.photo_camera_outlined,
            size: 16,
            color: RaasteShellColors.muted,
          ),
          label: const Text('Photo credits', style: small),
          onPressed: () => showPhotoCredits(context),
        ),
      ],
    );
  }
}
