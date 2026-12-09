import json
from datetime import datetime, timedelta, timezone

from app import regras

AGORA = datetime(2026, 11, 29, 15, 0, tzinfo=timezone.utc)
TS = int(AGORA.timestamp())


def test_dispositivo_do_topico():
    assert regras.dispositivo_do_topico("irrigacao/esp32-01/dados") == "esp32-01"
    assert regras.dispositivo_do_topico("irrigacao") is None


def test_interpretar_dados_exemplo_do_readme():
    msg = {
        "solo": {"ts": TS, "adc": 2112, "do": 1, "pct": 79.5},
        "chuva": {"ts": TS, "adc": 4095, "do": 1, "pct": 0},
        "estacao": {"ts": TS - 700, "ts_consulta": TS - 2, "temp": 30, "ur": 56},
    }
    r = regras.interpretar_dados(msg, "esp32-01")
    assert r["ts"] == AGORA and r["solo_pct"] == 79.5 and r["temp"] == 30.0 and r["ur"] == 56.0
    assert r["ts_reconstruido"] is False


def test_interpretar_dados_estacao_nula_e_relogio_invalido():
    r = regras.interpretar_dados({"solo": {"ts": TS, "pct": 20}, "chuva": {}, "estacao": None}, "e")
    assert r["temp"] is None and r["estacao_ts"] is None
    assert regras.interpretar_dados({"solo": {"ts": 5, "pct": 20}}, "e") is None


def test_interpretar_decisao():
    msg = {"ts": TS, "acao": "acionar", "classe": "alta", "intensidade": 0.62, "dose_ml": 20.3,
           "duracao_ms": 1110, "acionou": True, "dpv_kpa": 2.16}
    d = regras.interpretar_decisao(msg, "esp32-01")
    assert d["acao"] == "acionar" and d["acionou"] is True and d["classe"] == "alta"
    assert regras.interpretar_decisao({"ts": TS, "acao": "outra"}, "e") is None


def test_leitura_anormal():
    assert regras.leitura_anormal({"solo_adc": 4095, "solo_pct": 0}) is not None
    assert regras.leitura_anormal({"solo_adc": 2100, "solo_pct": 0}) is None  # solo muito seco é válido
    assert regras.leitura_anormal({"solo_adc": 1056, "solo_pct": 50}) is None  # saturação é válida
    assert regras.leitura_anormal({"solo_adc": 2100, "solo_pct": 338}).startswith("Umidade do solo em 338%")
    assert regras.leitura_anormal({"solo_adc": 2100, "solo_pct": 24}) is None


def test_rotulo_e_dose():
    d = {"classe": "muito_alta", "intensidade": 1.0, "dose_ml": 32.76, "duracao_ms": 1787}
    assert regras.rotulo_fuzzy(d) == "Fuzzy muito alta"
    assert regras.formatar_dose(d) == "1,8 s · 33 mL"


def _leitura(min_atras):
    return {"recebido_em": AGORA - timedelta(minutes=min_atras)}


def test_status_offline():
    s = regras.calcular_status(_leitura(5), None, AGORA)
    assert s["estado"] == "offline" and "5 min" in s["descricao"]
    assert regras.calcular_status(None, None, AGORA)["estado"] == "offline"


def test_status_aguardando_historico():
    s = regras.calcular_status(_leitura(1), None, AGORA)
    assert s["estado"] == "em_espera" and "histórico" in s["descricao"]


def test_status_sem_estacao():
    d = {"acao": "sem_estacao", "ts": AGORA - timedelta(minutes=2)}
    assert regras.calcular_status(_leitura(1), d, AGORA)["estado"] == "sem_dados_clima"


def test_status_irrigando_e_espera():
    d = {"acao": "acionar", "acionou": True, "ts": AGORA - timedelta(minutes=3), "classe": "alta",
         "intensidade": 0.62, "dose_ml": 20.3, "duracao_ms": 1110}
    s = regras.calcular_status(_leitura(1), d, AGORA)
    assert s["estado"] == "irrigando" and "Fuzzy alta" in s["descricao"] and "%" not in s["descricao"] and "11:57" in s["descricao"]
    d2 = {"acao": "nao_acionar", "acionou": False, "ts": AGORA - timedelta(minutes=4)}
    s2 = regras.calcular_status(_leitura(1), d2, AGORA)
    assert s2["estado"] == "em_espera" and "6 min" in s2["descricao"]


