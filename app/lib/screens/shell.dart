import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:material_ui/material_ui.dart';

import '../notificacoes.dart';

import '../state/sessao.dart';
import '../widgets/mitha_icon.dart';
import 'alertas_screen.dart';
import 'detalhe_screen.dart';
import 'historico_screen.dart';
import 'irrigacoes_screen.dart';
import 'painel_screen.dart';

/// Componente Figma: NavBar — Painel · Histórico · Irrigações · Alertas.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _aba = 0;
  int _naoLidos = 0;
  Timer? _timer;
  StreamSubscription<RemoteMessage>? _pushAberto, _pushTocado;

  @override
  void initState() {
    super.initState();
    // Mantém o contador de alertas da aba atualizado mesmo fora da tela Alertas
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _contarAlertas());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _contarAlertas();
      _configurarPush();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pushAberto?.cancel();
    _pushTocado?.cancel();
    super.dispose();
  }

  Future<void> _contarAlertas() async {
    if (!mounted) return;
    try {
      final r = await SessaoScope.ler(context).api!.alertas();
      if (mounted) setState(() => _naoLidos = r.naoLidos);
    } catch (_) {
      // erros aparecem nas próprias telas
    }
  }

  void _irPara(int aba) => setState(() => _aba = aba);

  // ---------------------------------------------------------------- notificações push

  Future<void> _configurarPush() async {
    final sessao = SessaoScope.ler(context);
    if (sessao.demo || !Notificacoes.ativo) return;
    final api = sessao.api!;
    _pushAberto = Notificacoes.recebidasComAppAberto.listen(_avisarComAppAberto);
    _pushTocado = Notificacoes.tocadas.listen(_abrirPelaNotificacao);
    final inicial = await Notificacoes.tocadaAoAbrir();
    if (inicial != null) _abrirPelaNotificacao(inicial);
    try {
      await Notificacoes.registrar(api.registrarFcmToken);
    } catch (_) {
      // sem internet agora: o token é enviado de novo na próxima abertura
    }
  }

  /// Com o app aberto o Android não mostra a notificação: avisamos na própria tela.
  void _avisarComAppAberto(RemoteMessage m) {
    if (!mounted) return;
    _contarAlertas();
    final n = m.notification;
    final texto = n?.title == null ? 'Novo alerta' : '${n!.title}: ${n.body ?? ''}';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(texto),
      duration: const Duration(seconds: 6),
      action: SnackBarAction(label: 'Ver', onPressed: () => _abrirPelaNotificacao(m)),
    ));
  }

  /// Abre a tela indicada pelo servidor: /painel, /irrigacoes, /alertas ou /alertas/<id>.
  void _abrirPelaNotificacao(RemoteMessage m) {
    if (!mounted) return;
    final rota = m.data['rota']?.toString() ?? '/alertas';
    final id = int.tryParse(m.data['alerta_id']?.toString() ?? '');
    if (rota.startsWith('/painel')) {
      _irPara(0);
    } else if (rota.startsWith('/irrigacoes')) {
      _irPara(2);
    } else {
      _irPara(3);
      if (rota.startsWith('/alertas/') && id != null) {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => DetalheScreen(alertaId: id)));
      }
    }
    _contarAlertas();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    NavigationDestination destino(MithaIcons icone, String rotulo, {int contador = 0}) {
      Widget ic(Color cor) {
        final i = MithaIcon(icone, color: cor);
        return contador > 0 ? Badge(label: Text('$contador'), child: i) : i;
      }

      return NavigationDestination(icon: ic(cs.onSurfaceVariant), selectedIcon: ic(cs.primary), label: rotulo);
    }

    return Scaffold(
      body: IndexedStack(index: _aba, children: [
        PainelScreen(aoIrParaAba: _irPara),
        const HistoricoScreen(),
        IrrigacoesScreen(aoIrParaAba: _irPara),
        AlertasScreen(aoIrParaAba: _irPara, aoMudarNaoLidos: (n) => setState(() => _naoLidos = n)),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _aba,
        onDestinationSelected: _irPara,
        destinations: [
          destino(MithaIcons.painel, 'Painel'),
          destino(MithaIcons.historico, 'Histórico'),
          destino(MithaIcons.irrigacao, 'Irrigações'),
          destino(MithaIcons.sino, 'Alertas', contador: _naoLidos),
        ],
      ),
    );
  }
}
