import 'package:material_ui/material_ui.dart';

import 'notificacoes.dart';
import 'screens/login_screen.dart';
import 'screens/shell.dart';
import 'state/sessao.dart';
import 'theme/mitha_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Notificacoes.iniciar(); // Firebase; sem configuração, o app segue sem push
  final sessao = Sessao()..carregar();
  runApp(MithaApp(sessao: sessao));
}

class MithaApp extends StatelessWidget {
  const MithaApp({super.key, required this.sessao});
  final Sessao sessao;

  @override
  Widget build(BuildContext context) {
    return SessaoScope(
      sessao: sessao,
      child: ListenableBuilder(
        listenable: sessao,
        builder: (context, _) => MaterialApp(
          // Trocar a chave ao entrar/sair descarta as telas abertas da sessão anterior
          key: ValueKey(sessao.logado),
          title: 'MITHA',
          debugShowCheckedModeBanner: false,
          theme: buildMithaTheme(Brightness.light), // modo Claro do Figma
          darkTheme: buildMithaTheme(Brightness.dark), // modo Escuro do Figma
          themeMode: ThemeMode.system,
          home: !sessao.carregada
              ? const Scaffold(body: Center(child: CircularProgressIndicator()))
              : sessao.logado
                  ? const Shell()
                  : const LoginScreen(),
        ),
      ),
    );
  }
}
