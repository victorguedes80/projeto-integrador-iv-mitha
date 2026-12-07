import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/sessao.dart';
import '../theme/mitha_colors.dart';
import '../theme/mitha_tokens.dart';
import '../util/formatos.dart';
import '../widgets/comuns.dart';
import '../widgets/grafico.dart';
import '../widgets/mitha_icon.dart';

const _sensores = <(String, String, String)>[
  ('umidade_solo', 'Umidade do solo', '%'),
  ('temperatura', 'Temperatura do ar', '°C'),
  ('umidade_ar', 'Umidade do ar', '%'),
  ('chuva', 'Chuva (molhamento)', '%'),
];

const _periodos = <(String, String, String)>[
  ('dia', 'Dia', 'Resumo do dia'),
  ('semana', 'Semana', 'Resumo da semana'),
  ('safra', 'Safra', 'Resumo da safra'),
];

/// Tela Figma: 02_Histórico.
class HistoricoScreen extends StatefulWidget {
  const HistoricoScreen({super.key});

  @override
  State<HistoricoScreen> createState() => _HistoricoScreenState();
}

class _HistoricoScreenState extends State<HistoricoScreen> {
  String _sensor = 'umidade_solo';
  String _periodo = 'semana';
  Future<Historico>? _futuro;
  bool _rolagemTravada = false; // durante a pinça no gráfico
  DateTime? _momento; // último ponto tocado no gráfico
  Future<Leitura?>? _leituraMomento;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _futuro ??= _carregar();
  }

  Future<Historico> _carregar() =>
      SessaoScope.ler(context).api!.historico(sensor: _sensor, periodo: _periodo);

  void _recarregar() => setState(() {
        _futuro = _carregar();
        _momento = null;
        _leituraMomento = null;
      });

  void _tocarNoGrafico(DateTime t) => setState(() {
        _momento = t;
        _leituraMomento = SessaoScope.ler(context).api!.leituraEm(t);
      });

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    final sensor = _sensores.firstWhere((s) => s.$1 == _sensor);
    final periodo = _periodos.firstWhere((p) => p.$1 == _periodo);

    return Scaffold(
      appBar: AppBar(title: const Text('Histórico')),
      body: Column(children: [
        const FaixaDemo(),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              _recarregar();
              await _futuro;
            },
            child: ListView(
              physics: _rolagemTravada ? const NeverScrollableScrollPhysics() : const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(MithaSpacing.tela),
              children: [
                // Chip/Periodo
                Wrap(spacing: MithaSpacing.sm, children: [
                  for (final p in _periodos)
                    ChoiceChip(
                      label: Text(p.$2,
                          style: t.bodyMedium!.copyWith(color: p.$1 == _periodo ? c.cartao : c.texto)),
                      selected: p.$1 == _periodo,
                      onSelected: (_) {
                        _periodo = p.$1;
                        _recarregar();
                      },
                    ),
                ]),
                const SizedBox(height: MithaSpacing.lg),
                // Seletor/Sensor
                DropdownMenu<String>(
                  initialSelection: _sensor,
                  expandedInsets: EdgeInsets.zero,
                  label: const Text('Sensor'),
                  textStyle: t.titleMedium,
                  trailingIcon: MithaIcon(MithaIcons.seta, color: c.textoSec, size: 20),
                  dropdownMenuEntries: [
                    for (final s in _sensores) DropdownMenuEntry(value: s.$1, label: s.$2),
                  ],
                  onSelected: (v) {
                    if (v == null) return;
                    _sensor = v;
                    _recarregar();
                  },
                ),
                const SizedBox(height: MithaSpacing.lg),
                Carregavel<Historico>(
                  future: _futuro,
                  aoTentarDeNovo: _recarregar,
                  builder: (context, h) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    MithaCard(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        LegendaGrafico(serie: '${sensor.$2} (${sensor.$3})', mostrarIrrigacao: _sensor == 'umidade_solo'),
                        const SizedBox(height: MithaSpacing.md),
                        GraficoSensor(
                          // Um gráfico novo a cada sensor/período: o zoom recomeça do período inteiro.
                          key: ValueKey('$_sensor-$_periodo-${h.inicio.toIso8601String()}'),
                          pontos: h.pontos,
                          inicio: h.inicio,
                          fim: h.fim,
                          irrigacoes: _sensor == 'umidade_solo' ? h.irrigacoes : const [],
                          larguraFaixaHoras: switch (_periodo) { 'dia' => 0.25, 'safra' => 24.0, _ => 1.5 },
                          unidade: sensor.$3,
                          altura: 240,
                          interativo: true,
                          aoTravarRolagem: (travar) => setState(() => _rolagemTravada = travar),
                          aoTocarPonto: _tocarNoGrafico,
                          carregarTrecho: (ini, fim) async => (await SessaoScope.ler(context)
                                  .api!
                                  .historico(sensor: _sensor, periodo: _periodo, inicio: ini, fim: fim))
                              .pontos,
                          selecionado: _momento,
                        ),
                      ]),
                    ),
                    if (_momento != null) ...[
                      const SizedBox(height: MithaSpacing.md),
                      _CardMomento(
                        leitura: _leituraMomento,
                        sensorAtual: _sensor,
                        aoFechar: () => setState(() {
                          _momento = null;
                          _leituraMomento = null;
                        }),
                      ),
                    ],
                    const SizedBox(height: MithaSpacing.lg),
                    Secao(periodo.$3),
                    Row(children: [
                      for (final (rotulo, valor) in [('Mínimo', h.minimo), ('Média', h.media), ('Máximo', h.maximo)]) ...[
                        Expanded(
                          child: MithaCard(
                            padding: const EdgeInsets.all(MithaSpacing.md),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(rotulo, style: t.bodySmall),
                              const SizedBox(height: MithaSpacing.xs),
                              Text(valor == null ? '--' : '${numero(valor)}${sensor.$3}', style: t.titleLarge),
                            ]),
                          ),
                        ),
                        if (rotulo != 'Máximo') const SizedBox(width: MithaSpacing.md),
                      ],
                    ]),
                  ]),
                ),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}


