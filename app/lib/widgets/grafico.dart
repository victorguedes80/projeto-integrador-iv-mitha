import 'dart:async';
import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../theme/mitha_colors.dart';
import '../util/formatos.dart';

/// Gráfico de linha com faixas azuis nos eventos de irrigação (Histórico e Detalhe do evento).
///
/// Com [interativo] (Histórico), dá para dar zoom no eixo do tempo com pinça ou com os
/// botões +/−, arrastar para os lados e voltar ao período inteiro. Os rótulos do eixo e a
/// largura das faixas de irrigação se ajustam ao trecho visível.
class GraficoSensor extends StatefulWidget {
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
    this.interativo = false,
    this.aoTravarRolagem,
    this.aoTocarPonto,
    this.selecionado,
    this.carregarTrecho,
  });

  final List<Ponto> pontos;
  final DateTime inicio;
  final DateTime fim;
  final List<DateTime> irrigacoes;
  final double larguraFaixaHoras;
  final String unidade;
  final Color? corLinha;
  final double altura;
  final bool interativo;

  /// Chamado com true quando dois dedos tocam o gráfico (pinça) e com false quando todos saem.
  /// A tela usa isso para travar a rolagem e o "puxar para atualizar" durante o zoom.
  final ValueChanged<bool>? aoTravarRolagem;

  /// Toque num ponto da linha: devolve o instante daquele ponto.
  final ValueChanged<DateTime>? aoTocarPonto;

  /// Instante marcado com uma linha vertical (o último ponto tocado).
  final DateTime? selecionado;

  /// Busca as leituras de um trecho com passo fino (até 1 min). Usado quando o zoom
  /// chega a um ponto em que os dados do período inteiro ficam espaçados demais.
  final Future<List<Ponto>> Function(DateTime inicio, DateTime fim)? carregarTrecho;

  @override
  State<GraficoSensor> createState() => _GraficoSensorState();
}

class _GraficoSensorState extends State<GraficoSensor> {
  static const _reservaEixoY = 40.0;
  final _zoom = TransformationController();
  double _escala = 1;
  double _larguraArea = 1;

  // O eixo X conta horas a partir da meia-noite do dia inicial: assim os rótulos
  // caem em horas redondas (06h, 12h...) e não em 13h27, 19h27...
  DateTime get _origem {
    final l = widget.inicio.toLocal();
    return DateTime(l.year, l.month, l.day);
  }
  double _x(DateTime t) => t.difference(_origem).inSeconds / 3600;
  DateTime _tempo(double x) => _origem.add(Duration(seconds: (x * 3600).round()));

  double get _minX => _x(widget.inicio);
  double get _maxX => max(_x(widget.fim), _minX + 0.01);
  double get _duracao => _maxX - _minX;
  // Menor trecho visível: 30 min (com carregarTrecho, dá para ver cada leitura de 1 min).
  // Sem carregarTrecho, para em 1/48 do período, porque não haveria pontos para mostrar.
  double get _escalaMaxima => widget.carregarTrecho != null
      ? max(1.0, _duracao / 0.5)
      : max(1.0, _duracao / max(1.0, _duracao / 48));

  // ---- pontos finos do trecho ampliado
  List<Ponto>? _detalhe;
  DateTime? _detalheIni, _detalheFim;
  Timer? _esperaDetalhe;
  int _pedido = 0;

  List<Ponto> get _pontos {
    final d = _detalhe;
    if (d == null || d.isEmpty) return widget.pontos;
    return [
      ...widget.pontos.where((p) => p.t.isBefore(_detalheIni!)),
      ...d,
      ...widget.pontos.where((p) => !p.t.isBefore(_detalheFim!)),
    ];
  }

  /// Espaço típico (min) entre os pontos do período inteiro.
  double get _passoBaseMin {
    final p = widget.pontos;
    if (p.length < 2) return 60;
    return p.last.t.difference(p.first.t).inSeconds / 60 / (p.length - 1);
  }

  /// Trecho visível (em horas do eixo X) a partir do controlador.
  (double, double) _visivelX() {
    final m = _zoom.value;
    final s = max(1.0, m.entry(0, 0));
    final ini = (-m.entry(0, 3) / (s * _larguraArea)).clamp(0.0, 1.0).toDouble();
    final x0 = _minX + ini * _duracao;
    return (x0, min(_maxX, x0 + _duracao / s));
  }

  void _agendarDetalhe() {
    if (widget.carregarTrecho == null) return;
    _esperaDetalhe?.cancel();
    _esperaDetalhe = Timer(const Duration(milliseconds: 450), _buscarDetalhe);
  }

