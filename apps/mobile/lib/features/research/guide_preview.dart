import 'package:flutter/material.dart';
import 'package:raaste/features/research/research_api.dart';
import 'package:raaste/features/research/studio_ui.dart';

class GuidePreview extends StatelessWidget {
  const GuidePreview({
    super.key,
    required this.guide,
    this.publish = false,
    this.local = false,
    this.incomplete = false,
  });
  final Json guide;
  final bool publish;
  final bool local;
  final bool incomplete;

  String _display(dynamic value) {
    if (value is Map) {
      return value.entries
          .where((e) => e.value != 'unknown' && e.key != 'dietary_tags')
          .map((e) => '${label(e.key)} · ${_display(e.value)}')
          .join('\n');
    }
    if (value is List) return value.map(_display).join('\n');
    return value.toString().replaceAll('_', ' ');
  }

  @override
  Widget build(BuildContext context) {
    final document = guide['document'] as Json;
    final research = document['research'] as Json;
    final sections = <String, dynamic>{
      'attractions': research['attractions'],
      'restaurants': document['restaurantResearch']?['restaurants'] ?? [],
      for (final e in research.entries)
        if (!['attractions', 'destination', 'data_quality'].contains(e.key))
          e.key: e.value,
    };
    final evidence = (document['provenance'] as List).cast<Json>();
    return StudioPage(
      title: publish ? 'Preview guide' : 'Guide sources',
      footer:
          publish
              ? FilledButton.icon(
                onPressed: () async {
                  final ok = await confirmAction(
                    context,
                    'Publish ${guide['name']}?',
                    local
                        ? 'This replaces the guide in the local test catalogue on this computer.'
                        : 'This edition replaces the current guide in Supabase. Only approved findings and public source links will be shared.',
                    'Publish',
                  );
                  if (ok && context.mounted) Navigator.pop(context, true);
                },
                icon: const Icon(Icons.publish_rounded),
                label: const Text('Publish guide'),
              )
              : null,
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text(guide['name'], style: heading.copyWith(fontSize: 30)),
          Text(
            'Reviewed guide · Valid until ${guide['expires_on']}',
            style: small,
          ),
          const SizedBox(height: 16),
          if (incomplete)
            const Panel(
              tint: Color(0xFFFFE9D9),
              child: Text(
                'Some searches failed. Check the sections below before publishing a partial guide.',
              ),
            ),
          for (final entry in sections.entries)
            Panel(
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  label(entry.key),
                  style: heading.copyWith(fontSize: 19),
                ),
                subtitle:
                    entry.value is List
                        ? Text('${entry.value.length} places', style: small)
                        : null,
                children: [
                  for (final item
                      in entry.value is List ? entry.value : [entry.value])
                    Container(
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.only(bottom: 16),
                      child: SelectableText(
                        _display(item),
                        style: const TextStyle(color: ink, height: 1.45),
                      ),
                    ),
                ],
              ),
            ),
          Text('Evidence (${evidence.length})', style: heading),
          const SizedBox(height: 10),
          for (final e in evidence)
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e['subject'],
                    style: const TextStyle(
                      color: ink,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    '${label(e['field'])} · ${label(e['status'])}',
                    style: small,
                  ),
                  Text('Checked ${e['checked_on']}', style: small),
                  if (e['value'] != null)
                    Text(
                      _display(e['value']),
                      style: const TextStyle(color: ink),
                    ),
                  for (final url in e['sources']) SourceLink(url),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