/// Leituras de todos os sensores no instante tocado no gráfico.
class _CardMomento extends StatelessWidget {
  const _CardMomento({required this.leitura, required this.sensorAtual, required this.aoFechar});

  final Future<Leitura?>? leitura;
  final String sensorAtual;
  final VoidCallback aoFechar;

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    return MithaCard(
      child: FutureBuilder<Leitura?>(
        future: leitura,
        builder: (context, snap) {
          final l = snap.data;
          Widget valor(String chave, String nome, String texto) {
            final destaque = chave == sensorAtual;
            return Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(nome, style: t.bodySmall!.copyWith(color: c.textoSec)),
                const SizedBox(height: MithaSpacing.xs),
                Text(texto,
                    style: t.titleMedium!.copyWith(
                      color: destaque ? c.primaria : c.texto,
                      fontWeight: destaque ? FontWeight.w700 : null,
                    )),
              ]),
            );
          }

          final String titulo;
          if (snap.connectionState != ConnectionState.done) {
            titulo = 'Buscando as leituras…';
          } else if (snap.hasError || l == null) {
            titulo = 'Sem leitura perto deste horário';
          } else {
            titulo = 'Leituras de ${quando(l.ts)}';
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(titulo, style: t.titleSmall)),
              InkWell(
                onTap: aoFechar,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Text('Fechar', style: t.bodySmall!.copyWith(color: c.primaria)),
                ),
              ),
            ]),
            if (l != null) ...[
              const SizedBox(height: MithaSpacing.sm),
              Row(children: [
                valor('umidade_solo', 'Solo', l.soloPct == null ? '--' : '${numero(l.soloPct)}%'),
                valor('chuva', 'Chuva', l.chovendo == null ? '--' : (l.chovendo! ? 'Sim' : 'Não')),
                valor('temperatura', 'Temp. ar', l.temp == null ? '--' : '${numero(l.temp)}°C'),
                valor('umidade_ar', 'Umid. ar', l.ur == null ? '--' : '${numero(l.ur, casas: 0)}%'),
              ]),
            ],
          ]);
        },
      ),
    );
  }
}
