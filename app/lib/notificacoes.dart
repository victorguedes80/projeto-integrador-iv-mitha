import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// Notificações push pelo Firebase Cloud Messaging.
///
/// Com o app fechado ou em segundo plano, o próprio Android mostra o alerta na barra
/// de notificações (canal "alertas"). Com o app aberto, a tela recebe [recebidasComAppAberto]
/// e mostra um aviso. Se o Firebase não estiver configurado, tudo aqui vira "sem efeito".
class Notificacoes {
  static bool _ativo = false;
  static StreamSubscription<String>? _renovacao;

  static bool get ativo => _ativo;

  /// Chamado uma vez no main(), antes de abrir o app.
  static Future<void> iniciar() async {
    try {
      await Firebase.initializeApp();
      _ativo = true;
    } catch (e) {
      debugPrint('Push desativado: $e');
    }
  }

  /// Pede permissão (Android 13+), envia o token deste celular ao servidor e
  /// reenvia sempre que o Firebase trocar o token.
  static Future<void> registrar(Future<void> Function(String token) enviar) async {
    if (!_ativo) return;
    final fm = FirebaseMessaging.instance;
    final permissao = await fm.requestPermission();
    if (permissao.authorizationStatus == AuthorizationStatus.denied) return;
    final token = await fm.getToken();
    if (token != null) await enviar(token);
    await _renovacao?.cancel();
    _renovacao = fm.onTokenRefresh.listen((t) => enviar(t).catchError((_) {}));
  }

  /// Ao sair da conta: apaga o token, para este celular parar de receber os alertas.
  static Future<void> esquecer() async {
    if (!_ativo) return;
    await _renovacao?.cancel();
    _renovacao = null;
    try {
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
  }

  /// Alertas que chegam enquanto o app está aberto na tela.
  static Stream<RemoteMessage> get recebidasComAppAberto =>
      _ativo ? FirebaseMessaging.onMessage : const Stream.empty();

  /// Toques na notificação com o app em segundo plano.
  static Stream<RemoteMessage> get tocadas => _ativo ? FirebaseMessaging.onMessageOpenedApp : const Stream.empty();

  /// Notificação tocada que abriu o app do zero (estava fechado).
  static Future<RemoteMessage?> tocadaAoAbrir() async => _ativo ? FirebaseMessaging.instance.getInitialMessage() : null;
}
