/// Modelos das respostas da API do backend (ver backend/README.md).
library;

DateTime? _data(Object? v) => v is String ? DateTime.tryParse(v) : null;
double? _num(Object? v) => v is num ? v.toDouble() : null;
int? _int(Object? v) => v is num ? v.toInt() : null;

/// GET /status — estado do Card/StatusSistema.
class StatusSistema {
  StatusSistema({required this.estado, required this.titulo, required this.descricao});

  /// em_espera | irrigando | sem_dados_clima | offline | pausado | chuva
  final String estado;
  final String titulo;
  final String descricao;

  factory StatusSistema.fromJson(Map<String, dynamic> j) => StatusSistema(
        estado: j['estado'] as String? ?? 'offline',
        titulo: j['titulo'] as String? ?? '',
        descricao: j['descricao'] as String? ?? '',
      );
}

/// GET /leituras/ultima e leituras do Detalhe.
class Leitura {
  Leitura({required this.ts, this.soloPct, this.soloAdc, this.chuvaPct, this.temp, this.ur});

  final DateTime ts;
  final double? soloPct;
  final int? soloAdc;
  final double? chuvaPct;
  final double? temp;
  final double? ur;

  factory Leitura.fromJson(Map<String, dynamic> j) => Leitura(
        ts: _data(j['ts']) ?? DateTime.now(),
        soloPct: _num(j['solo_pct']),
        soloAdc: _int(j['solo_adc']),
        chuvaPct: _num(j['chuva_pct']),
        temp: _num(j['temp']),
        ur: _num(j['ur']),
      );

  /// Sensor de solo no limite do conversor ou com umidade impossível: provável defeito.
  /// Com a calibração de 03/12/2026, 0% é um valor válido (solo muito seco).
  bool get soloAnormal =>
      (soloAdc != null && (soloAdc! <= 0 || soloAdc! >= 4095)) ||
      (soloPct != null && (soloPct! < 0 || soloPct! > 100));

  /// Estado do solo pela umidade volumétrica: o conjunto do Fuzzy DPV com maior
  /// pertinência (seco, moderado ou úmido) e "Encharcado" a partir da saturação
  /// medida na calibração (50%).
  String? get estadoSolo => soloPct == null ? null : estadoDoSolo(soloPct!);
  bool get soloEncharcado => soloPct != null && soloPct! >= limiteEncharcado;

  /// O sensor de chuva mede molhamento (0–100%). Acima de 30% consideramos chuva.
  bool? get chovendo => chuvaPct == null ? null : chuvaPct! >= 30;
}

/// Saturação do solo do vaso, medida na calibração (data/calibracao/).
const double limiteEncharcado = 50.0;

/// Cruzamentos das funções de pertinência do Fuzzy DPV (seco: 20,17–22,79;
/// moderado: 20,17–22,79–25,44; úmido: a partir de 22,79–25,44).
const double _secoModerado = 21.48;
const double _moderadoUmido = 24.12;

String estadoDoSolo(double pct) {
  if (pct >= limiteEncharcado) return 'Encharcado';
  if (pct >= _moderadoUmido) return 'Úmido';
  if (pct >= _secoModerado) return 'Moderado';
  return 'Seco';
}

/// Duração do botão "Pausar" do Painel (o backend aceita até 48 h).
const Duration duracaoPausaPadrao = Duration(hours: 10);

/// GET /irrigacao/pausa, POST /irrigacao/pausa e POST /irrigacao/retomar.
class PausaIrrigacao {
  PausaIrrigacao({required this.pausado, this.pausaAte, this.confirmado = false, this.enviado});

  /// true enquanto a irrigação automática está pausada pelo app.
  final bool pausado;
  final DateTime? pausaAte;

  /// A última leitura do ESP32 já mostra o mesmo estado (pausado ou ativo).
  final bool confirmado;

  /// Só nas respostas de pausar/retomar: false se o broker não aceitou o
  /// comando agora (o servidor reenvia ao reconectar).
  final bool? enviado;

