import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../theme/mitha_colors.dart';
import '../util/formatos.dart';

/// Gráfico de linha com faixas azuis nos eventos de irrigação (Histórico e Detalhe do evento).
class GraficoSensor extends StatelessWidget {
  const GraficoSensor({
    super.key,
    required this.pontos,
    required this.inicio,
    required this.fim,
    this.irrigacoes = const [],
    this.larguraFaixaHoras = 1,
    this.unidade = '',
    this.corLinha,
    this.altura = 200,
  });

  final List<Ponto> pontos;
  final DateTime inicio;
  final DateTime fim;
  final List<DateTime> irrigacoes;
  final double larguraFaixaHoras;
  final String unidade;
  final Color? corLinha;
  final double altura;

  double _x(DateTime t) => t.difference(inicio).inSeconds / 3600;

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    if (pontos.isEmpty) {
      return SizedBox(
        height: altura,
        child: Center(child: Text('Sem leituras neste período', style: t.bodyMedium!.copyWith(color: c.textoSec))),
      );
    }
    final valores = pontos.map((p) => p.valor);
    var minY = valores.reduce(min);
    var maxY = valores.reduce(max);
    final folga = max(1.0, (maxY - minY) * 0.15);
    minY = (minY - folga).floorToDouble();
    maxY = (maxY + folga).ceilToDouble();
    final maxX = max(_x(fim), 0.01);
    final intervaloY = max(0.5, (maxY - minY) / 3);

    // Rótulos do eixo X conforme a duração do período
    final horas = maxX;
    final (double intervaloX, String Function(DateTime) rotulo) = horas <= 26
        ? (6.0, (DateTime d) => '${hora(d).substring(0, 2)}h')
        : horas <= 24 * 8
            ? (24.0, diaSemana)
            : (24.0 * 30, diaMes);

    return SizedBox(
      height: altura,
      child: LineChart(
        LineChartData(
          minX: 0,
          maxX: maxX,
          minY: minY,
          maxY: maxY,
          clipData: const FlClipData.all(),
          lineBarsData: [
            LineChartBarData(
              spots: [for (final p in pontos) FlSpot(_x(p.t), p.valor)],
              color: corLinha ?? c.primaria,
              barWidth: 2.5,
              isCurved: false,
              dotData: const FlDotData(show: false),
            ),
          ],
          rangeAnnotations: RangeAnnotations(verticalRangeAnnotations: [
            for (final i in irrigacoes)
              if (_x(i) >= 0 && _x(i) <= maxX)
                VerticalRangeAnnotation(
                  x1: _x(i),
                  x2: min(maxX, _x(i) + larguraFaixaHoras),
                  color: c.agua.withValues(alpha: 0.25),
                ),
          ]),
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            horizontalInterval: intervaloY,
            getDrawingHorizontalLine: (_) => FlLine(color: c.textoSec.withValues(alpha: 0.2), strokeWidth: 1),
          ),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 40,
                interval: intervaloY,
                getTitlesWidget: (v, meta) => Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text('${numero(v, casas: 0)}$unidade', style: t.bodySmall, textAlign: TextAlign.right),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 24,
                interval: intervaloX,
                getTitlesWidget: (v, meta) {
                  if (v == meta.max && v % intervaloX != 0) return const SizedBox.shrink();
                  final d = inicio.add(Duration(minutes: (v * 60).round()));
                  return Padding(padding: const EdgeInsets.only(top: 6), child: Text(rotulo(d), style: t.bodySmall));
                },
              ),
            ),
          ),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipItems: (spots) => [
                for (final s in spots)
                  LineTooltipItem(
                    '${numero(s.y)}$unidade\n${quando(inicio.add(Duration(minutes: (s.x * 60).round())))}',
                    t.bodySmall!.copyWith(color: Colors.white),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Legenda "— Umidade do solo   ▮ Irrigação".
class LegendaGrafico extends StatelessWidget {
  const LegendaGrafico({super.key, required this.serie, this.mostrarIrrigacao = true});
  final String serie;
  final bool mostrarIrrigacao;

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme.bodySmall;
    return Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 16, height: 3, color: c.primaria),
        const SizedBox(width: 6),
        Text(serie, style: t),
      ]),
      if (mostrarIrrigacao)
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 12, height: 12, color: c.agua.withValues(alpha: 0.3)),
          const SizedBox(width: 6),
          Text('Irrigação', style: t),
        ]),
    ]);
  }
}