def _leitura_fuzzy(pct=40.0):
    return {"dispositivo": "esp32-01", "ts": AGORA, "solo_pct": pct, "temp": 31.0, "ur": 55.0}


def test_decisao_embutida_irrigacao_iniciada():
    msg = {"fuzzy": {"umidade_projetada_pct": 39.5, "dpv_kpa": 2.04, "centroide": 0.61, "intensidade": 0.42,
                     "irrigacao": {"estado": "iniciada", "duracao_ms": 750, "volume_estimado_ml": 13.75}}}
    d = regras.decisao_da_leitura(msg, _leitura_fuzzy())
    assert d["acao"] == "acionar" and d["acionou"] is True
    assert d["dose_ml"] == 13.75 and d["duracao_ms"] == 750 and d["ts"] == AGORA
    assert abs(d["tendencia_pct_min"] - (-0.5)) < 1e-9 and d["temp"] == 31.0


def test_decisao_com_dose_solicitada_preserva_pulso_zero():
    for estado in ("bloqueio_diario", "espera_inicial", "espera_pos_pulso", "ignorada", "falha_timer", "pausada", "chuva"):
        msg = {"fuzzy": {"dose_solicitada_ml": 10.43, "intensidade": 0.497,
                         "irrigacao": {"estado": estado, "duracao_ms": 0, "volume_estimado_ml": 0}}}
        d = regras.decisao_da_leitura(msg, _leitura_fuzzy())
        assert d["acionou"] is False
        assert d["dose_ml"] == 0 and d["duracao_ms"] == 0


def test_decisao_embutida_sem_pulso_sem_estacao_e_ausente():
    sem_pulso = {"fuzzy": {"umidade_projetada_pct": 70, "dpv_kpa": 0.5, "intensidade": 0,
                           "irrigacao": {"estado": "sem_pulso", "duracao_ms": 0, "volume_estimado_ml": 0}}}
    d = regras.decisao_da_leitura(sem_pulso, _leitura_fuzzy(70))
    assert d["acao"] == "nao_acionar" and d["acionou"] is False and d["dose_ml"] == 0
    sem_est = {"fuzzy": {"umidade_projetada_pct": 30, "dpv_kpa": None, "intensidade": None,
                         "irrigacao": {"estado": "sem_estacao"}}}
    assert regras.decisao_da_leitura(sem_est, _leitura_fuzzy())["acao"] == "sem_estacao"
    assert regras.decisao_da_leitura({"fuzzy": None}, _leitura_fuzzy()) is None
    assert regras.decisao_da_leitura({}, _leitura_fuzzy()) is None


# ---------------------------------------------------------------- pausa remota e chuva

def _leitura_ctrl(**extra):
    base = {"recebido_em": AGORA - timedelta(seconds=30), "pausa_ate": None, "bloqueio_chuva": False}
    return {**base, **extra}


def test_interpretar_dados_com_controle():
    msg = {"solo": {"ts": TS, "pct": 22}, "controle": {"pausa_ate": TS + 3600, "bloqueio_chuva": True}}
    r = regras.interpretar_dados(msg, "esp32-01")
    assert r["pausa_ate"] == AGORA + timedelta(hours=1)
    assert r["bloqueio_chuva"] is True
    sem_pausa = regras.interpretar_dados({"solo": {"ts": TS}, "controle": {"pausa_ate": 0, "bloqueio_chuva": False}},
                                         "esp32-01")
    assert sem_pausa["pausa_ate"] is None and sem_pausa["bloqueio_chuva"] is False
    antigo = regras.interpretar_dados({"solo": {"ts": TS}}, "esp32-01")  # firmware sem "controle"
    assert antigo["pausa_ate"] is None and antigo["bloqueio_chuva"] is None


def test_comando_controle():
    comando = regras.comando_controle(AGORA + timedelta(hours=10), AGORA, 25)
    assert json.loads(comando) == {"pausa_ate": TS + 36000, "limite_diario_ml": 25}
    assert json.loads(regras.comando_controle(None, AGORA, None)) == {"pausa_ate": 0, "limite_diario_ml": None}
    assert json.loads(regras.comando_controle(AGORA - timedelta(minutes=1), AGORA, 60))["pausa_ate"] == 0


