import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/sessao.dart';
import '../theme/mitha_colors.dart';
import '../theme/mitha_tokens.dart';
import '../util/formatos.dart';
import '../widgets/comuns.dart';
import '../widgets/event_items.dart';
import '../widgets/grafico.dart';
import '../widgets/mitha_icon.dart';
import '../widgets/sensor_card.dart';

/// Tela Figma: 06_Detalhe do evento. Ao tocar em "Ver no Histórico", devolve 'historico'.
class DetalheScreen extends StatefulWidget {
  const DetalheScreen({super.key, required this.alertaId});
  final int alertaId;

  @override
  State<DetalheScreen> createState() => _DetalheScreenState();
}

class _DetalheScreenState extends State<DetalheScreen> {
  Future<DetalheAlerta>? _futuro;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _futuro ??= _carregar();
  }

  Future<DetalheAlerta> _carregar() => SessaoScope.ler(context).api!.detalheAlerta(widget.alertaId);

  static String _explicacao(DetalheAlerta d) {
    final a = d.alerta;
    final dec = d.decisao;
    switch (a.tipo) {
      case 'sem_efeito':
        final acao = dec == null
            ? 'O Fuzzy acionou a bomba'
            : 'Às ${hora(dec.ts)} o Fuzzy acionou a bomba por ${segundos(dec.duracaoMs)} (${numero(dec.doseMl)} mL)';
        return '$acao, mas a umidade do solo não subiu nos 10 minutos seguintes. '
            'Possíveis causas: reservatório vazio, mangueira solta ou sensor fora da posição.';
      case 'sensor_offline':
        return 'O ESP32 parou de enviar leituras ao servidor. Verifique a energia e o Wi-Fi (rede de 2,4 GHz). '
            'As leituras guardadas no ESP32 são enviadas quando a conexão voltar.';
      case 'leitura_anormal':
        return 'O sensor de umidade do solo enviou um valor no limite da escala. '
            'Isso costuma indicar mau contato, fio solto ou sensor fora da terra.';
      case 'sem_estacao':
        return 'O ESP32 não conseguiu consultar a Open-Meteo. Sem temperatura e umidade do ar não há DPV, '
            'e o fuzzy não aciona a bomba até a consulta voltar.';
      case 'concluida':
        return 'A irrigação aumentou a umidade do solo como esperado. ${a.descricao}';
      default:
        return a.descricao;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Detalhe do evento')),
      body: Carregavel<DetalheAlerta>(
        future: _futuro,
        aoTentarDeNovo: () => setState(() => _futuro = _carregar()),
        builder: _conteudo,
      ),
    );
  }

  Widget _conteudo(BuildContext context, DetalheAlerta d) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    final a = d.alerta;
    final l = d.leitura;
    final momento = d.decisao?.ts ?? a.criadoEm;
    final inicio = d.grafico.isNotEmpty ? d.grafico.first.t : momento.subtract(const Duration(hours: 2));
    final fim = d.grafico.isNotEmpty ? d.grafico.last.t : momento.add(const Duration(hours: 2));

    Widget sensor(String nome, String? valor, String unidade, MithaIcons icone, {bool atencao = false}) => SensorCard(
          nome: nome,
          valor: valor ?? '--',
          unidade: unidade,
          icone: icone,
          estado: valor == null ? SensorState.semDados : (atencao ? SensorState.atencao : SensorState.normal),
          status: atencao ? 'Não subiu após irrigar' : hora(l?.ts ?? momento),
        );

    final cards = [
      sensor('Umidade do solo', l?.soloPct == null ? null : numero(l!.soloPct), '%', MithaIcons.gota,
          atencao: a.tipo == 'sem_efeito'),
      sensor('Chuva', l?.chovendo == null ? null : (l!.chovendo! ? 'Sim' : 'Não'), '', MithaIcons.chuva),
      sensor('Temperatura do ar', l?.temp == null ? null : numero(l!.temp, casas: 0), '°C', MithaIcons.termometro),
      sensor('Umidade do ar', l?.ur == null ? null : numero(l!.ur, casas: 0), '%', MithaIcons.umidadeAr),
    ];

    return ListView(
      padding: const EdgeInsets.all(MithaSpacing.tela),
      children: [
        AlertItem(
          severidade: AlertSeverity.fromApi(a.severidade),
          titulo: a.titulo,
          descricao: a.descricao,
          horario: quando(a.criadoEm),
          icone: iconeDoAlerta(a.tipo),
          mostrarPonto: false,
        ),
        const SizedBox(height: MithaSpacing.md),
        const Secao('O que aconteceu'),
        Text(_explicacao(d), style: t.bodyMedium!.copyWith(color: c.textoSec)),
        const SizedBox(height: MithaSpacing.lg),
        MithaCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Umidade do solo · ${hora(inicio)}–${hora(fim)}', style: t.bodySmall),
            const SizedBox(height: MithaSpacing.md),
            GraficoSensor(
              pontos: d.grafico,
              inicio: inicio,
              fim: fim,
              irrigacoes: d.decisao == null ? const [] : [d.decisao!.ts],
              larguraFaixaHoras: 0.2,
              unidade: '%',
              corLinha: a.tipo == 'sem_efeito' ? c.erro : null,
              altura: 140,
            ),
          ]),
        ),
        const SizedBox(height: MithaSpacing.lg),
        const Secao('Leituras no momento'),
        for (var linha = 0; linha < 2; linha++) ...[
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: cards[linha * 2]),
              const SizedBox(width: MithaSpacing.md),
              Expanded(child: cards[linha * 2 + 1]),
            ]),
          ),
          const SizedBox(height: MithaSpacing.md),
        ],
        const SizedBox(height: MithaSpacing.sm),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).pop('historico'),
          icon: MithaIcon(MithaIcons.historico, color: c.primaria, size: 20),
          label: const Text('Ver no Histórico'),
        ),
      ],
    );
  }
}
