import 'package:material_ui/material_ui.dart';

import '../api/mitha_api.dart';
import '../api/models.dart';
import '../state/sessao.dart';
import '../theme/mitha_colors.dart';
import '../theme/mitha_tokens.dart';
import '../util/formatos.dart';
import '../widgets/comuns.dart';
import '../widgets/event_items.dart';
import '../widgets/mitha_icon.dart';

/// Tela Figma: 03_Irrigações — uma linha por irrigação (decisão do Fuzzy DPV ou botão "Irrigar agora").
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

  bool _enviando = false;

  /// Irrigação manual: liga a bomba agora, mesmo com a irrigação automática
  /// pausada ou com chuva. O ESP32 mantém o limite diário configurado.
  Future<void> _irrigarAgora() async {
    var dose = doseManualPadrao;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogo) => AlertDialog(
          title: const Text('Irrigar agora?'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('A bomba liga na hora, mesmo com a irrigação automática pausada ou com chuva. '
                'A dose conta para o limite diário configurado no painel.'),
            const SizedBox(height: MithaSpacing.md),
            SegmentedButton<double>(
              segments: [
                for (final d in dosesManuais) ButtonSegment(value: d, label: Text('${d.round()} mL')),
              ],
              selected: {dose},
              onSelectionChanged: (s) => setDialogo(() => dose = s.first),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Irrigar')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final api = SessaoScope.ler(context).api!;
    final mensageiro = ScaffoldMessenger.of(context);
    setState(() => _enviando = true);
    try {
      final r = await api.irrigarAgora(doseMl: dose);
      mensageiro.showSnackBar(SnackBar(
        content: Text(r.enviado
            ? 'Pedido de ${r.doseMl.round()} mL enviado. A rega aparece aqui na próxima leitura do ESP32.'
            : 'O servidor não conseguiu falar com o broker agora. Tente de novo em instantes.'),
      ));
      // A irrigação só entra na lista quando o ESP32 confirma (próxima leitura, até 1 min).
      Future.delayed(const Duration(seconds: 70), () {
        if (mounted) atualizar();
      });
    } on ApiException catch (e) {
      mensageiro.showSnackBar(SnackBar(content: Text('Não foi possível irrigar: $e')));
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  static String _motivo(Irrigacao i) {
    if (i.semEfeito) return 'A umidade do solo não subiu 10 min após irrigar';
    if (i.manual) return 'Pedida pelo botão Irrigar agora';
    final dpv = i.dpvKpa == null ? '' : ' · DPV ${numero(i.dpvKpa, casas: 2)} kPa (${classeDpv(i.dpvKpa)})';
    return 'Solo projetado ${numero(i.soloProjetado)}%$dpv';
  }

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Irrigações'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: MithaSpacing.tela),
            child: FilledButton.icon(
              // O tema dá aos botões largura mínima infinita; na AppBar ele precisa caber ao lado do título.
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: _enviando ? null : _irrigarAgora,
              icon: MithaIcon(MithaIcons.irrigacao, size: 18, color: Theme.of(context).colorScheme.onPrimary),
              label: Text(_enviando ? 'Enviando...' : 'Irrigar agora'),
            ),
          ),
        ],
      ),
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
                          horarioEDuracao: '${hora(i.ts)} · ${segundos(i.duracaoMs)}'
                              '${i.doseMl == null ? '' : ' · ${numero(i.doseMl, casas: 0)} mL'}',
                          etiqueta: i.semEfeito ? 'Sem efeito' : (i.manual ? 'Manual' : 'Fuzzy'),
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