  Future<void> _buscarDetalhe() async {
    if (!mounted) return;
    final (x0, x1) = _visivelX();
    final visivelMin = (x1 - x0) * 60;
    // Só vale a pena se o trecho visível teria menos de ~60 pontos com o passo do período.
    if (visivelMin / _passoBaseMin >= 60) return;
    final margem = (x1 - x0) * 0.5;
    final ini = _tempo(max(_minX, x0 - margem));
    final fim = _tempo(min(_maxX, x1 + margem));
    // Já temos esse trecho com detalhe? Então não busca de novo.
    if (_detalhe != null && !ini.isBefore(_detalheIni!) && !fim.isAfter(_detalheFim!)) return;
    final pedido = ++_pedido;
    try {
      final pontos = await widget.carregarTrecho!(ini, fim);
      if (!mounted || pedido != _pedido) return;
      setState(() {
        _detalhe = pontos;
        _detalheIni = ini;
        _detalheFim = fim;
      });
    } catch (_) {
      // Sem conexão: fica com os pontos do período inteiro.
    }
  }

  @override
  void initState() {
    super.initState();
    _zoom.addListener(_aoMudarZoom);
  }

  @override
  void dispose() {
    _esperaDetalhe?.cancel();
    _zoom.removeListener(_aoMudarZoom);
    _zoom.dispose();
    super.dispose();
  }

