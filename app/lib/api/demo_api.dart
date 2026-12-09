import 'dart:math';

import 'mitha_api.dart';
import 'models.dart';

/// Dados de exemplo (os mesmos do Figma) para apresentar o app sem backend.
class DemoMithaApi implements MithaApi {
  DemoMithaApi() {
    final agora = DateTime.now();
    _alertas = [
      Alerta(id: 4, tipo: 'sem_efeito', severidade: 'critico', titulo: 'Irrigação sem efeito',
          descricao: 'A umidade não subiu 10 min após irrigar (22,0% → 21,9%).',
          criadoEm: agora.subtract(const Duration(minutes: 40)), lido: false, decisaoId: 1),
      Alerta(id: 3, tipo: 'leitura_anormal', severidade: 'atencao', titulo: 'Leitura estranha',
          descricao: 'Sensor de solo no limite do conversor (ADC 4095): verifique a ligação',
          criadoEm: agora.subtract(const Duration(hours: 3)), lido: false),
      Alerta(id: 2, tipo: 'sem_estacao', severidade: 'atencao', titulo: 'Sem dados do clima',
          descricao: 'Open-Meteo indisponível há 45 min', criadoEm: agora.subtract(const Duration(days: 1)), lido: true),
      Alerta(id: 1, tipo: 'concluida', severidade: 'info', titulo: 'Irrigação concluída',
          descricao: '1,1 s · 20 mL · solo em 26%.', criadoEm: agora.subtract(const Duration(days: 1, hours: 5)), lido: true),
    ];
  }

  late List<Alerta> _alertas;
  final Map<String, bool> _prefs = {
    'sensor_offline': true, 'leitura_anormal': true, 'sem_efeito': true, 'sem_estacao': false, 'concluida': false,
  };
  String _fase = 'frutificacao';
  DateTime? _pausaAte;
  int? _limiteDiarioMl = 60;

  @override
  Future<PausaIrrigacao> definirLimiteDiario(int? limiteMl) {
    _limiteDiarioMl = limiteMl;
    return _atraso(_pausa);
  }

  bool get _pausado => _pausaAte != null && _pausaAte!.isAfter(DateTime.now());
  PausaIrrigacao get _pausa => PausaIrrigacao(
      limiteDiarioMl: _limiteDiarioMl, pausado: _pausado, pausaAte: _pausado ? _pausaAte : null, confirmado: true, enviado: true);

  Future<T> _atraso<T>(T v) => Future.delayed(const Duration(milliseconds: 350), () => v);

  @override
  Future<StatusSistema> status() => _atraso(_pausado
      ? StatusSistema(
          estado: 'pausado',
          titulo: 'Irrigação pausada',
          descricao: 'Retoma às ${_doisDigitos(_pausaAte!.hour)}:${_doisDigitos(_pausaAte!.minute)} · '
              'o fuzzy continua registrando as leituras')
      : StatusSistema(
          estado: 'em_espera', titulo: 'Em espera', descricao: 'Solo adequado · próxima decisão em 4 min'));

  static String _doisDigitos(int n) => n.toString().padLeft(2, '0');

  @override
  Future<PausaIrrigacao> pausa() => _atraso(_pausa);

  @override
  Future<PausaIrrigacao> pausarIrrigacao({Duration duracao = duracaoPausaPadrao}) {
    _pausaAte = DateTime.now().add(duracao);
    return _atraso(_pausa);
  }

  @override
  Future<PausaIrrigacao> retomarIrrigacao() {
    _pausaAte = null;
    return _atraso(_pausa);
  }

  @override
  Future<PedidoIrrigacao> irrigarAgora({double doseMl = doseManualPadrao}) {
    _manuais.insert(0, Irrigacao(
        id: 100 + _manuais.length, ts: DateTime.now(), semEfeito: false, rotulo: 'Manual', manual: true,
        doseMl: doseMl, duracaoMs: (doseMl * 80).round()));
    return _atraso(PedidoIrrigacao(enviado: true, doseMl: doseMl));
  }

