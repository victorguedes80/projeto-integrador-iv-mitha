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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _futuro ??= _carregar();
  }

  Future<Historico> _carregar() =>
      SessaoScope.ler(context).api!.historico(sensor: _sensor, periodo: _periodo);

  void _recarregar() => setState(() => _futuro = _carregar());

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
              physics: const AlwaysScrollableScrollPhysics(),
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
                          pontos: h.pontos,
                          inicio: h.inicio,
                          fim: h.fim,
                          irrigacoes: _sensor == 'umidade_solo' ? h.irrigacoes : const [],
                          larguraFaixaHoras: switch (_periodo) { 'dia' => 0.25, 'safra' => 24.0, _ => 1.5 },
                          unidade: sensor.$3,
                        ),
                      ]),
                    ),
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