  factory PausaIrrigacao.fromJson(Map<String, dynamic> j) => PausaIrrigacao(
        pausado: j['pausado'] == true,
        pausaAte: _data(j['pausa_ate']),
        confirmado: j['confirmado'] == true,
        enviado: j['enviado'] is bool ? j['enviado'] as bool : null,
      );
}

/// GET /dispositivo
class Dispositivo {
  Dispositivo({this.id, required this.online, this.ultimaLeitura});

  final String? id;
  final bool online;
  final DateTime? ultimaLeitura;

  factory Dispositivo.fromJson(Map<String, dynamic> j) => Dispositivo(
        id: j['id'] as String?,
        online: j['online'] as bool? ?? false,
        ultimaLeitura: _data(j['ultima_leitura']),
      );
}

class Ponto {
  Ponto(this.t, this.valor);
  final DateTime t;
  final double valor;

  static List<Ponto> lista(Object? v) => [
        for (final p in (v as List? ?? const []))
          if (_data((p as Map)['t']) != null && p['valor'] is num) Ponto(_data(p['t'])!, (p['valor'] as num).toDouble()),
      ];
}

/// GET /historico
class Historico {
  Historico({required this.inicio, required this.fim, required this.pontos, required this.irrigacoes,
      this.minimo, this.media, this.maximo});

  final DateTime inicio;
  final DateTime fim;
  final List<Ponto> pontos;
  final List<DateTime> irrigacoes;
  final double? minimo, media, maximo;

  factory Historico.fromJson(Map<String, dynamic> j) {
    final r = (j['resumo'] as Map?) ?? const {};
    return Historico(
      inicio: _data(j['inicio']) ?? DateTime.now().subtract(const Duration(days: 7)),
      fim: _data(j['fim']) ?? DateTime.now(),
      pontos: Ponto.lista(j['pontos']),
      irrigacoes: [for (final i in (j['irrigacoes'] as List? ?? const [])) if (_data((i as Map)['t']) != null) _data(i['t'])!],
      minimo: _num(r['minimo']),
      media: _num(r['media']),
      maximo: _num(r['maximo']),
    );
  }
}

/// Item de GET /irrigacoes
class Irrigacao {
  Irrigacao({required this.id, required this.ts, required this.semEfeito, required this.rotulo,
      this.classe, this.intensidade, this.doseMl, this.duracaoMs, this.soloProjetado, this.dpvKpa});

  final int id;
  final DateTime ts;
  final bool semEfeito;
  final String rotulo;
  final String? classe;
  final double? intensidade, doseMl, soloProjetado, dpvKpa;
  final int? duracaoMs;

  factory Irrigacao.fromJson(Map<String, dynamic> j) => Irrigacao(
        id: _int(j['id']) ?? 0,
        ts: _data(j['ts']) ?? DateTime.now(),
        semEfeito: j['sem_efeito'] == true || j['tipo'] == 'sem_efeito',
        rotulo: j['rotulo'] as String? ?? '',
        classe: j['classe'] as String?,
        intensidade: _num(j['intensidade']),
        doseMl: _num(j['dose_ml']),
        duracaoMs: _int(j['duracao_ms']),
        soloProjetado: _num(j['solo_projetado']),
        dpvKpa: _num(j['dpv_kpa']),
      );
}

class ListaIrrigacoes {
  ListaIrrigacoes({required this.quantidade, required this.totalMl, required this.itens});
  final int quantidade;
  final double totalMl;
  final List<Irrigacao> itens;

  factory ListaIrrigacoes.fromJson(Map<String, dynamic> j) {
    final r = (j['resumo'] as Map?) ?? const {};
    return ListaIrrigacoes(
      quantidade: _int(r['quantidade']) ?? 0,
      totalMl: _num(r['total_ml']) ?? 0,
      itens: [for (final i in (j['itens'] as List? ?? const [])) Irrigacao.fromJson(Map<String, dynamic>.from(i as Map))],
    );
  }
}

