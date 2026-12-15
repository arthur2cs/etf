import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:etf_reminder/models/etf.dart';
import 'package:etf_reminder/screens/home_screen.dart';
import 'package:etf_reminder/services/portfolio_repository.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Home page shows the Google sign-in CTA when signed out', (WidgetTester tester) async {
    // Pumping HomeScreen directly (instead of the full app) avoids exercising
    // google_sign_in / flutter_local_notifications platform channels, which
    // aren't available in the widget test environment.
    final repository = PortfolioRepository();

    await tester.pumpWidget(MaterialApp(home: HomeScreen(repository: repository)));
    await tester.pump();

    expect(find.text('Suivi PEA'), findsOneWidget);
    expect(find.text('Se connecter avec Google'), findsOneWidget);
  });

  testWidgets('Tapping the fox opens the rules sheet, the cross closes it', (tester) async {
    final repository = PortfolioRepository()
      ..etfs = const [
        Etf(isin: 'US', name: 'S&P 500', category: 'US', region: AcwiRegion.us, acwiWeightPct: 62.7),
        Etf(isin: 'EU', name: 'Europe 600', category: 'Europe', region: AcwiRegion.europe, acwiWeightPct: 14.9),
        Etf(isin: 'EM', name: 'Emergent', category: 'Émergents', region: AcwiRegion.emerging, acwiWeightPct: 11.3),
      ]
      ..perf6mByIsin = {'US': 4.0, 'EU': -2.0, 'EM': 12.5};

    await tester.pumpWidget(MaterialApp(home: HomeScreen(repository: repository)));
    await tester.pump();

    await tester.tap(find.byTooltip('Règles de calcul'));
    await tester.pumpAndSettle();
    expect(find.text('Règles de calcul'), findsOneWidget);
    expect(find.text('Jamais de vente'), findsOneWidget);
    expect(find.text('Émergents +12,5 % → 33,0 %'), findsOneWidget);

    await tester.tap(find.byTooltip('Fermer'));
    await tester.pumpAndSettle();
    expect(find.text('Jamais de vente'), findsNothing);
  });
}
