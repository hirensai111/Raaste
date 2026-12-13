import 'package:flutter/widgets.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raaste/app.dart';
import 'package:raaste/core/di/injection.dart';
import 'package:raaste/features/splash/presentation/screens/splash_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    dotenv.testLoad(fileInput: 'RAASTE_API_URL=http://127.0.0.1:8199');
    await Supabase.initialize(
      url: 'https://fixture.supabase.co',
      publishableKey: 'fixture',
    );
    await configureDependencies();
  });

  testWidgets('Raaste app renders splash screen', (WidgetTester tester) async {
    await tester.pumpWidget(const RaasteApp());
    expect(find.byType(SplashScreen), findsOneWidget);
    // The initial fade has zero opacity, so semantics aren't exposed yet.
    final image = tester.widget<Image>(
      find.descendant(
        of: find.byType(SplashScreen),
        matching: find.byType(Image),
      ),
    );
    expect(image.semanticLabel, 'Raaste');
  });
}
