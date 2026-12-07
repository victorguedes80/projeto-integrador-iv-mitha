import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/sessao.dart';
import '../theme/mitha_colors.dart';
import '../theme/mitha_tokens.dart';
import '../util/formatos.dart';
import '../widgets/comuns.dart';
import '../widgets/event_items.dart';
import '../widgets/mitha_icon.dart';

/// Tela Figma: 03_Irrigações — uma linha por decisão do Fuzzy DPV em que a bomba ligou.
class IrrigacoesScreen extends StatefulWidget {
  const IrrigacoesScreen({super.key, required this.aoIrParaAba});
  final ValueChanged<int> aoIrParaAba;

  @override
  State<IrrigacoesScreen> createState() => _IrrigacoesScreenState();
}

class _IrrigacoesScreenState extends State<IrrigacoesScreen> with AtualizacaoPeriodica<IrrigacoesScreen> {
  Future<ListaIrrigacoes>? _futuro;

  @override
  Duration get intervalo => const Duration(minutes: 2);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _futuro ??= _carregar();
  }

  Future<ListaIrrigacoes> _carregar() => SessaoScope.ler(context).api!.irrigacoes(periodo: 'semana');

  @override
  void atualizar() => setState(() => _futuro = _carregar());

  static String _motivo(Irrigacao i) {
    if (i.semEfeito) return 'A umidade do solo não subiu 10 min após irrigar';
    final dpv = i.dpvKpa == null ? '' : ' · DPV ${numero(i.dpvKpa, casas: 2)} kPa (${classeDpv(i.dpvKpa)})';
    return 'Solo projetado ${numero(i.soloProjetado)}%$dpv';
  }

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Irrigações')),
      body: Column(children: [
        const FaixaDemo(),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              atualizar();
              await _futuro;
            },
            child: Carregavel<ListaIrrigacoes>(
              future: _futuro,
              aoTentarDeNovo: atualizar,
              builder: (context, lista) {
                // Agrupa por dia mantendo a ordem (mais recente primeiro)
                final grupos = <String, List<Irrigacao>>{};
                for (final i in lista.itens) {
                  grupos.putIfAbsent(rotuloDia(i.ts), () => []).add(i);
                }
                return ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(MithaSpacing.tela),
                  children: [
                    MithaCard(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Esta semana', style: t.bodySmall),
                        const SizedBox(height: MithaSpacing.xs),
                        Text(
                          '${lista.quantidade} ${lista.quantidade == 1 ? 'irrigação' : 'irrigações'} · '
                          '${numero(lista.totalMl, casas: 0)} mL no total',
                          style: t.titleMedium,
                        ),
                      ]),
                    ),
                    if (lista.itens.isEmpty)
                      const Vazio(icone: MithaIcons.irrigacao, texto: 'Nenhuma irrigação nesta semana'),
                    for (final MapEntry(key: dia, value: itens) in grupos.entries) ...[
                      const SizedBox(height: MithaSpacing.md),
                      Text(dia, style: t.titleMedium!.copyWith(color: c.textoSec)),
                      const SizedBox(height: MithaSpacing.sm),
                      for (final i in itens) ...[
                        IrrigationItem(
                          semEfeito: i.semEfeito,
                          horarioEDuracao: '${hora(i.ts)} · ${segundos(i.duracaoMs)}',
                          etiqueta: i.semEfeito ? 'Sem efeito' : 'Fuzzy',
                          motivo: _motivo(i),
                          onTap: () => widget.aoIrParaAba(1),
                        ),
                        const SizedBox(height: MithaSpacing.sm),
                      ],
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ]),
    );
  }
}
