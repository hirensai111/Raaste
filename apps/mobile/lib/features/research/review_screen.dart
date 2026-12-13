import 'dart:async';
import 'package:flutter/material.dart';
import 'package:raaste/features/research/guide_preview.dart';
import 'package:raaste/features/research/research_api.dart';
import 'package:raaste/features/research/studio_ui.dart';

class ReviewScreen extends StatefulWidget {
  const ReviewScreen({
    super.key,
    required this.api,
    required this.id,
    required this.onPublished,
  });
  final ResearchApi api;
  final String id;
  final VoidCallback onPublished;
  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  Json? _run;
  Timer? _timer;
  bool _busy = false;
  String? _error;
  String _filter = 'Pending';
  String _search = '';
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    _timer?.cancel();
    final request = ++_request;
    try {
      final row = await widget.api.run(widget.id);
      if (!mounted || request != _request) return;
      setState(() {
        if (_run == null && row['status'] == 'published') _filter = 'Approved';
        _run = row;
        _error = null;
      });
      if (['queued', 'running'].contains(row['status'])) {
        _timer = Timer(const Duration(seconds: 5), _load);
      }
    } catch (e) {
      if (mounted && request == _request) setState(() => _error = e.toString());
    }
  }

  Future<void> _act(String action, [Json? data]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await widget.api.action(_run!, action, data);
      if (!mounted) return;
      if (action == 'preview') {
        final approved = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder:
                (_) => GuidePreview(
                  guide: result,
                  publish: true,
                  local: widget.api.localStorage,
                  incomplete: _run!['errors'].isNotEmpty,
                ),
          ),
        );
        if (approved != true || !mounted) return;
        await widget.api.action(_run!, 'publish');
        widget.onPublished();
        if (!mounted) return;
        notice(context, widget.api.localStorage
          ? 'Guide published to the local test catalogue.'
          : 'Guide published. It is now available in search.');
        Navigator.pop(context);
        return;
      }
      if (action == 'discard') {
        Navigator.pop(context);
        return;
      }
      await _load();
    } catch (e) {
      if (mounted) {
        notice(context, e);
        await _load();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decide(List<Json> claims, String decision) async {
    var note = '';
    if (decision == 'approved') {
      final response = await showDialog<String>(
        context: context,
        builder:
            (c) => AlertDialog(
              title: Text(
                'Approve ${claims.length == 1 ? 'finding' : '${claims.length} findings'}?',
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Confirm that the evidence supports the exact place and value. For sensitive facts, record how you checked the operator, date and branch.',
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      maxLines: 3,
                      maxLength: 500,
                      onChanged: (v) => note = v,
                      decoration: const InputDecoration(
                        labelText: 'Review note',
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(c, note),
                  child: const Text('Confirm approval'),
                ),
              ],
            ),
      );
      if (response == null || !mounted) return;
      note = response;
    }
    await _act('review', {
      'ids': claims.map((c) => c['id']).toList(),
      'decision': decision,
      'note': note,
    });
  }

  Future<void> _correct([Json? claim]) async {
    final fields = await showDialog<Json>(
      context: context,
      builder: (_) => _Correction(claim: claim),
    );
    if (fields != null && mounted) await _act('correct', fields);
  }

  Future<void> _research(String section) async {
    var focus = '';
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (c) => AlertDialog(
            title: Text('Revisit ${label(section).toLowerCase()}?'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    section == 'recheck'
                        ? 'Recheck evidence that expires within two days.'
                        : widget.api.localModel
                        ? 'Ollama will check public web pages again. New findings require review.'
                        : 'This starts another paid web search. New findings require review.',
                  ),
                  if (section != 'recheck')
                    TextField(
                      maxLines: 3,
                      maxLength: 300,
                      onChanged: (v) => focus = v,
                      decoration: const InputDecoration(
                        labelText: 'What needs checking?',
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Request research'),
              ),
            ],
          ),
    );
    if (ok == true && mounted) {
      await _act('retry', {'section': section, 'focus': focus});
    }
  }

  @override
  Widget build(BuildContext context) {
    final run = _run;
    if (run == null || _error != null) {
      return StudioPage(
        title: 'Review',
        body: Center(
          child:
              _error == null
                  ? const CircularProgressIndicator()
                  : Panel(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!),
                        TextButton(
                          onPressed: _load,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
        ),
      );
    }
    final editable = ['failed', 'review'].contains(run['status']);
    final progress = ['queued', 'running'].contains(run['status']);
    final claims = (run['claims'] as List).cast<Json>();
    final visible =
        claims.where((c) {
          final matches =
              _filter == 'All' ||
              _filter.toLowerCase() == c['decision'] ||
              (_filter == 'Issues' &&
                  !c['eligible'] &&
                  c['decision'] != 'rejected');
          return matches &&
              [
                c['subject'],
                c['value'],
                c['section'],
                label(c['field']),
              ].join(' ').toLowerCase().contains(_search);
        }).toList();
    final batch =
        visible
            .where((c) => c['decision'] == 'pending' && c['batchable'] == true)
            .take(250)
            .toList();
    final blocked = visible.where((c) =>
        c['decision'] == 'pending' && c['eligible'] == false &&
        c['status'] != 'conflicting').take(250).toList();
    final pending = run['counts']['pending'] ?? 0;
    final sections = run['sections'] as Json;
    final completed = sections.values.where((s) => s == 'done').length;
    return StudioPage(
      title: run['destination'],
      actions: [
        IconButton(
          onPressed: _busy ? null : _load,
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh_rounded),
        ),
        if (editable || run['status'] == 'queued')
          PopupMenuButton<String>(
            enabled: !_busy,
            onSelected: (value) async {
              if (value == 'discard') {
                if (await confirmAction(
                      context,
                      'Discard this draft?',
                      'Any published edition will remain unchanged.',
                      'Discard',
                    ) &&
                    mounted) {
                  await _act('discard');
                }
              } else {
                await _correct();
              }
            },
            itemBuilder:
                (_) => [
                  if (editable)
                    const PopupMenuItem(
                      value: 'add',
                      child: Text('Add evidence'),
                    ),
                  const PopupMenuItem(
                    value: 'discard',
                    child: Text('Discard draft'),
                  ),
                ],
          ),
      ],
      footer:
          run['status'] == 'review'
              ? FilledButton.icon(
                icon: const Icon(Icons.preview_outlined),
                onPressed:
                    _busy ||
                            pending != 0 ||
                            (run['counts']['approved'] ?? 0) == 0
                        ? null
                        : () => _act('preview'),
                label: Text(
                  pending == 0
                      ? 'Preview guide'
                      : '$pending remaining to review',
                ),
              )
              : null,
      body: AbsorbPointer(
        absorbing: _busy,
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView.builder(
            padding: const EdgeInsets.all(16),
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: 1 + visible.length,
            itemBuilder: (context, index) {
              if (index > 0) {
                final claim = visible[index - 1];
                return _FindingCard(
                  key: ValueKey(claim['id']),
                  claim: claim,
                  editable: editable,
                  onEdit: () => _correct(claim),
                  onDecision: (decision) => _decide([claim], decision),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_busy || progress) const LinearProgressIndicator(),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            BadgeText(
                              label(run['status']),
                              warning: run['status'] == 'failed',
                            ),
                            BadgeText(
                              '$completed of ${sections.length} sections',
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '${claims.length} findings · ${run['counts']['approved'] ?? 0} approved',
                          style: heading.copyWith(fontSize: 19),
                        ),
                        Text(run['languages'], style: small),
                        if (progress)
                          const Text(
                            'You can leave this page while research continues.',
                            style: small,
                          ),
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: EdgeInsets.zero,
                          initiallyExpanded:
                              run['errors'].isNotEmpty || progress,
                          title: const Text(
                            'Research progress',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: ink,
                            ),
                          ),
                          children: [
                            for (final entry in sections.entries)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(label(entry.key)),
                                subtitle: Text(
                                  run['errors'][entry.key] ??
                                      label(entry.value),
                                  style: small.copyWith(
                                    color:
                                        entry.value == 'error' ? clay : muted,
                                  ),
                                ),
                                trailing:
                                    editable
                                        ? IconButton(
                                          tooltip: 'Recheck ${entry.key}',
                                          onPressed: () => _research(entry.key),
                                          icon: const Icon(
                                            Icons.manage_search_outlined,
                                          ),
                                        )
                                        : null,
                              ),
                          ],
                        ),
                        if (run['status'] == 'failed')
                          OutlinedButton(
                            onPressed: _correct,
                            child: const Text('Add evidence manually'),
                          ),
                      ],
                    ),
                  ),
                  if (claims.isNotEmpty) ...[
                    TextField(
                      decoration: const InputDecoration(
                        hintText: 'Find a place or field',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged:
                          (v) =>
                              setState(() => _search = v.toLowerCase().trim()),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final f in [
                            'Pending',
                            'Issues',
                            'Approved',
                            'Rejected',
                            'All',
                          ])
                            Padding(
                              padding: const EdgeInsets.only(
                                right: 6,
                                top: 8,
                                bottom: 8,
                              ),
                              child: ChoiceChip(
                                showCheckmark: false,
                                label: Text(f),
                                selected: _filter == f,
                                onSelected: (_) => setState(() => _filter = f),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (_filter == 'Issues' && blocked.length > 1 && editable)
                      TextButton(
                        onPressed: () async {
                          final ok = await confirmAction(context,
                            'Reject ${blocked.length} unsupported findings?',
                            'This excludes the visible unsupported findings from the guide. Conflicts stay open. You can reopen rejected findings individually.',
                            'Reject');
                          if (ok && mounted) await _decide(blocked, 'rejected');
                        },
                        child: Text('Reject ${blocked.length} unsupported findings'),
                      ),
                    if (batch.length > 1 && editable)
                      TextButton(
                        onPressed: () => _decide(batch, 'approved'),
                        child: Text(
                          'Approve ${batch.length} official findings',
                        ),
                      ),
                    if (visible.isEmpty)
                      const Text('No findings in this view.', style: small),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _FindingCard extends StatelessWidget {
  const _FindingCard({
    super.key,
    required this.claim,
    required this.editable,
    required this.onEdit,
    required this.onDecision,
  });
  final Json claim;
  final bool editable;
  final VoidCallback onEdit;
  final ValueChanged<String> onDecision;
  @override
  Widget build(BuildContext context) {
    final c = claim;
    final status = c['status'] as String;
    final decision = c['decision'] as String;
    final eligible = c['eligible'] == true;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              BadgeText(label(status), warning: !eligible),
              if (decision != 'pending') BadgeText(label(decision)),
              if (c['places']['signal'] != null)
                BadgeText(c['places']['signal'], warning: true),
            ],
          ),
          const SizedBox(height: 10),
          Text(c['subject'], style: heading.copyWith(fontSize: 20)),
          Text('${label(c['section'])} / ${label(c['field'])}', style: small),
          const SizedBox(height: 8),
          SelectableText(
            c['value'],
            style: const TextStyle(height: 1.4, fontSize: 16, color: ink),
          ),
          if (status == 'conflicting')
            const Text(
              'Compare the competing values and reject unsupported ones first.',
              style: TextStyle(color: clay),
            ),
          if (c['reason']?.isNotEmpty == true)
            Text(c['reason'], style: const TextStyle(color: clay))
          else if (status == 'needs_operator')
            const Text(
              'A trusted operator source is required for this detail.',
              style: TextStyle(color: clay),
            ),
          const Divider(height: 24),
          Text(
            'Checked ${c['checked_on']} · Expires ${c['expires_on']}',
            style: small,
          ),
          if (c['evidence'].isEmpty)
            const Text('No traceable source.', style: TextStyle(color: clay)),
          for (final s in c['evidence']) ...[
            SourceLink(s['url']),
            SelectableText('“${s['excerpt']}”', style: small),
            if (s['reason']?.isNotEmpty == true && s['reason'] != c['reason'])
              Text(s['reason'], style: const TextStyle(color: clay)),
            Text(
              s['matched']
                  ? 'Excerpt found on page'
                  : 'Could not match this excerpt',
              style: small.copyWith(color: s['matched'] ? ink : clay),
            ),
          ],
          if (c['review']?['note']?.isNotEmpty == true)
            Text(c['review']['note'], style: small),
          if (editable) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (decision == 'pending') ...[
                  FilledButton(
                    onPressed: eligible ? () => onDecision('approved') : null,
                    child: const Text('Approve'),
                  ),
                  OutlinedButton(
                    onPressed: () => onDecision('rejected'),
                    child: const Text('Reject'),
                  ),
                  IconButton(
                    tooltip: 'Correct evidence',
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined),
                  ),
                ] else
                  TextButton(
                    onPressed: () => onDecision('pending'),
                    child: const Text('Reopen finding'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Correction extends StatefulWidget {
  const _Correction({this.claim});
  final Json? claim;
  @override
  State<_Correction> createState() => _CorrectionState();
}

class _CorrectionState extends State<_Correction> {
  final _key = GlobalKey<FormState>();
  late final Json _fields;
  @override
  void initState() {
    super.initState();
    final c = widget.claim ?? {};
    final e = (c['evidence'] as List? ?? []).firstOrNull ?? {};
    _fields = {
      'section': c['section'] ?? 'attractions',
      'subject': c['subject'] ?? '',
      'field': c['field'] ?? 'why_worth_it',
      'value': c['value'] ?? '',
      'url': e['url'] ?? '',
      'excerpt': e['excerpt'] ?? '',
    };
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Submit evidence'),
    content: SingleChildScrollView(
      child: Form(
        key: _key,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Provide a public source and a short, exact passage supporting the value.',
              style: small,
            ),
            for (final k in _fields.keys)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: TextFormField(
                  initialValue: _fields[k],
                  maxLines: ['value', 'excerpt'].contains(k) ? 3 : 1,
                  decoration: InputDecoration(
                    labelText: k == 'url' ? 'HTTPS source' : label(k),
                  ),
                  validator:
                      (v) => v == null || v.trim().isEmpty ? 'Required' : null,
                  onSaved: (v) => _fields[k] = v!.trim(),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (!_key.currentState!.validate()) return;
          _key.currentState!.save();
          Navigator.pop(context, {
            'section': _fields['section'],
            if (widget.claim != null) 'replaces': widget.claim!['id'],
            'finding': {
              for (final k in ['subject', 'field', 'value']) k: _fields[k],
              'evidence': [
                {'url': _fields['url'], 'excerpt': _fields['excerpt']},
              ],
            },
          });
        },
        child: const Text('Check source'),
      ),
    ],
  );
}
