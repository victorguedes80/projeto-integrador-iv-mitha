import 'package:material_ui/material_ui.dart';

import '../theme/mitha_colors.dart';
import '../theme/mitha_tokens.dart';
import 'mitha_icon.dart';
import 'mitha_tag.dart';

/// Componente Figma: Item/Irrigacao (variante Tipo: Fuzzy | Sem efeito).
class IrrigationItem extends StatelessWidget {
  const IrrigationItem({
    super.key,
    required this.semEfeito,
    required this.horarioEDuracao, // ex.: "06:12 · 1,1 s"
    required this.etiqueta, // ex.: "Fuzzy · 62%"
    required this.motivo,
    this.onTap,
  });

  final bool semEfeito;
  final String horarioEDuracao;
  final String etiqueta;
  final String motivo;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    final (icone, cor, tom) = semEfeito
        ? (MithaIcons.alerta, c.erro, TagTone.erro)
        : (MithaIcons.irrigacao, c.agua, TagTone.agua);
    return MithaCard(
      onTap: onTap,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconBubble(icone, color: cor),
        const SizedBox(width: MithaSpacing.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(horarioEDuracao, style: t.titleMedium)),
              const SizedBox(width: MithaSpacing.sm),
              MithaTag(etiqueta, tone: tom),
            ]),
            const SizedBox(height: MithaSpacing.xs),
            Text(motivo, style: t.bodyMedium!.copyWith(color: c.textoSec)),
          ]),
        ),
      ]),
    );
  }
}

/// Componente Figma: Item/Alerta (variantes Severidade × Lido).
enum AlertSeverity {
  info('info'),
  atencao('atencao'),
  critico('critico');

  const AlertSeverity(this.api);
  final String api;
  static AlertSeverity fromApi(String v) => values.firstWhere((e) => e.api == v, orElse: () => info);
}

/// Ícone de cada tipo de alerta do backend.
MithaIcons iconeDoAlerta(String tipo) => switch (tipo) {
      'sensor_offline' => MithaIcons.wifiOff,
      'concluida' => MithaIcons.ok,
      'sem_estacao' => MithaIcons.alerta,
      _ => MithaIcons.alerta,
    };

class AlertItem extends StatelessWidget {
  const AlertItem({
    super.key,
    required this.severidade,
    required this.titulo,
    required this.descricao,
    required this.horario,
    this.icone,
    this.lido = false,
    this.mostrarPonto = true,
    this.onTap,
  });

  final AlertSeverity severidade;
  final String titulo;
  final String descricao;
  final String horario;
  final MithaIcons? icone;
  final bool lido;
  final bool mostrarPonto;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    final cor = switch (severidade) {
      AlertSeverity.info => c.agua,
      AlertSeverity.atencao => c.alerta,
      AlertSeverity.critico => c.erro,
    };
    final iconePadrao = switch (severidade) {
      AlertSeverity.info => MithaIcons.info,
      AlertSeverity.atencao => MithaIcons.alerta,
      AlertSeverity.critico => MithaIcons.wifiOff,
    };
    final card = MithaCard(
      borderColor: (!lido && severidade == AlertSeverity.critico) ? c.erro : null,
      onTap: onTap,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconBubble(icone ?? iconePadrao, color: cor),
        const SizedBox(width: MithaSpacing.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titulo, style: t.titleMedium!.copyWith(color: lido ? c.textoSec : c.texto)),
            const SizedBox(height: MithaSpacing.xs),
            Text(descricao, style: t.bodyMedium!.copyWith(color: c.textoSec)),
            const SizedBox(height: MithaSpacing.xs),
            Text(horario, style: t.bodySmall),
          ]),
        ),
        if (!lido && mostrarPonto)
          Container(
            width: 8,
            height: 8,
            margin: const EdgeInsets.only(left: MithaSpacing.sm, top: MithaSpacing.xs),
            decoration: BoxDecoration(color: c.primaria, shape: BoxShape.circle),
          ),
      ]),
    );
    return lido ? Opacity(opacity: 0.7, child: card) : card;
  }
}
