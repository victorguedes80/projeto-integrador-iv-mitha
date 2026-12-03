import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/sessao.dart';
import '../widgets/mitha_icon.dart';
import 'alertas_screen.dart';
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

  @override
  void initState() {
    super.initState();
    // Mantém o contador de alertas da aba atualizado mesmo fora da tela Alertas
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _contarAlertas());
    WidgetsBinding.instance.addPostFrameCallback((_) => _contarAlertas());
  }

  @override
  void dispose() {
    _timer?.cancel();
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
