import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/sessao.dart';
import '../theme/mitha_colors.dart';
import '../theme/mitha_tokens.dart';
import '../util/formatos.dart';
import '../api/mitha_api.dart';
import '../widgets/comuns.dart';
import '../widgets/mitha_icon.dart';
import '../widgets/mitha_tag.dart';
import '../widgets/sensor_card.dart';
import '../widgets/status_card.dart';
import 'configuracoes_screen.dart';

typedef _DadosPainel = ({
  StatusSistema status,
  Leitura? leitura,
  Dispositivo dispositivo,
  PausaIrrigacao pausa,
});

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
    final r = await Future.wait<Object?>([api.status(), api.ultimaLeitura(), api.dispositivo(), api.pausa()]);
    return (
      status: r[0] as StatusSistema,
      leitura: r[1] as Leitura?,
      dispositivo: r[2] as Dispositivo,
      pausa: r[3] as PausaIrrigacao,
    );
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

    // rotulo: estado do valor, exibido antes de "há x min" (nenhum card usa hoje).
    // atencao: destaca o card sem indicar defeito do sensor.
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
      // Só o valor: as faixas seco/úmido dependem do solo de cada vaso.
      sensor('Umidade do solo', l?.soloPct == null ? null : numero(l!.soloPct), '%', MithaIcons.gota,
          anormal: l?.soloAnormal ?? false),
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
        const SizedBox(height: MithaSpacing.md),
        _ControlePausa(pausa: d.pausa, aoMudar: atualizar),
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


/// Pausa remota da irrigação automática: o backend publica o comando para o
/// ESP32 (MQTT retido), que deixa de acionar a bomba até o fim da pausa.
class _ControlePausa extends StatefulWidget {
  const _ControlePausa({required this.pausa, required this.aoMudar});

  final PausaIrrigacao pausa;
  final VoidCallback aoMudar;

  @override
  State<_ControlePausa> createState() => _ControlePausaState();
}

class _ControlePausaState extends State<_ControlePausa> {
  bool _enviando = false;

  Future<void> _pausar() async {
    final fim = DateTime.now().add(duracaoPausaPadrao);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Pausar por ${duracaoPausaPadrao.inHours} h?'),
        content: Text('A bomba não liga sozinha até ${quando(fim).toLowerCase()}. '
            'O fuzzy continua registrando as leituras, e você pode retomar a qualquer momento.'),
        actions: [
          // TextButton: no tema, FilledButton/OutlinedButton ocupam a largura toda.
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Pausar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _executar((api) => api.pausarIrrigacao(), 'Irrigação pausada');
  }

  Future<void> _editarLimite() async {
    final atual = widget.pausa.limiteDiarioMl;
    var entrada = atual?.toString() ?? '';
    String? erro;
    final escolha = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, atualizarDialogo) => AlertDialog(
          title: const Text('Limite diário'),
          content: TextFormField(
            initialValue: entrada,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: 'Volume por dia (mL)', errorText: erro),
            onChanged: (valor) => entrada = valor.trim(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
            TextButton(onPressed: () => Navigator.pop(context, 0), child: const Text('Sem limite')),
            TextButton(
              onPressed: () {
                final ml = int.tryParse(entrada, radix: 10);
                if (ml == null || ml < 1 || ml > 4294967) {
                  atualizarDialogo(() => erro = 'Informe de 1 a 4.294.967 mL.');
                  return;
                }
                Navigator.pop(context, ml);
              },
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    if (escolha == null || !mounted) return;
    await _executar((api) => api.definirLimiteDiario(escolha == 0 ? null : escolha), 'Limite diário atualizado');
  }

  Future<void> _retomar() => _executar((api) => api.retomarIrrigacao(), 'Irrigação automática retomada');

  Future<void> _executar(Future<PausaIrrigacao> Function(MithaApi api) acao, String sucesso) async {
    final api = SessaoScope.ler(context).api!;
    final mensageiro = ScaffoldMessenger.of(context);
    setState(() => _enviando = true);
    try {
      final r = await acao(api);
      mensageiro.showSnackBar(SnackBar(
        content: Text(r.enviado == false
            ? '$sucesso no servidor. O ESP32 recebe o comando quando o servidor reconectar ao broker.'
            : '$sucesso. O ESP32 aplica na próxima mensagem.'),
      ));
      if (mounted) widget.aoMudar();
    } on ApiException catch (e) {
      mensageiro.showSnackBar(SnackBar(content: Text('Não foi possível enviar: $e')));
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    final p = widget.pausa;
    final titulo = p.pausado && p.pausaAte != null
        ? 'Pausada até ${quando(p.pausaAte!).toLowerCase()}'
        : 'Irrigação automática ativa';
    final detalhe = p.pausado
        ? (p.confirmado ? 'O ESP32 confirmou a pausa' : 'Aguardando o ESP32 confirmar')
        : 'A bomba liga sozinha quando o solo precisar de água';

    // Texto em cima e botão largo embaixo: os botões do tema têm largura
    // mínima infinita e não cabem numa Row ao lado do texto.
    return MithaCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          IconBubble(p.pausado ? MithaIcons.relogio : MithaIcons.irrigacao,
              color: p.pausado ? c.alerta : c.primaria),
          const SizedBox(width: MithaSpacing.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(titulo, style: t.titleSmall),
              const SizedBox(height: MithaSpacing.xs),
              Text(detalhe, style: t.bodySmall!.copyWith(color: c.textoSec)),
            ]),
          ),
        ]),
        const SizedBox(height: MithaSpacing.md),
        if (p.pausado)
          FilledButton(
            onPressed: _enviando ? null : _retomar,
            child: Text(_enviando ? 'Enviando...' : 'Retomar irrigação automática'),
          )
        else
          OutlinedButton(
            onPressed: _enviando ? null : _pausar,
            child: Text(_enviando ? 'Enviando...' : 'Pausar irrigação por ${duracaoPausaPadrao.inHours} h'),
          ),
        const Divider(),
        Text('Limite diário', style: t.titleSmall),
        Text(p.limiteDiarioMl == null ? 'Sem limite' : '${p.limiteDiarioMl} mL por dia', style: t.bodyMedium),
        TextButton(onPressed: _enviando ? null : _editarLimite, child: const Text('Alterar limite')),
      ]),
    );
  }
}
