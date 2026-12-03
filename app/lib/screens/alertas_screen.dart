import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/sessao.dart';
import '../theme/mitha_colors.dart';
import '../theme/mitha_tokens.dart';
import '../util/formatos.dart';
import '../widgets/comuns.dart';
import '../widgets/event_items.dart';
import '../widgets/mitha_icon.dart';
import 'detalhe_screen.dart';

/// Tela Figma: 04_Alertas.
/// Tocar num alerta o marca como lido; alertas críticos ou ligados a uma irrigação abrem o Detalhe.
class AlertasScreen extends StatefulWidget {
  const AlertasScreen({super.key, required this.aoMudarNaoLidos, required this.aoIrParaAba});
  final ValueChanged<int> aoMudarNaoLidos;
  final ValueChanged<int> aoIrParaAba;

  @override
  State<AlertasScreen> createState() => _AlertasScreenState();
}

class _AlertasScreenState extends State<AlertasScreen> with AtualizacaoPeriodica<AlertasScreen> {
  List<Alerta>? _itens;
  Object? _erro;

  @override
  Duration get intervalo => const Duration(minutes: 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_itens == null && _erro == null) atualizar();
  }

  @override
  Future<void> atualizar() async {
    try {
      final r = await SessaoScope.ler(context).api!.alertas();
      if (!mounted) return;
      setState(() {
        _itens = r.itens;
        _erro = null;
      });
      widget.aoMudarNaoLidos(r.naoLidos);
    } catch (e) {
      if (!mounted) return;
      SessaoScope.ler(context).tratarErro(e);
      setState(() => _erro = e);
    }
  }

  int get _naoLidos => _itens?.where((a) => !a.lido).length ?? 0;

  Future<void> _marcarTodos() async {
    setState(() => _itens = [for (final a in _itens ?? <Alerta>[]) a.copiaLido()]);
    widget.aoMudarNaoLidos(0);
    try {
      await SessaoScope.ler(context).api!.marcarTodosLidos();
    } catch (e) {
      atualizar();
    }
  }

  Future<void> _tocar(Alerta a) async {
    if (!a.lido) {
      setState(() => _itens = [for (final x in _itens!) x.id == a.id ? x.copiaLido() : x]);
      widget.aoMudarNaoLidos(_naoLidos);
      SessaoScope.ler(context).api!.marcarLido(a.id).catchError((_) {});
    }
    if (a.severidade == 'critico' || a.decisaoId != null) {
      final destino = await Navigator.of(context)
          .push<String>(MaterialPageRoute(builder: (_) => DetalheScreen(alertaId: a.id)));
      if (destino == 'historico') widget.aoIrParaAba(1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    final itens = _itens;
    Widget corpo;
    if (itens == null && _erro != null) {
      corpo = ErroComRetry(mensagem: _erro.toString(), aoTentarDeNovo: atualizar);
    } else if (itens == null) {
      corpo = const Center(child: CircularProgressIndicator());
    } else {
      corpo = ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(MithaSpacing.tela),
        children: [
          Row(children: [
            Expanded(
              child: Text(
                _naoLidos == 0 ? 'Nenhum alerta não lido' : '$_naoLidos não ${_naoLidos == 1 ? 'lido' : 'lidos'}',
                style: t.bodyMedium!.copyWith(color: c.textoSec),
              ),
            ),
            if (_naoLidos > 0)
              TextButton(
                onPressed: _marcarTodos,
                child: Text('Marcar todos como lidos',
                    style: t.bodyMedium!.copyWith(color: c.primaria, decoration: TextDecoration.underline)),
              ),
          ]),
          const SizedBox(height: MithaSpacing.sm),
          if (itens.isEmpty) const Vazio(icone: MithaIcons.ok, texto: 'Tudo certo por aqui'),
          for (final a in itens) ...[
            AlertItem(
              severidade: AlertSeverity.fromApi(a.severidade),
              titulo: a.titulo,
              descricao: a.descricao,
              horario: quando(a.criadoEm),
              icone: iconeDoAlerta(a.tipo),
              lido: a.lido,
              onTap: () => _tocar(a),
            ),
            const SizedBox(height: MithaSpacing.sm),
          ],
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Alertas')),
      body: Column(children: [
        const FaixaDemo(),
        Expanded(child: RefreshIndicator(onRefresh: atualizar, child: corpo)),
      ]),
    );
  }
}
