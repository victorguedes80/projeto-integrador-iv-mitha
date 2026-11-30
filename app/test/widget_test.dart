import 'package:flutter_test/flutter_test.dart';
import 'package:mitha/main.dart';
import 'package:mitha/state/sessao.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('sem login salvo, abre a tela de Login', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final sessao = Sessao();
    await sessao.carregar();

    await tester.pumpWidget(MithaApp(sessao: sessao));
    await tester.pumpAndSettle();

    expect(find.text('MITHA'), findsOneWidget);
    expect(find.text('Entrar'), findsOneWidget);
    expect(find.text('Ver demonstração (sem login)'), findsOneWidget);
  });
}
