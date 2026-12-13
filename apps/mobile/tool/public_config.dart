import 'dart:io';

// The Flutter asset is an allowlist. Never include the original .env in a build.
void main() {
  const allowed = {
    'SUPABASE_URL',
    'SUPABASE_ANON_KEY',
    'GOOGLE_MAPS_API_KEY',
    'RAASTE_API_URL',
  };
  final values = <String, String>{};
  for (final line in File('.env').readAsLinesSync()) {
    final separator = line.indexOf('=');
    if (separator < 1) continue;
    final key = line.substring(0, separator).trim();
    final value = line.substring(separator + 1).trim();
    if (allowed.contains(key) && value.isNotEmpty) values[key] = value;
  }
  if (!values.containsKey('SUPABASE_URL') ||
      !values.containsKey('SUPABASE_ANON_KEY')) {
    throw StateError(
      'Configure the mobile Supabase URL and public key in .env.',
    );
  }
  File('public.env').writeAsStringSync(
    values.entries.map((e) => '${e.key}=${e.value}\n').join(),
  );
}
