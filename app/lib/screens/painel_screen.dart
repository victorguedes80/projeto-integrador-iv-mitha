import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/sessao.dart';
import '../theme/mitha_colors.dart';
import '../theme/mitha_tokens.dart';
import '../util/formatos.dart';
import '../widgets/comuns.dart';
import '../widgets/mitha_icon.dart';
import '../widgets/mitha_tag.dart';
import '../widgets/sensor_card.dart';
import '../widgets/status_card.dart';
import 'configuracoes_screen.dart';

typedef _DadosPainel = ({StatusSistema status, Leitura? leitura, Dispositivo dispositivo});

/// Tela Figma: 01_Painel (estados: em espera, irrigando, sem dados do clima, offline).
/// Atualiza sozinha a cada 30 s (o ESP32 publica uma leitura por minuto).
class PainelScreen extends StatefulWidget {
  const PainelScreen({super.key, required this.aoIrParaAba});
  final ValueChanged<int> aoIrParaAba;

  @override
  State<PainelScreen> createState() => _PainelScreenState();
}

class _PainelScreenState extends State<PainelScreen> with AtualizacaoPeriodica<PainelScreen> {
  Future<_DadosPainel>? _futuro;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _futuro ??= _carregar();
  }

  Future<_DadosPainel> _carregar() async {
    final api = SessaoScope.ler(context).api!;
    final r = await Future.wait<Object?>([api.status(), api.ultimaLeitura(), api.dispositivo()]);
    return (status: r[0] as StatusSistema, leitura: r[1] as Leitura?, dispositivo: r[2] as Dispositivo);
  }

  @override
  void atualizar() => setState(() => _futuro = _carregar());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('MITHA'),
        actions: [
          IconButton(
            tooltip: 'Configurações',
            icon: const MithaIcon(MithaIcons.engrenagem),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => const ConfiguracoesScreen())),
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
            child: Carregavel<_DadosPainel>(
              future: _futuro,
              aoTentarDeNovo: atualizar,
              builder: (context, d) => _conteudo(context, d),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _conteudo(BuildContext context, _DadosPainel d) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    final offline = d.status.estado == 'offline' || !d.dispositivo.online;
    final l = d.leitura;

    String quandoLeu() {
      if (l == null) return 'Aguardando leitura';
      final s = haQuanto(l.ts);
      return s[0].toUpperCase() + s.substring(1);
    }

    // rotulo: estado do valor (ex.: "Úmido"), exibido antes de "há x min".
    // atencao: destaca o card sem indicar defeito do sensor (ex.: solo encharcado).
    SensorCard sensor(String nome, String? valor, String unidade, MithaIcons icone,
            {bool anormal = false, String? rotulo, bool atencao = false}) =>
        SensorCard(
          nome: nome,
          valor: valor ?? '--',
          unidade: unidade,
          icone: icone,
          estado: offline || valor == null
              ? SensorState.semDados
              : anormal || atencao
                  ? SensorState.atencao
                  : SensorState.normal,
          status: anormal
              ? 'Fora do esperado'
              : rotulo != null && l != null
                  ? '$rotulo · ${haQuanto(l.ts)}'
                  : quandoLeu(),
          onTap: () => widget.aoIrParaAba(1),
        );

    final chovendo = l?.chovendo;
    final cards = [
      sensor('Umidade do solo', l?.soloPct == null ? null : numero(l!.soloPct), '%', MithaIcons.gota,
          anormal: l?.soloAnormal ?? false, rotulo: l?.estadoSolo, atencao: l?.soloEncharcado ?? false),
      sensor('Chuva', chovendo == null ? null : (chovendo ? 'Sim' : 'Não'), '', MithaIcons.chuva),
      sensor('Temperatura do ar', l?.temp == null ? null : numero(l!.temp, casas: 0), '°C', MithaIcons.termometro),
      sensor('Umidade do ar', l?.ur == null ? null : numero(l!.ur, casas: 0), '%', MithaIcons.umidadeAr),
    ];

    final ultima = d.dispositivo.ultimaLeitura;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(MithaSpacing.tela),
      children: [
        StatusCard(
          estado: SystemState.fromApi(d.status.estado),
          titulo: d.status.titulo,
          descricao: d.status.descricao,
          onTap: () => widget.aoIrParaAba(2),
        ),
        const SizedBox(height: MithaSpacing.sm),
        const Secao('Sensores agora'),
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
        const SizedBox(height: MithaSpacing.xs),
        Row(children: [
          ConnectionBadge(online: !offline),
          const SizedBox(width: MithaSpacing.sm),
          Flexible(
            child: Text(ultima == null ? '· sem leituras ainda' : '· última leitura ${haQuanto(ultima)}',
                style: t.bodySmall!.copyWith(color: c.textoSec)),
          ),
        ]),
      ],
    );
  }
}
