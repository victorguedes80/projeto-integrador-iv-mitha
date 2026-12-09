import 'package:flutter_test/flutter_test.dart';
import 'package:mitha/api/demo_api.dart';
import 'package:mitha/api/models.dart';
import 'package:mitha/util/formatos.dart';
import 'package:mitha/widgets/status_card.dart';

void main() {
  group('formatos', () {
    test('numero usa vírgula e remove ,0', () {
      expect(numero(21.4), '21,4');
      expect(numero(32.0), '32');
      expect(numero(2.16, casas: 2), '2,16');
      expect(numero(null), '--');
    });

    test('segundos e classe do DPV', () {
      expect(segundos(1110), '1,1 s');
      expect(classeDpv(0.5), 'baixo');
      expect(classeDpv(1.1), 'médio');
      expect(classeDpv(2.16), 'alto');
    });

    test('rotuloDia', () {
      final agora = DateTime(2026, 11, 30, 12);
      expect(rotuloDia(DateTime(2026, 11, 30, 6), agora: agora), 'Hoje');
      expect(rotuloDia(DateTime(2026, 11, 29, 6), agora: agora), 'Ontem');
      expect(rotuloDia(DateTime(2026, 11, 27, 6), agora: agora), '27/11');
    });
  });

  group('modelos (JSON do backend)', () {
    test('status', () {
      final s = StatusSistema.fromJson({'estado': 'sem_dados_clima', 'titulo': 'Sem dados do clima', 'descricao': 'x'});
      expect(s.estado, 'sem_dados_clima');
    });

    test('leitura e leitura anormal', () {
      final l = Leitura.fromJson({'ts': '2026-11-30T03:00:00+00:00', 'solo_pct': 0, 'solo_adc': 4095, 'chuva_pct': 45, 'temp': 30, 'ur': 56});
      expect(l.soloAnormal, isTrue);
      expect(l.chovendo, isTrue);
      expect(l.ts.isUtc, isTrue);
    });

    test('umidade do solo de 0% a 100% não é defeito do sensor', () {
      Leitura com(double pct) => Leitura.fromJson({'ts': '2026-12-03T15:00:00+00:00', 'solo_pct': pct, 'solo_adc': 2000});
      // 0% é solo muito seco e acima de 50% é solo encharcado, não defeito do sensor
      expect(com(0).soloAnormal, isFalse);
      expect(com(70).soloAnormal, isFalse);
      expect(com(101).soloAnormal, isTrue);
    });

    test('irrigação manual na lista de irrigações', () {
      final i = Irrigacao.fromJson({'id': 7, 'ts': '2026-12-09T16:00:00+00:00', 'acao': 'manual', 'tipo': 'manual',
          'rotulo': 'Manual', 'dose_ml': 10, 'duracao_ms': 1000, 'sem_efeito': null});
      expect(i.manual, isTrue);
      expect(i.semEfeito, isFalse);
      final p = PedidoIrrigacao.fromJson({'enviado': true, 'dose_ml': 10});
      expect(p.enviado, isTrue);
      expect(p.doseMl, 10);
    });

    test('historico', () {
      final h = Historico.fromJson({
        'inicio': '2026-11-23T03:00:00+00:00',
        'fim': '2026-11-30T03:00:00+00:00',
        'pontos': [
          {'t': '2026-11-23T04:00:00+00:00', 'valor': 21.5},
          {'t': '2026-11-23T05:00:00+00:00', 'valor': null},
        ],
        'resumo': {'minimo': 20.1, 'media': 22.3, 'maximo': 25.0},
        'irrigacoes': [{'t': '2026-11-24T09:12:00+00:00', 'dose_ml': 20.3}],
      });
      expect(h.pontos.length, 1);
      expect(h.irrigacoes.length, 1);
      expect(h.maximo, 25.0);
    });

    test('irrigacoes', () {
      final l = ListaIrrigacoes.fromJson({
        'resumo': {'quantidade': 2, 'total_ml': 52.6},
        'itens': [
          {'id': 1, 'ts': '2026-11-30T09:12:00+00:00', 'tipo': 'fuzzy', 'rotulo': 'Fuzzy', 'sem_efeito': false,
           'intensidade': 0.62, 'dose_ml': 20.3, 'duracao_ms': 1110, 'solo_projetado': 20.9, 'dpv_kpa': 2.16},
          {'id': 2, 'ts': '2026-11-29T21:30:00+00:00', 'tipo': 'sem_efeito', 'rotulo': 'Sem efeito', 'sem_efeito': true},
        ],
      });
      expect(l.quantidade, 2);
      expect(l.itens.last.semEfeito, isTrue);
      expect(l.itens.first.duracaoMs, 1110);
    });

    test('alertas e detalhe', () {
      final a = ListaAlertas.fromJson({
        'nao_lidos': 1,
        'itens': [
          {'id': 7, 'tipo': 'sem_efeito', 'severidade': 'critico', 'titulo': 'Irrigação sem efeito',
           'descricao': 'x', 'criado_em': '2026-11-30T09:30:00+00:00', 'lido': false, 'decisao_id': 3},
        ],
      });
      expect(a.itens.single.decisaoId, 3);
      expect(a.itens.single.copiaLido().lido, isTrue);

      final d = DetalheAlerta.fromJson({
        'alerta': {'id': 7, 'tipo': 'sem_efeito', 'severidade': 'critico', 'titulo': 't', 'descricao': 'd',
                   'criado_em': '2026-11-30T09:30:00+00:00', 'lido': true, 'decisao_id': 3},
        'decisao': {'ts': '2026-11-30T09:12:00+00:00', 'classe': 'alta', 'dose_ml': 20.3, 'duracao_ms': 1110},
        'leituras_no_momento': {'ts': '2026-11-30T09:12:00+00:00', 'solo_pct': 22.0},
        'grafico': [{'t': '2026-11-30T09:00:00+00:00', 'valor': 22.1}],
      });
      expect(d.decisao!.duracaoMs, 1110);
      expect(d.leitura!.soloPct, 22.0);
      expect(d.grafico.length, 1);
    });
  });

  test('pausa remota', () {
    final p = PausaIrrigacao.fromJson(
        {'pausado': true, 'pausa_ate': '2026-12-05T01:20:00+00:00', 'confirmado': false, 'enviado': true});
    expect(p.pausado, isTrue);
    expect(p.pausaAte, DateTime.utc(2026, 12, 5, 1, 20));
    expect(p.confirmado, isFalse);
    expect(p.enviado, isTrue);
    final ativa = PausaIrrigacao.fromJson({'pausado': false, 'pausa_ate': null, 'confirmado': true});
    expect(ativa.pausaAte, isNull);
    expect(ativa.limiteDiarioMl, 60); // backend anterior
    expect(PausaIrrigacao.fromJson({'limite_diario_ml': null}).limiteDiarioMl, isNull);
    expect(PausaIrrigacao.fromJson({'limite_diario_ml': 25}).limiteDiarioMl, 25);
    expect(ativa.enviado, isNull);
    expect(SystemState.fromApi('pausado'), SystemState.pausado);
    expect(SystemState.fromApi('chuva'), SystemState.chuva);
  });

  test('modo demonstração pausa e retoma', () async {
    final api = DemoMithaApi();
    expect((await api.pausa()).pausado, isFalse);
    expect((await api.definirLimiteDiario(25)).limiteDiarioMl, 25);
    final p = await api.pausarIrrigacao();
    expect(p.pausado, isTrue);
    expect(p.limiteDiarioMl, 25);
    expect((await api.definirLimiteDiario(null)).pausado, isTrue);
    expect((await api.pausa()).limiteDiarioMl, isNull);
    expect(p.pausaAte!.difference(DateTime.now()).inMinutes, closeTo(600, 1));
    expect((await api.status()).estado, 'pausado');
    expect((await api.retomarIrrigacao()).pausado, isFalse);
    expect((await api.status()).estado, 'em_espera');
  });

  test('modo demonstração responde todas as telas', () async {
    final api = DemoMithaApi();
    expect((await api.status()).estado, 'em_espera');
    expect((await api.historico(sensor: 'umidade_solo', periodo: 'dia')).pontos, isNotEmpty);
    expect((await api.irrigacoes()).itens, isNotEmpty);
    final alertas = await api.alertas();
    expect(alertas.naoLidos, 2);
    await api.marcarTodosLidos();
    expect((await api.alertas()).naoLidos, 0);
    expect((await api.detalheAlerta(4)).decisao, isNotNull);
  });
}