  final _manuais = <Irrigacao>[];

  @override
  Future<Leitura?> ultimaLeitura() => _atraso(Leitura(
      ts: DateTime.now().subtract(const Duration(seconds: 40)), soloPct: 24.6, soloAdc: 2112, chuvaPct: 0, temp: 31, ur: 68));

  @override
  Future<void> registrarFcmToken(String token) async {} // demonstração: sem push

  @override
  Future<Leitura?> leituraEm(DateTime em) {
    final fase = em.hour + em.minute / 60;
    return _atraso(Leitura(
        ts: em,
        soloPct: double.parse((23 + 2.5 * sin(fase / 24 * 2 * pi)).toStringAsFixed(1)),
        soloAdc: 2112,
        chuvaPct: 0,
        temp: double.parse((28 + 4 * sin((fase - 9) / 24 * 2 * pi)).toStringAsFixed(1)),
        ur: double.parse((65 - 15 * sin((fase - 9) / 24 * 2 * pi)).toStringAsFixed(0))));
  }

  @override
  Future<Dispositivo> dispositivo() => _atraso(Dispositivo(
      id: 'esp32-01', online: true, ultimaLeitura: DateTime.now().subtract(const Duration(seconds: 40))));

  /// Trecho ampliado do modo demonstração: uma leitura por minuto com pequena oscilação.
  Historico _trechoDemo(String sensor, DateTime inicio, DateTime fim) {
    final (base, amplitude) = switch (sensor) {
      'temperatura' => (28.0, 4.0),
      'umidade_ar' => (65.0, 15.0),
      'chuva' => (2.0, 2.0),
      _ => (23.0, 2.5),
    };
    final pontos = <Ponto>[];
    for (var t = inicio; t.isBefore(fim); t = t.add(const Duration(minutes: 1))) {
      final h = t.hour + t.minute / 60;
      final v = base + amplitude * sin(h / 24 * 2 * pi) + 0.3 * sin(t.minute / 3);
      pontos.add(Ponto(t, double.parse(v.toStringAsFixed(2))));
    }
    return Historico(inicio: inicio, fim: fim, pontos: pontos, irrigacoes: const []);
  }

  @override
  Future<Historico> historico({required String sensor, required String periodo, DateTime? inicio, DateTime? fim}) {
    if (inicio != null && fim != null) return _atraso(_trechoDemo(sensor, inicio, fim));
    return _periodoDemo(sensor, periodo);
  }

  Future<Historico> _periodoDemo(String sensor, String periodo) {
    final fim = DateTime.now();
    final (duracao, passo) = switch (periodo) {
      'dia' => (const Duration(days: 1), const Duration(minutes: 2)),
      'safra' => (const Duration(days: 120), const Duration(hours: 3)),
      _ => (const Duration(days: 7), const Duration(minutes: 15)),
    };
    final inicio = fim.subtract(duracao);
    final (base, amplitude) = switch (sensor) {
      'temperatura' => (28.0, 4.0),
      'umidade_ar' => (65.0, 15.0),
      'chuva' => (2.0, 2.0),
      _ => (23.0, 2.5),
    };
    final pontos = <Ponto>[];
    final irrigacoes = <DateTime>[];
    final total = duracao.inMinutes ~/ passo.inMinutes;
    for (var i = 0; i <= total; i++) {
      final t = inicio.add(passo * i);
      // dente de serra: a umidade cai e sobe após cada irrigação (a cada ~1/7 do período)
      final fase = (i % max(1, total ~/ 7)) / max(1, total ~/ 7);
      final v = sensor == 'umidade_solo'
          ? base + amplitude - 2 * amplitude * fase
          : base + amplitude * sin(i / max(1, total / 7) * 2 * pi);
      pontos.add(Ponto(t, double.parse(v.toStringAsFixed(2))));
      if (sensor == 'umidade_solo' && i > 0 && i % max(1, total ~/ 7) == 0) irrigacoes.add(t);
    }
    final valores = pontos.map((p) => p.valor).toList();
    return _atraso(Historico(
      inicio: inicio, fim: fim, pontos: pontos, irrigacoes: irrigacoes,
      minimo: valores.reduce(min), maximo: valores.reduce(max),
      media: valores.reduce((a, b) => a + b) / valores.length,
    ));
  }