def test_pausa_confirmada():
    fim = AGORA + timedelta(hours=10)
    assert regras.pausa_confirmada(fim, _leitura_ctrl(pausa_ate=fim), AGORA)
    assert not regras.pausa_confirmada(fim, _leitura_ctrl(), AGORA)  # ESP32 ainda sem a pausa
    assert regras.pausa_confirmada(None, _leitura_ctrl(), AGORA)
    assert not regras.pausa_confirmada(None, _leitura_ctrl(pausa_ate=fim), AGORA)  # ainda pausado no ESP32
    assert not regras.pausa_confirmada(fim, {"recebido_em": AGORA}, AGORA)  # firmware antigo
    assert not regras.pausa_confirmada(fim, None, AGORA)


def test_status_pausado():
    fim = AGORA + timedelta(hours=10)  # 15:00 UTC + 10 h = 22:00 em Fortaleza, mesmo dia
    decisao = {"acao": "nao_acionar", "ts": AGORA - timedelta(minutes=1)}
    s = regras.calcular_status(_leitura_ctrl(pausa_ate=fim), decisao, AGORA, pausa_ate=fim)
    assert s["estado"] == "pausado"
    assert "hoje às 22:00" in s["descricao"] and "aguardando" not in s["descricao"]
    pendente = regras.calcular_status(_leitura_ctrl(), decisao, AGORA, pausa_ate=fim)
    assert "aguardando o ESP32 confirmar" in pendente["descricao"]
    vencida = regras.calcular_status(_leitura_ctrl(), decisao, AGORA, pausa_ate=AGORA - timedelta(minutes=1))
    assert vencida["estado"] == "em_espera"
    # offline tem prioridade sobre a pausa
    longe = _leitura_ctrl(recebido_em=AGORA - timedelta(minutes=30))
    assert regras.calcular_status(longe, decisao, AGORA, pausa_ate=fim)["estado"] == "offline"


def test_status_chuva_e_decisoes_bloqueadas():
    decisao = {"acao": "chuva", "ts": AGORA - timedelta(minutes=1)}
    assert regras.calcular_status(_leitura_ctrl(bloqueio_chuva=True), decisao, AGORA)["estado"] == "chuva"
    leitura = {"dispositivo": "esp32-01", "ts": AGORA, "solo_pct": 19.0}
    for estado in ("pausada", "chuva"):
        msg = {"fuzzy": {"umidade_projetada_pct": 18.9, "dpv_kpa": 1.8, "intensidade": 0.6,
                         "irrigacao": {"estado": estado, "duracao_ms": 0, "volume_estimado_ml": 0}}}
        d = regras.decisao_da_leitura(msg, leitura)
        assert d["acao"] == estado and d["acionou"] is False


def test_decisao_manual_iniciada():
    msg = {"manual": {"ts": 1796832869, "dose_ml": 10.0, "duracao_ms": 1000, "estado": "iniciada"}}
    d = regras.decisao_manual(msg, "esp32-01")
    assert d["acao"] == "manual" and d["acionou"] is True
    assert d["dose_ml"] == 10.0 and d["duracao_ms"] == 1000


def test_decisao_manual_bloqueada_nao_conta_como_irrigacao():
    msg = {"manual": {"ts": 1796832869, "dose_ml": 10.0, "duracao_ms": 0, "estado": "bloqueio_diario"}}
    d = regras.decisao_manual(msg, "esp32-01")
    assert d["acionou"] is False and d["dose_ml"] == 0.0


def test_leitura_sem_manual():
    assert regras.decisao_manual({"solo": {}}, "esp32-01") is None


def test_comando_irrigar():
    from datetime import datetime, timezone
    agora = datetime(2026, 12, 9, 16, 0, tzinfo=timezone.utc)
    cmd = json.loads(regras.comando_irrigar(10, agora))
    assert cmd == {"irrigar_ml": 10, "emitido": int(agora.timestamp())}


def test_rotulo_manual():
    assert regras.rotulo_fuzzy({"acao": "manual", "classe": None}) == "Manual"
