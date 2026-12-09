import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Endereço da API. Troque sem mexer no código com:
/// flutter run --dart-define=API_URL=https://outro-dominio/api
const apiUrlPadrao = String.fromEnvironment(
  'API_URL',
  defaultValue: 'https://mitha-broker.chilecentral.cloudapp.azure.com/api',
);

class ApiException implements Exception {
  ApiException(this.mensagem, {this.status});
  final String mensagem;
  final int? status;
  bool get naoAutorizado => status == 401;

  @override
  String toString() => mensagem;
}

/// Contrato usado pelas telas. Há duas implementações: [HttpMithaApi] (backend real)
/// e DemoMithaApi (dados de exemplo do Figma, para apresentações).
abstract class MithaApi {
  Future<StatusSistema> status();
  Future<Leitura?> ultimaLeitura();
  Future<Dispositivo> dispositivo();
  Future<PausaIrrigacao> pausa();
  Future<PausaIrrigacao> pausarIrrigacao({Duration duracao = duracaoPausaPadrao});
  Future<PausaIrrigacao> retomarIrrigacao();
  Future<PausaIrrigacao> definirLimiteDiario(int? limiteMl);
  /// Irriga agora, sem esperar o fuzzy. Ignora a pausa e a chuva (que valem só
  /// para a irrigação automática); o ESP32 mantém o limite diário configurado.
  Future<PedidoIrrigacao> irrigarAgora({double doseMl = doseManualPadrao});
  /// Com [inicio] e [fim], devolve só aquele trecho, com passo fino (até 1 min) para o zoom.
  Future<Historico> historico({required String sensor, required String periodo, DateTime? inicio, DateTime? fim});
  /// Leitura mais próxima de um instante (toque no gráfico do Histórico).
  Future<Leitura?> leituraEm(DateTime em);
  /// Registra este celular para receber os alertas como notificação push.
  Future<void> registrarFcmToken(String token);
  Future<ListaIrrigacoes> irrigacoes({String periodo = 'semana'});
  Future<ListaAlertas> alertas();
  Future<DetalheAlerta> detalheAlerta(int id);
  Future<void> marcarLido(int id);
  Future<void> marcarTodosLidos();
  Future<Map<String, bool>> preferencias();
  Future<Map<String, bool>> salvarPreferencias(Map<String, bool> valores);
  Future<String> faseCultura();
  Future<void> salvarFaseCultura(String fase);
}

class HttpMithaApi implements MithaApi {
  HttpMithaApi({required this.token, this.base = apiUrlPadrao, http.Client? cliente})
      : _cliente = cliente ?? http.Client();

  final String token;
  final String base;
  final http.Client _cliente;