/// Item de GET /alertas
class Alerta {
  Alerta({required this.id, required this.tipo, required this.severidade, required this.titulo,
      required this.descricao, required this.criadoEm, required this.lido, this.decisaoId});

  final int id;

  /// sensor_offline | leitura_anormal | sem_efeito | sem_estacao | concluida
  final String tipo;

  /// info | atencao | critico
  final String severidade;
  final String titulo;
  final String descricao;
  final DateTime criadoEm;
  final bool lido;
  final int? decisaoId;

  Alerta copiaLido() => Alerta(id: id, tipo: tipo, severidade: severidade, titulo: titulo,
      descricao: descricao, criadoEm: criadoEm, lido: true, decisaoId: decisaoId);

  factory Alerta.fromJson(Map<String, dynamic> j) => Alerta(
        id: _int(j['id']) ?? 0,
        tipo: j['tipo'] as String? ?? '',
        severidade: j['severidade'] as String? ?? 'info',
        titulo: j['titulo'] as String? ?? '',
        descricao: j['descricao'] as String? ?? '',
        criadoEm: _data(j['criado_em']) ?? DateTime.now(),
        lido: j['lido'] as bool? ?? false,
        decisaoId: _int(j['decisao_id']),
      );
}

class ListaAlertas {
  ListaAlertas({required this.naoLidos, required this.itens});
  final int naoLidos;
  final List<Alerta> itens;

  factory ListaAlertas.fromJson(Map<String, dynamic> j) => ListaAlertas(
        naoLidos: _int(j['nao_lidos']) ?? 0,
        itens: [for (final a in (j['itens'] as List? ?? const [])) Alerta.fromJson(Map<String, dynamic>.from(a as Map))],
      );
}

/// Decisão do Fuzzy DPV ligada a um alerta.
class Decisao {
  Decisao({required this.ts, this.classe, this.intensidade, this.doseMl, this.duracaoMs, this.soloPct, this.dpvKpa});
  final DateTime ts;
  final String? classe;
  final double? intensidade, doseMl, soloPct, dpvKpa;
  final int? duracaoMs;

  factory Decisao.fromJson(Map<String, dynamic> j) => Decisao(
        ts: _data(j['ts']) ?? DateTime.now(),
        classe: j['classe'] as String?,
        intensidade: _num(j['intensidade']),
        doseMl: _num(j['dose_ml']),
        duracaoMs: _int(j['duracao_ms']),
        soloPct: _num(j['solo_pct']),
        dpvKpa: _num(j['dpv_kpa']),
      );
}

/// GET /alertas/{id}
class DetalheAlerta {
  DetalheAlerta({required this.alerta, this.decisao, this.leitura, required this.grafico});
  final Alerta alerta;
  final Decisao? decisao;
  final Leitura? leitura;
  final List<Ponto> grafico;

  factory DetalheAlerta.fromJson(Map<String, dynamic> j) => DetalheAlerta(
        alerta: Alerta.fromJson(Map<String, dynamic>.from(j['alerta'] as Map)),
        decisao: j['decisao'] is Map ? Decisao.fromJson(Map<String, dynamic>.from(j['decisao'] as Map)) : null,
        leitura: j['leituras_no_momento'] is Map
            ? Leitura.fromJson(Map<String, dynamic>.from(j['leituras_no_momento'] as Map))
            : null,
        grafico: Ponto.lista(j['grafico']),
      );
}

/// Chaves de GET/PUT /preferencias/notificacoes, na ordem da tela.
const preferenciasNotificacao = <(String, String, String)>[
  ('sensor_offline', 'Sensor offline', 'Crítico'),
  ('leitura_anormal', 'Leitura anormal', 'Crítico'),
  ('sem_efeito', 'Irrigação sem efeito', 'Crítico'),
  ('sem_estacao', 'Sem dados do clima', 'Atenção'),
  ('concluida', 'Irrigação concluída', 'Informativo'),
];

const fasesCultura = <(String, String)>[
  ('muda', 'Muda'),
  ('floracao', 'Floração'),
  ('frutificacao', 'Frutificação'),
];