  void _aoMudarZoom() {
    _agendarDetalhe(); // também ao arrastar: o trecho visível mudou
    final s = _zoom.value.entry(0, 0);
    // Só reconstrói quando a escala muda de verdade (arrastar não muda rótulos).
    if ((s - _escala).abs() / _escala <= 0.02) return;
    // O fl_chart pode mexer no controlador durante o layout; aí o setState vai para depois do quadro.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _escala = _zoom.value.entry(0, 0));
      });
    } else {
      setState(() => _escala = s);
    }
  }

  // Dedos sobre o gráfico: com dois ou mais, a tela para de rolar até todos saírem.
  final _dedos = <int>{};
  bool _travado = false;

  void _dedoDesceu(PointerDownEvent e) {
    _dedos.add(e.pointer);
    if (_dedos.length >= 2 && !_travado) {
      _travado = true;
      widget.aoTravarRolagem?.call(true);
    }
  }

  void _dedoSubiu(PointerEvent e) {
    _dedos.remove(e.pointer);
    if (_dedos.isEmpty && _travado) {
      _travado = false;
      widget.aoTravarRolagem?.call(false);
    }
  }

  void _resetar() {
    _escala = 1; // antes de mexer no controlador, para o listener não pedir outro setState
    _detalhe = null;
    _pedido++;
    _zoom.value = Matrix4.identity();
  }

  /// Zoom pelos botões, mantendo o centro do trecho visível.
  void _zoomPor(double fator) {
    final m = _zoom.value;
    final s = m.entry(0, 0);
    final tx = m.entry(0, 3);
    final w = _larguraArea;
    final s2 = (s * fator).clamp(1.0, _escalaMaxima).toDouble();
    final centro = (w / 2 - tx) / s;
    final tx2 = (w / 2 - centro * s2).clamp(-(s2 - 1) * w, 0.0).toDouble();
    _zoom.value = Matrix4.identity()
      ..setEntry(0, 0, s2)
      ..setEntry(0, 3, tx2);
  }

  /// Intervalo entre rótulos do eixo X para o trecho visível (no máximo ~5 rótulos).
  double _intervaloX(double visivel) {
    const opcoes = [5 / 60, 10 / 60, 0.25, 0.5, 1.0, 2.0, 3.0, 6.0, 12.0, 24.0, 48.0, 24.0 * 7, 24.0 * 15, 24.0 * 30];
    for (final o in opcoes) {
      if (visivel / o <= 5) return o;
    }
    return opcoes.last;
  }

  String _rotuloX(DateTime d, double intervalo) {
    final meiaNoite = d.hour == 0 && d.minute == 0;
    final dia = _duracao <= 24 * 8 ? diaSemana : diaMes;
    if (intervalo >= 24) return dia(d);
    if (meiaNoite && _duracao > 26) return dia(d);
    if (intervalo < 1) return hora(d);
    return '${hora(d).substring(0, 2)}h';
  }

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    final pontos = _pontos;
    if (pontos.isEmpty) {
      return SizedBox(
        height: widget.altura,
        child: Center(child: Text('Sem leituras neste período', style: t.bodyMedium!.copyWith(color: c.textoSec))),
      );
    }
    final valores = pontos.map((p) => p.valor);
    var minY = valores.reduce(min);
    var maxY = valores.reduce(max);
    final folga = max(1.0, (maxY - minY) * 0.15);
    minY = (minY - folga).floorToDouble();
    maxY = (maxY + folga).ceilToDouble();
    final intervaloY = max(0.5, (maxY - minY) / 3);

    final visivel = _duracao / (widget.interativo ? _escala : 1);
    final intervaloX = _intervaloX(visivel);
    // No modo interativo a faixa ocupa ~1/60 do trecho visível, para não virar um bloco ao dar zoom.
    final larguraFaixa = widget.interativo ? max(visivel / 60, 1 / 60) : widget.larguraFaixaHoras;

    final grafico = LayoutBuilder(builder: (context, restricoes) {
      _larguraArea = max(1.0, restricoes.maxWidth - _reservaEixoY);
      return LineChart(
        LineChartData(
          minX: _minX,
          maxX: _maxX,
          minY: minY,
          maxY: maxY,
          clipData: const FlClipData.all(),
          lineBarsData: [
            LineChartBarData(
              spots: [for (final p in pontos) FlSpot(_x(p.t), p.valor)],
              color: widget.corLinha ?? c.primaria,
              barWidth: 2.5,
              isCurved: false,
              dotData: const FlDotData(show: false),
            ),
          ],
          extraLinesData: ExtraLinesData(verticalLines: [
            if (widget.selecionado != null &&
                _x(widget.selecionado!) >= _minX &&
                _x(widget.selecionado!) <= _maxX)
              VerticalLine(
                x: _x(widget.selecionado!),
                color: c.texto.withValues(alpha: 0.6),
                strokeWidth: 1.5,
                dashArray: [5, 4],
              ),
          ]),
          rangeAnnotations: RangeAnnotations(verticalRangeAnnotations: [
            for (final i in widget.irrigacoes)
              if (_x(i) >= _minX && _x(i) <= _maxX)
                VerticalRangeAnnotation(
                  x1: _x(i),
                  x2: min(_maxX, _x(i) + larguraFaixa),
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
                reservedSize: _reservaEixoY,
                interval: intervaloY,
                getTitlesWidget: (v, meta) => Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text('${numero(v, casas: 0)}${widget.unidade}', style: t.bodySmall, textAlign: TextAlign.right),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 24,
                interval: intervaloX,
                getTitlesWidget: (v, meta) {
                  final foraDoPasso = (v / intervaloX - (v / intervaloX).round()).abs() > 1e-6;
                  if ((v == meta.max || v == meta.min) && foraDoPasso) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(_rotuloX(_tempo(v), intervaloX), style: t.bodySmall),
                  );
                },
              ),
            ),
          ),
          lineTouchData: LineTouchData(
            touchCallback: (evento, resposta) {
              if (evento is! FlTapUpEvent || widget.aoTocarPonto == null) return;
              final spots = resposta?.lineBarSpots;
              if (spots == null || spots.isEmpty) return;
              widget.aoTocarPonto!(_tempo(spots.first.x));
            },
            touchTooltipData: LineTouchTooltipData(
              fitInsideHorizontally: true,
              getTooltipItems: (spots) => [
                for (final s in spots)
                  LineTooltipItem(
                    '${numero(s.y)}${widget.unidade}\n${quando(_tempo(s.x))}',
                    t.bodySmall!.copyWith(color: Colors.white),
                  ),
              ],
            ),
          ),
        ),
        transformationConfig: widget.interativo
            ? FlTransformationConfig(
                scaleAxis: FlScaleAxis.horizontal,
                minScale: 1,
                maxScale: _escalaMaxima,
                panEnabled: true,
                scaleEnabled: true,
                transformationController: _zoom,
              )
            : const FlTransformationConfig(),
      );
    });

    if (!widget.interativo) return SizedBox(height: widget.altura, child: grafico);

    final ampliado = _escala > 1.01;
    Widget botao(IconData icone, String dica, VoidCallback? acao) => IconButton(
          icon: Icon(icone, size: 22),
          tooltip: dica,
          color: c.texto,
          visualDensity: VisualDensity.compact,
          onPressed: acao,
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: Text(
            ampliado
                ? 'Toque para ver as leituras · arraste para os lados'
                : 'Toque para ver as leituras · pinça para ampliar',
            style: t.bodySmall!.copyWith(color: c.textoSec),
          ),
        ),
        botao(Icons.zoom_out, 'Diminuir zoom', ampliado ? () => _zoomPor(1 / 3) : null),
        botao(Icons.zoom_in, 'Aumentar zoom', _escala < _escalaMaxima - 0.01 ? () => _zoomPor(3) : null),
        botao(Icons.fit_screen, 'Ver o período inteiro', ampliado ? () => setState(_resetar) : null),
      ]),
      Listener(
        onPointerDown: _dedoDesceu,
        onPointerUp: _dedoSubiu,
        onPointerCancel: _dedoSubiu,
        child: SizedBox(height: widget.altura, child: grafico),
      ),
    ]);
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