  @override
  Future<ListaIrrigacoes> irrigacoes({String periodo = 'semana'}) {
    final hoje = DateTime.now();
    DateTime h(int diasAtras, int hora, int min) =>
        DateTime(hoje.year, hoje.month, hoje.day - diasAtras, hora, min);
    final itens = [
      Irrigacao(id: 4, ts: h(0, 6, 12), semEfeito: false, rotulo: 'Fuzzy', classe: 'alta', intensidade: 0.62,
          doseMl: 20.3, duracaoMs: 1110, soloProjetado: 20.9, dpvKpa: 2.16),
      Irrigacao(id: 3, ts: h(0, 14, 5), semEfeito: false, rotulo: 'Fuzzy', classe: 'baixa', intensidade: 0.25,
          doseMl: 8.2, duracaoMs: 447, soloProjetado: 22.4, dpvKpa: 1.10),
      Irrigacao(id: 2, ts: h(1, 18, 30), semEfeito: true, rotulo: 'Sem efeito', classe: 'muito_alta', intensidade: 1.0,
          doseMl: 32.8, duracaoMs: 1787, soloProjetado: 20.1, dpvKpa: 2.40),
      Irrigacao(id: 1, ts: h(1, 5, 58), semEfeito: false, rotulo: 'Fuzzy', classe: 'moderada', intensidade: 0.48,
          doseMl: 15.7, duracaoMs: 858, soloProjetado: 21.6, dpvKpa: 1.45),
      ..._manuais,
    ]..sort((a, b) => b.ts.compareTo(a.ts));
    final extraMl = _manuais.fold<double>(0, (s, i) => s + (i.doseMl ?? 0));
    return _atraso(ListaIrrigacoes(quantidade: 9 + _manuais.length, totalMl: 142 + extraMl, itens: itens));
  }

  @override
  Future<ListaAlertas> alertas() =>
      _atraso(ListaAlertas(naoLidos: _alertas.where((a) => !a.lido).length, itens: List.of(_alertas)));

  @override
  Future<DetalheAlerta> detalheAlerta(int id) {
    final a = _alertas.firstWhere((x) => x.id == id, orElse: () => _alertas.first);
    final momento = a.criadoEm.subtract(const Duration(minutes: 10));
    final grafico = [
      for (var i = -24; i <= 24; i++)
        Ponto(momento.add(Duration(minutes: 5 * i)), double.parse((23.0 - 0.04 * (i + 24)).toStringAsFixed(2))),
    ];
    return _atraso(DetalheAlerta(
      alerta: a,
      decisao: a.decisaoId == null
          ? null
          : Decisao(ts: momento, classe: 'muito_alta', intensidade: 1.0, doseMl: 32.8, duracaoMs: 1787, soloPct: 22.0, dpvKpa: 2.40),
      leitura: Leitura(ts: momento, soloPct: 22.0, soloAdc: 2190, chuvaPct: 0, temp: 30, ur: 64),
      grafico: grafico,
    ));
  }

  @override
  Future<void> marcarLido(int id) async {
    _alertas = [for (final a in _alertas) a.id == id ? a.copiaLido() : a];
  }

  @override
  Future<void> marcarTodosLidos() async {
    _alertas = [for (final a in _alertas) a.copiaLido()];
  }

  @override
  Future<Map<String, bool>> preferencias() => _atraso(Map.of(_prefs));

  @override
  Future<Map<String, bool>> salvarPreferencias(Map<String, bool> valores) {
    _prefs.addAll(valores);
    return _atraso(Map.of(_prefs));
  }

  @override
  Future<String> faseCultura() => _atraso(_fase);

  @override
  Future<void> salvarFaseCultura(String fase) async => _fase = fase;
}
