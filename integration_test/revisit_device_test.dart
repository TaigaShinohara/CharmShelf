import 'package:integration_test/integration_test.dart';

import '../test/features/home/presentation/revisit_longevity_test.dart'
    as longevity;

// Use a fresh isolated performanceqa package. No user database or clock changes.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  longevity.main();
}
