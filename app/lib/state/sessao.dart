import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/demo_api.dart';
import '../api/mitha_api.dart';
import '../notificacoes.dart';

/// Sessão do usuário: guarda o token e entrega a API certa (real ou demonstração).
class Sessao extends ChangeNotifier {
  static const _chaveToken = 'mitha_token';

  MithaApi? _api;
  bool _demo = false;
  bool _carregada = false;

  MithaApi? get api => _api;
  bool get logado => _api != null;
  bool get demo => _demo;
  bool get carregada => _carregada;

  /// Restaura o login salvo ao abrir o app.
  Future<void> carregar() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_chaveToken);
    if (token != null) _api = HttpMithaApi(token: token);
    _carregada = true;
    notifyListeners();
  }

  Future<void> entrar(String email, String senha) async {
    final token = await HttpMithaApi.login(email.trim(), senha);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_chaveToken, token);
    _api = HttpMithaApi(token: token);
    _demo = false;
    notifyListeners();
  }

  void entrarDemo() {
    _api = DemoMithaApi();
    _demo = true;
    notifyListeners();
  }

  Future<void> sair() async {
    if (!_demo) await Notificacoes.esquecer();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_chaveToken);
    _api = null;
    _demo = false;
    notifyListeners();
  }

  /// Telas chamam isto ao receber um erro: sessão vencida leva de volta ao login.
  void tratarErro(Object erro) {
    if (erro is ApiException && erro.naoAutorizado) sair();
  }
}

/// Dá acesso à [Sessao] em qualquer tela: `SessaoScope.of(context)`.
class SessaoScope extends InheritedNotifier<Sessao> {
  const SessaoScope({super.key, required Sessao sessao, required super.child}) : super(notifier: sessao);

  static Sessao of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SessaoScope>()!.notifier!;

  /// Acesso sem se inscrever para reconstruir (para uso em callbacks).
  static Sessao ler(BuildContext context) =>
      (context.getElementForInheritedWidgetOfExactType<SessaoScope>()!.widget as SessaoScope).notifier!;
}
