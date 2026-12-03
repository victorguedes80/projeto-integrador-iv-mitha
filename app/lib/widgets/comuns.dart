import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/mitha_api.dart';
import '../state/sessao.dart';
import '../theme/mitha_colors.dart';
import '../theme/mitha_tokens.dart';
import 'mitha_icon.dart';

/// Título de seção ("Sensores agora", "Hoje", "NOTIFICAÇÕES"...).
class Secao extends StatelessWidget {
  const Secao(this.texto, {super.key, this.pequena = false});
  final String texto;
  final bool pequena;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: MithaSpacing.sm, bottom: MithaSpacing.sm),
      child: Text(texto, style: pequena ? t.bodySmall : t.titleMedium),
    );
  }
}

/// Mostra carregando / erro com "Tentar de novo" / conteúdo.
/// Trata sessão vencida (401) mandando de volta ao login.
class Carregavel<T> extends StatelessWidget {
  const Carregavel({super.key, required this.future, required this.builder, required this.aoTentarDeNovo});

  final Future<T>? future;
  final Widget Function(BuildContext, T) builder;
  final VoidCallback aoTentarDeNovo;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<T>(
      future: future,
      builder: (context, snap) {
        if (snap.hasError) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) SessaoScope.ler(context).tratarErro(snap.error!);
          });
          return ErroComRetry(
            mensagem: snap.error is ApiException ? snap.error.toString() : 'Não foi possível carregar.',
            aoTentarDeNovo: aoTentarDeNovo,
          );
        }
        if (!snap.hasData && snap.connectionState != ConnectionState.done) {
          return const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()));
        }
        return builder(context, snap.data as T);
      },
    );
  }
}

class ErroComRetry extends StatelessWidget {
  const ErroComRetry({super.key, required this.mensagem, required this.aoTentarDeNovo});
  final String mensagem;
  final VoidCallback aoTentarDeNovo;

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(MithaSpacing.xl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          MithaIcon(MithaIcons.wifiOff, color: c.textoSec, size: 40),
          const SizedBox(height: MithaSpacing.md),
          Text(mensagem, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: MithaSpacing.lg),
          OutlinedButton(onPressed: aoTentarDeNovo, child: const Text('Tentar de novo')),
        ]),
      ),
    );
  }
}

/// Estado vazio ("Nenhuma irrigação nesta semana", "Tudo certo por aqui").
class Vazio extends StatelessWidget {
  const Vazio({super.key, required this.icone, required this.texto});
  final MithaIcons icone;
  final String texto;

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Column(children: [
        IconBubble(icone, color: c.primaria, size: 64, iconSize: 32),
        const SizedBox(height: MithaSpacing.md),
        Text(texto, style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: c.textoSec)),
      ]),
    );
  }
}

/// Repete uma ação a cada [intervalo] enquanto o widget existir (atualização do Painel).
mixin AtualizacaoPeriodica<W extends StatefulWidget> on State<W> {
  Timer? _timer;

  Duration get intervalo => const Duration(seconds: 30);
  void atualizar();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(intervalo, (_) {
      if (mounted) atualizar();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Faixa "Modo demonstração" no topo das telas.
class FaixaDemo extends StatelessWidget {
  const FaixaDemo({super.key});

  @override
  Widget build(BuildContext context) {
    if (!SessaoScope.of(context).demo) return const SizedBox.shrink();
    final c = MithaColors.of(context);
    return Container(
      width: double.infinity,
      color: MithaColors.tint(c.alerta),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text('Modo demonstração · dados de exemplo',
          textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall!.copyWith(color: c.texto)),
    );
  }
}
