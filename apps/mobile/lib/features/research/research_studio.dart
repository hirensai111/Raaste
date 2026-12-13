import 'dart:async';
import 'package:flutter/material.dart';
import 'package:raaste/features/research/research_api.dart';
import 'package:raaste/features/research/review_screen.dart';
import 'package:raaste/features/research/studio_ui.dart';

class ResearchStudio extends StatefulWidget {
  const ResearchStudio({
    super.key,
    required this.api,
    required this.onPublished,
  });
  final ResearchApi api;
  final VoidCallback onPublished;
  @override
  State<ResearchStudio> createState() => _ResearchStudioState();
}

class _ResearchStudioState extends State<ResearchStudio> {
  List<Json> _runs = [];
  Json _reports = {};
  String? _error;
  bool _loading = true, _reportsTab = false, _saving = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    _poll?.cancel();
    try {
      final runs = await widget.api.runs();
      final reports = await widget.api.reports();
      if (!mounted) return;
      setState(() {
        _runs = runs;
        _reports = reports;
        _error = null;
        _loading = false;
      });
      if (_runs.any((r) => ['queued', 'running'].contains(r['status']))) {
        _poll = Timer(const Duration(seconds: 6), _load);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _open(String id) async {
    _poll?.cancel();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder:
            (_) => ReviewScreen(
              api: widget.api,
              id: id,
              onPublished: widget.onPublished,
            ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _start() async {
    final result = await showModalBottomSheet<Json>(
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: paper,
      context: context,
      builder: (_) => _StartForm(api: widget.api),
    );
    if (result != null && mounted) await _open(result['id']);
  }

  Future<void> _moderate(Json report, String decision) async {
    setState(() => _saving = true);
    try {
      await widget.api.moderate(report, decision);
      await _load();
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = (_reports['pending'] as List? ?? []).cast<Json>();
    final signals = (_reports['signals'] as List? ?? []).cast<Json>();
    return StudioPage(
      title: 'Research studio',
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _load,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
      footer:
          _reportsTab || _error != null || _loading
              ? null
              : FilledButton.icon(
                onPressed: _start,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Research a destination'),
              ),
      body:
          _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(18),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    SegmentedButton<bool>(
                      segments: [
                        const ButtonSegment(
                          value: false,
                          label: Text('Destinations'),
                        ),
                        ButtonSegment(
                          value: true,
                          label: Text('Reports (${pending.length})'),
                        ),
                      ],
                      selected: {_reportsTab},
                      showSelectedIcon: false,
                      onSelectionChanged:
                          (selection) =>
                              setState(() => _reportsTab = selection.first),
                    ),
                    const SizedBox(height: 22),
                    if (_error != null)
                      Panel(
                        child: Column(
                          children: [
                            Text(_error!),
                            TextButton(
                              onPressed: _load,
                              child: const Text('Try again'),
                            ),
                          ],
                        ),
                      )
                    else if (!_reportsTab) ...[
                      if (_runs.isEmpty)
                        const Panel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.travel_explore_rounded,
                                size: 38,
                                color: ink,
                              ),
                              SizedBox(height: 18),
                              Text('Your first guide', style: heading),
                              SizedBox(height: 8),
                              Text(
                                'Start with a city. You’ll see the sources, conflicting details and gaps before anything goes live.',
                                style: small,
                              ),
                            ],
                          ),
                        ),
                      for (final r in _runs)
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () => _open(r['id']),
                            child: Panel(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          r['destination'],
                                          style: heading.copyWith(fontSize: 21),
                                        ),
                                      ),
                                      const Icon(
                                        Icons.chevron_right_rounded,
                                        color: ink,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Wrap(
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 10,
                                    runSpacing: 6,
                                    children: [
                                      BadgeText(
                                        label(r['status']),
                                        warning: r['status'] == 'failed',
                                      ),
                                      Text(
                                        '${r['counts']['pending'] ?? 0} to review · ${r['counts']['approved'] ?? 0} approved',
                                        style: small,
                                      ),
                                    ],
                                  ),
                                  if (r['errors'].isNotEmpty)
                                    Text(
                                      '${r['errors'].length} sections need attention',
                                      style: small.copyWith(color: clay),
                                    ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Updated ${r['updated_at'].toString().split('T').first}',
                                    style: small,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ] else ...[
                      const Text('Traveller reports', style: heading),
                      const SizedBox(height: 8),
                      const Text(
                        'Accept useful observations for comparison. Reports stay private and never change the public guide automatically.',
                        style: small,
                      ),
                      const SizedBox(height: 16),
                      if (pending.isEmpty)
                        const Panel(
                          child: Text('No reports waiting for review.'),
                        ),
                      for (final r in pending)
                        Panel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${r['destination']} · ${label(r['topic'])}',
                                style: small,
                              ),
                              Text(
                                r['subject'],
                                style: heading.copyWith(fontSize: 19),
                              ),
                              const SizedBox(height: 8),
                              Text(r['answer']),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  TextButton(
                                    onPressed:
                                        _saving
                                            ? null
                                            : () => _moderate(r, 'rejected'),
                                    child: const Text('Reject'),
                                  ),
                                  FilledButton(
                                    onPressed:
                                        _saving
                                            ? null
                                            : () => _moderate(r, 'accepted'),
                                    child: const Text('Accept'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      if (signals.isNotEmpty) ...[
                        const Text('Repeated observations', style: heading),
                        const SizedBox(height: 12),
                        for (final s in signals)
                          Panel(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${label(s['destination'])} · ${label(s['subject'])}',
                                ),
                                Text(
                                  '${label(s['topic'])} · ${s['answer']}',
                                  style: small,
                                ),
                                BadgeText('${s['travellers']} travellers'),
                              ],
                            ),
                          ),
                      ],
                    ],
                  ],
                ),
              ),
    );
  }
}

class _StartForm extends StatefulWidget {
  const _StartForm({required this.api});
  final ResearchApi api;
  @override
  State<_StartForm> createState() => _StartFormState();
}

class _StartFormState extends State<_StartForm> {
  final _city = TextEditingController();
  final _languages = TextEditingController(text: 'English, Hindi');
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _city.dispose();
    _languages.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_city.text.trim().length < 2 || _languages.text.trim().length < 2) {
      setState(() => _error = 'Enter the city and at least one language.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await widget.api.start(
        _city.text.trim(),
        _languages.text.trim(),
      );
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      22,
      24,
      22,
      MediaQuery.viewInsetsOf(context).bottom + 24,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('New destination', style: heading),
        const SizedBox(height: 18),
        TextField(
          controller: _city,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'City and state',
            hintText: 'Jaipur, Rajasthan',
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _languages,
          decoration: const InputDecoration(labelText: 'Search languages'),
        ),
        const SizedBox(height: 16),
        Text(
          'Research covers sights, food, transport, stays, local tips and seasons. '
          '${widget.api.localModel ? "Ollama reads public web pages using a local model." : "This uses the server’s paid AI account."}'
          '${widget.api.places ? " Google Places checks may incur fees." : ""}'
          '${widget.api.localStorage ? " Publishing stays on this computer." : ""}',
          style: small,
        ),
        if (_error != null) Text(_error!, style: const TextStyle(color: clay)),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Queuing…' : 'Start research'),
        ),
      ],
    ),
  );
}
