import 'package:integration_test/integration_test.dart';

import '../test/features/home/presentation/revisit_longevity_test.dart'
    as longevity;
import '../test/features/library/presentation/screens/shelf_scale_test.dart'
    as shelves;

// Use a fresh isolated performanceqa package. No user database or clock changes.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  longevity.main();
  shelves.main();
}
