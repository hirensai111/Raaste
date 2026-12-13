// Manual emulator entry point. Only talks to the loopback fixture service.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:raaste/app.dart';
import 'package:raaste/core/di/injection.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> main() async {
  if (!kDebugMode) throw StateError('Debug builds only');
  WidgetsFlutterBinding.ensureInitialized().ensureSemantics();
  dotenv.testLoad(fileInput: 'RAASTE_API_URL=http://127.0.0.1:8199');
  await Supabase.initialize(
    url: 'http://127.0.0.1:8199',
    publishableKey: 'local-fixture',
  );
  await Supabase.instance.client.auth.signInWithPassword(
    email: 'editor@example.test',
    password: 'local-fixture',
  );
  await configureDependencies();
  runApp(const RaasteApp());
}
