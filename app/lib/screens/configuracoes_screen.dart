import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/sessao.dart';
import '../theme/mitha_colors.dart';
import '../theme/mitha_tokens.dart';
import '../util/formatos.dart';
import '../widgets/comuns.dart';
import '../widgets/mitha_icon.dart';

typedef _DadosConfig = ({Dispositivo dispositivo, String fase, Map<String, bool> prefs});

/// Tela Figma: 05_Configurações.
class ConfiguracoesScreen extends StatefulWidget {
  const ConfiguracoesScreen({super.key});

  @override
  State<ConfiguracoesScreen> createState() => _ConfiguracoesScreenState();
}

class _ConfiguracoesScreenState extends State<ConfiguracoesScreen> {
  Future<_DadosConfig>? _futuro;
  Map<String, bool> _prefs = {};
  String? _fase;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _futuro ??= _carregar();
  }

  Future<_DadosConfig> _carregar() async {
    final api = SessaoScope.ler(context).api!;
    final r = await Future.wait<Object?>([api.dispositivo(), api.faseCultura(), api.preferencias()]);
    final dados = (dispositivo: r[0] as Dispositivo, fase: r[1] as String, prefs: r[2] as Map<String, bool>);
    _prefs = Map.of(dados.prefs);
    _fase = dados.fase;
    return dados;
  }

  Future<void> _alternar(String chave, bool valor) async {
    setState(() => _prefs[chave] = valor);
    try {
      final novas = await SessaoScope.ler(context).api!.salvarPreferencias({chave: valor});
      if (mounted) setState(() => _prefs = novas);
    } catch (e) {
      if (!mounted) return;
      setState(() => _prefs[chave] = !valor);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível salvar. Tente de novo.')));
    }
  }

  Future<void> _escolherFase() async {
    final escolhida = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (valor, nome) in fasesCultura)
            ListTile(
              title: Text(nome),
              trailing: valor == _fase
                  ? MithaIcon(MithaIcons.ok, color: MithaColors.of(context).primaria, size: 20)
                  : null,
              onTap: () => Navigator.pop(context, valor),
            ),
        ]),
      ),
    );
    if (escolhida == null || escolhida == _fase || !mounted) return;
    final anterior = _fase;
    setState(() => _fase = escolhida);
    try {
      await SessaoScope.ler(context).api!.salvarFaseCultura(escolhida);
    } catch (_) {
      if (mounted) setState(() => _fase = anterior);
    }
  }

  Future<void> _sair() async {
    final sessao = SessaoScope.ler(context);
    Navigator.of(context).popUntil((r) => r.isFirst);
    await sessao.sair();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Configurações')),
      body: Carregavel<_DadosConfig>(
        future: _futuro,
        aoTentarDeNovo: () => setState(() => _futuro = _carregar()),
        builder: _conteudo,
      ),
    );
  }

  Widget _conteudo(BuildContext context, _DadosConfig d) {
    final c = MithaColors.of(context);
    final disp = d.dispositivo;
    final nomeFase = fasesCultura.firstWhere((f) => f.$1 == _fase, orElse: () => ('', '--')).$2;
    final demo = SessaoScope.of(context).demo;

    return ListView(
      padding: const EdgeInsets.all(MithaSpacing.tela),
      children: [
        const Secao('DISPOSITIVO E CULTURA', pequena: true),
        _Grupo(children: [
          _Linha(
            icone: MithaIcons.info,
            titulo: (disp.id ?? 'ESP32').toUpperCase(),
            descricao: [
              disp.online ? 'Online' : 'Offline',
              if (disp.ultimaLeitura != null) 'última leitura ${haQuanto(disp.ultimaLeitura!)}',
            ].join(' · '),
          ),
          _Linha(
            icone: MithaIcons.gota,
            titulo: 'Fase da cultura',
            descricao: nomeFase,
            final_: MithaIcon(MithaIcons.seta, color: c.textoSec, size: 20),
            onTap: _escolherFase,
          ),
        ]),
        const SizedBox(height: MithaSpacing.md),
        const Secao('NOTIFICAÇÕES', pequena: true),
        _Grupo(children: [
          for (final (chave, titulo, nivel) in preferenciasNotificacao)
            _Linha(
              titulo: titulo,
              descricao: nivel,
              final_: Switch(value: _prefs[chave] ?? false, onChanged: (v) => _alternar(chave, v)),
              onTap: () => _alternar(chave, !(_prefs[chave] ?? false)),
            ),
        ]),
        const SizedBox(height: MithaSpacing.md),
        const Secao('CONTA', pequena: true),
        _Grupo(children: [
          _Linha(titulo: demo ? 'Sair da demonstração' : 'Sair da conta', corTitulo: c.erro, onTap: _sair),
        ]),
        const SizedBox(height: MithaSpacing.lg),
        Text('MITHA · Projeto Integrador IV', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class _Grupo extends StatelessWidget {
  const _Grupo({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    return MithaCard(
      padding: EdgeInsets.zero,
      child: Column(children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Divider(height: 1, color: c.textoSec.withValues(alpha: 0.15)),
          children[i],
        ],
      ]),
    );
  }
}

class _Linha extends StatelessWidget {
  const _Linha({required this.titulo, this.descricao, this.icone, this.final_, this.onTap, this.corTitulo});

  final String titulo;
  final String? descricao;
  final MithaIcons? icone;
  final Widget? final_;
  final VoidCallback? onTap;
  final Color? corTitulo;

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: MithaSpacing.lg, vertical: MithaSpacing.md),
        child: Row(children: [
          if (icone != null) ...[
            MithaIcon(icone!, color: c.textoSec),
            const SizedBox(width: MithaSpacing.md),
          ],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(titulo, style: t.bodyMedium!.copyWith(color: corTitulo ?? c.texto)),
              if (descricao != null) ...[
                const SizedBox(height: MithaSpacing.xs),
                Text(descricao!, style: t.bodySmall),
              ],
            ]),
          ),
          if (final_ != null) final_!,
        ]),
      ),
    );
  }
}