  /// POST /auth/login → token. Lança [ApiException] se falhar.
  static Future<String> login(String email, String senha, {String base = apiUrlPadrao, http.Client? cliente}) async {
    final c = cliente ?? http.Client();
    try {
      final r = await c
          .post(Uri.parse('$base/auth/login'),
              headers: {'Content-Type': 'application/json'}, body: jsonEncode({'email': email, 'senha': senha}))
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 401) throw ApiException('E-mail ou senha incorretos', status: 401);
      if (r.statusCode != 200) throw ApiException('Erro no servidor (${r.statusCode})', status: r.statusCode);
      return (jsonDecode(utf8.decode(r.bodyBytes)) as Map)['token'] as String;
    } on TimeoutException {
      throw ApiException('O servidor não respondeu. Verifique a internet.');
    } on http.ClientException {
      throw ApiException('Sem conexão com o servidor.');
    }
  }

  Future<dynamic> _req(String metodo, String caminho, {Map<String, String>? query, Object? corpo}) async {
    final uri = Uri.parse('$base$caminho').replace(queryParameters: query);
    final headers = {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'};
    try {
      final r = await (switch (metodo) {
        'POST' => _cliente.post(uri, headers: headers, body: corpo == null ? null : jsonEncode(corpo)),
        'PUT' => _cliente.put(uri, headers: headers, body: jsonEncode(corpo)),
        _ => _cliente.get(uri, headers: headers),
      })
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 401) throw ApiException('Sessão expirada. Entre de novo.', status: 401);
      if (r.statusCode == 404) return null;
      if (r.statusCode >= 400) throw ApiException('Erro no servidor (${r.statusCode})', status: r.statusCode);
      return r.body.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
    } on TimeoutException {
      throw ApiException('O servidor não respondeu. Verifique a internet.');
    } on http.ClientException {
      throw ApiException('Sem conexão com o servidor.');
    }
  }

  Map<String, dynamic> _mapa(dynamic v) => Map<String, dynamic>.from(v as Map);

  @override
  Future<StatusSistema> status() async => StatusSistema.fromJson(_mapa(await _req('GET', '/status')));

  @override
  Future<Leitura?> ultimaLeitura() async {
    final r = await _req('GET', '/leituras/ultima');
    return r == null ? null : Leitura.fromJson(_mapa(r));
  }

  @override
  Future<void> registrarFcmToken(String token) async =>
      _req('POST', '/dispositivos/fcm-token', corpo: {'token': token});

  @override
  Future<Leitura?> leituraEm(DateTime em) async {
    final r = await _req('GET', '/leituras', query: {'em': em.toUtc().toIso8601String()});
    return r == null ? null : Leitura.fromJson(_mapa(r));
  }

  @override
  Future<Dispositivo> dispositivo() async => Dispositivo.fromJson(_mapa(await _req('GET', '/dispositivo')));

  @override
  Future<PausaIrrigacao> pausa() async => PausaIrrigacao.fromJson(_mapa(await _req('GET', '/irrigacao/pausa')));

  @override
  Future<PausaIrrigacao> pausarIrrigacao({Duration duracao = duracaoPausaPadrao}) async =>
      PausaIrrigacao.fromJson(
          _mapa(await _req('POST', '/irrigacao/pausa', corpo: {'horas': duracao.inMinutes / 60})));

  @override
  Future<PausaIrrigacao> retomarIrrigacao() async =>
      PausaIrrigacao.fromJson(_mapa(await _req('POST', '/irrigacao/retomar')));

  @override
  Future<PausaIrrigacao> definirLimiteDiario(int? limiteMl) async {
    final r = await _req('PUT', '/irrigacao/limite-diario', corpo: {'limite_diario_ml': limiteMl});
    if (r == null) throw ApiException('Atualize o servidor para configurar o limite diário.');
    return PausaIrrigacao.fromJson(_mapa(r));
  }

  @override
  Future<PedidoIrrigacao> irrigarAgora({double doseMl = doseManualPadrao}) async =>
      PedidoIrrigacao.fromJson(_mapa(await _req('POST', '/irrigacao/manual', corpo: {'dose_ml': doseMl})));

  @override
  Future<Historico> historico({required String sensor, required String periodo, DateTime? inicio, DateTime? fim}) async =>
      Historico.fromJson(_mapa(await _req('GET', '/historico', query: {
        'sensor': sensor,
        'periodo': periodo,
        if (inicio != null) 'inicio': inicio.toUtc().toIso8601String(),
        if (fim != null) 'fim': fim.toUtc().toIso8601String(),
      })));

  @override
  Future<ListaIrrigacoes> irrigacoes({String periodo = 'semana'}) async =>
      ListaIrrigacoes.fromJson(_mapa(await _req('GET', '/irrigacoes', query: {'periodo': periodo})));

  @override
  Future<ListaAlertas> alertas() async => ListaAlertas.fromJson(_mapa(await _req('GET', '/alertas')));

  @override
  Future<DetalheAlerta> detalheAlerta(int id) async {
    final r = await _req('GET', '/alertas/$id');
    if (r == null) throw ApiException('Alerta não encontrado');
    return DetalheAlerta.fromJson(_mapa(r));
  }

  @override
  Future<void> marcarLido(int id) async => _req('POST', '/alertas/$id/lido');

  @override
  Future<void> marcarTodosLidos() async => _req('POST', '/alertas/lidos');

  Map<String, bool> _prefs(dynamic v) => {for (final e in (v as Map).entries) e.key as String: e.value == true};

  @override
  Future<Map<String, bool>> preferencias() async => _prefs(await _req('GET', '/preferencias/notificacoes'));

  @override
  Future<Map<String, bool>> salvarPreferencias(Map<String, bool> valores) async =>
      _prefs(await _req('PUT', '/preferencias/notificacoes', corpo: valores));

  @override
  Future<String> faseCultura() async => (_mapa(await _req('GET', '/cultura/fase'))['fase'] as String?) ?? 'frutificacao';

  @override
  Future<void> salvarFaseCultura(String fase) async => _req('PUT', '/cultura/fase', corpo: {'fase': fase});
}
