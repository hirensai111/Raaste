import 'package:flutter/material.dart';
import 'package:raaste/features/research/research_api.dart';
import 'package:raaste/features/research/studio_ui.dart';
import 'package:raaste/features/trip/domain/models/saved_trip.dart';

class TripReport extends StatefulWidget {
  const TripReport({super.key, required this.trip, required this.api});
  final SavedTrip trip;
  final ResearchApi api;
  @override
  State<TripReport> createState() => _TripReportState();
}

class _TripReportState extends State<TripReport> {
  static const _topics = {
    'wait': 'How long did you wait?',
    'diet': 'Were dietary options available?',
    'fare': 'What did the ride cost?',
    'closure': 'Was the place open?',
    'tip': 'Share a local tip',
  };
  static const _choices = {
    'wait': ['Under 15 min', '15–30 min', '30–60 min', 'Over an hour'],
    'diet': [
      'Jain on request',
      'Jain unavailable',
      'Vegan on request',
      'Vegan unavailable',
      'Other',
    ],
    'closure': [
      'Open',
      'Temporarily closed',
      'Permanently closed',
      'Hours changed',
    ],
  };
  final _answer = TextEditingController();
  String _topic = 'wait';
  String? _choice;
  late String _place = widget.trip.destinationName;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final value =
        _choice == null || _choice == 'Other' ? _answer.text.trim() : _choice!;
    if (value.isEmpty || (_topic == 'fare' && (int.tryParse(value) ?? 0) < 1)) {
      setState(() => _error = 'Add your observation first.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.sendReport(
        widget.trip.id,
        _place,
        _topic,
        _topic == 'fare' ? '₹$value' : value,
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final places = {
      widget.trip.destinationName,
      for (final day in widget.trip.guide.itineraryDays)
        for (final stop in day.stops)
          if (stop.title.isNotEmpty && stop.title.length <= 160) stop.title,
    };
    final choices = _choices[_topic];
    return StudioPage(
      title: 'Trip feedback',
      footer: FilledButton(
        onPressed: _saving ? null : _submit,
        child: Text(_saving ? 'Sending…' : 'Send for review'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'What did you find in ${widget.trip.destinationName}?',
            style: heading,
          ),
          const SizedBox(height: 10),
          const Text(
            'Share what you experienced first-hand. The Raaste team checks reports before using them to update a guide.',
            style: small,
          ),
          const SizedBox(height: 22),
          DropdownButtonFormField<String>(
            value: _place,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Place or trip'),
            items: [
              for (final p in places)
                DropdownMenuItem(
                  value: p,
                  child: Text(p, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) => setState(() => _place = v!),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            value: _topic,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Question'),
            items: [
              for (final e in _topics.entries)
                DropdownMenuItem(
                  value: e.key,
                  child: Text(e.value, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged:
                (v) => setState(() {
                  _topic = v!;
                  _choice = null;
                  _answer.clear();
                  _error = null;
                }),
          ),
          const SizedBox(height: 16),
          if (choices != null)
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final choice in choices)
                  ChoiceChip(
                    label: Text(choice),
                    selected: _choice == choice,
                    onSelected: (_) => setState(() => _choice = choice),
                  ),
              ],
            ),
          if (choices == null || _choice == 'Other')
            TextField(
              controller: _answer,
              maxLines: _topic == 'fare' ? 1 : 4,
              maxLength: _topic == 'fare' ? 6 : 400,
              keyboardType:
                  _topic == 'fare'
                      ? TextInputType.number
                      : TextInputType.multiline,
              decoration: InputDecoration(
                labelText:
                    _topic == 'fare' ? 'Fare in rupees' : 'Your observation',
              ),
            ),
          const SizedBox(height: 12),
          const Text(
            'Leave out names, contact details and other personal information.',
            style: small,
          ),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: clay)),
        ],
      ),
    );
  }
}
