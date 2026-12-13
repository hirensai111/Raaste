import 'package:flutter/material.dart';
import 'package:raaste/shared/widgets/raaste_nav_shell.dart';
import 'package:url_launcher/url_launcher.dart';

const ink = RaasteShellColors.ink;
const muted = RaasteShellColors.muted;
const paper = Color(0xFFFFFCF7);
const clay = Color(0xFF974620);
const heading = TextStyle(
  fontFamily: 'serif',
  fontWeight: FontWeight.w700,
  color: ink,
  fontSize: 25,
);
const small = TextStyle(color: muted, fontSize: 13, height: 1.45);

String label(String key) {
  final words = key.replaceAll('_', ' ');
  return words.isEmpty ? '' : words[0].toUpperCase() + words.substring(1);
}

class StudioPage extends StatelessWidget {
  const StudioPage({
    super.key,
    required this.title,
    required this.body,
    this.footer,
    this.actions,
  });
  final String title;
  final Widget body;
  final Widget? footer;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: ink,
          primary: ink,
          surface: paper,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: paper,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: ink,
            foregroundColor: Colors.white,
            minimumSize: const Size(44, 48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      ),
      child: Scaffold(
        backgroundColor: RaasteShellColors.background,
        appBar: AppBar(
          backgroundColor: RaasteShellColors.background,
          foregroundColor: ink,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          centerTitle: false,
          title: Text(title, style: heading.copyWith(fontSize: 22)),
          actions: actions,
        ),
        body: SafeArea(
          top: false,
          bottom: footer == null,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 780),
              child: body,
            ),
          ),
        ),
        bottomNavigationBar:
            footer == null
                ? null
                : SafeArea(
                  top: false,
                  minimum: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                  child: footer!,
                ),
      ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.tint = paper});
  final Color tint;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    margin: const EdgeInsets.only(bottom: 12),
    decoration: BoxDecoration(
      color: tint,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: RaasteShellColors.outline),
    ),
    child: child,
  );
}

class BadgeText extends StatelessWidget {
  const BadgeText(this.text, {super.key, this.warning = false});
  final String text;
  final bool warning;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: warning ? const Color(0xFFFFE9D9) : const Color(0xFFE5EFDF),
      borderRadius: BorderRadius.circular(8),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    child: Text(
      text,
      style: TextStyle(
        color: warning ? clay : ink,
        fontWeight: FontWeight.w600,
        fontSize: 12,
      ),
    ),
  );
}

void notice(BuildContext context, Object message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message.toString())));
}

class SourceLink extends StatelessWidget {
  const SourceLink(this.url, {super.key});
  final String url;
  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return const SizedBox.shrink();
    }
    return TextButton.icon(
      icon: const Icon(Icons.open_in_new_rounded, size: 17),
      label: Text(uri.host, overflow: TextOverflow.ellipsis),
      onPressed: () async {
        try {
          if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
            return;
          }
        } on Object {
          // A missing external browser must not discard the review.
        }
        if (context.mounted) notice(context, 'Could not open this source.');
      },
    );
  }
}

Future<bool> confirmAction(
  BuildContext context,
  String title,
  String explanation,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder:
          (c) => AlertDialog(
            title: Text(title),
            content: Text(explanation),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text(action),
              ),
            ],
          ),
    ) ??
    false;
