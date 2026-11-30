"""Teste de integração do SQL real contra um PostgreSQL local, via psql.

Substitui app.db por um adaptador que renderiza os parâmetros e chama o psql,
para rodar sem o driver psycopg. Pula se a variável PSQL_TESTE não estiver definida.
Ex.: PSQL_TESTE="psql -h /tmp -p 5433 -U postgres -d mitha" pytest tests/test_integracao_psql.py
"""
import json
import os
import re
import shlex
import subprocess
import sys
import types
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone

import pytest

PSQL = os.environ.get("PSQL_TESTE")
pytestmark = pytest.mark.skipif(not PSQL, reason="defina PSQL_TESTE para rodar")


def _lit(v):
    if v is None:
        return "NULL"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, datetime):
        return f"'{v.isoformat()}'::timestamptz"
    if isinstance(v, (int, float)):
        return repr(v)
    return "'" + str(v).replace("'", "''") + "'"


def _render(sql, params):
    if params is None:
        return sql
    return re.sub(r"%\((\w+)\)s", lambda m: _lit(params[m.group(1)]), sql)


def _iso(v):
    if isinstance(v, str) and re.match(r"\d{4}-\d\d-\d\dT\d\d:\d\d", v):
        return datetime.fromisoformat(v)
    return v


def _rodar(sql, params=None):
    sql = _render(sql, params).strip().rstrip(";")
    eh_select = re.match(r"(?is)^\s*select", sql)
    tem_returning = re.search(r"(?is)\breturning\b", sql)
    if eh_select or tem_returning:
        q = f"WITH q AS ({sql}) SELECT row_to_json(q) FROM q"
        out = subprocess.run(shlex.split(PSQL) + ["-At", "-v", "ON_ERROR_STOP=1", "-c", q],
                             capture_output=True, text=True, check=True).stdout
        linhas = [{k: _iso(v) for k, v in json.loads(l).items()} for l in out.splitlines() if l.strip()]
        return linhas, len(linhas)
    out = subprocess.run(shlex.split(PSQL) + ["-v", "ON_ERROR_STOP=1", "-c", sql],
                         capture_output=True, text=True, check=True).stdout
    m = re.search(r"(UPDATE|DELETE|INSERT 0) (\d+)", out)
    return [], int(m.group(2)) if m else 0


class _Cur:
    def __init__(self, linhas, n):
        self._l, self.rowcount = linhas, n

    def fetchone(self):
        return self._l[0] if self._l else None

    def fetchall(self):
        return self._l


class _Con:
    def execute(self, sql, params=None):
        return _Cur(*_rodar(sql, params))


@pytest.fixture(scope="module")
def mods():
    stub = types.ModuleType("app.db")
    stub.um = lambda s, p=None: _Cur(*_rodar(s, p)).fetchone()
    stub.todos = lambda s, p=None: _Cur(*_rodar(s, p)).fetchall()
    stub.executar = lambda s, p=None: _rodar(s, p)

    @contextmanager
    def conexao():
        yield _Con()

    stub.conexao = conexao
    sys.modules["app.db"] = stub
    os.environ.setdefault("DATABASE_URL", "x")
    os.environ.setdefault("MQTT_USER", "x")
    os.environ.setdefault("MQTT_PASS", "x")
    paho = types.ModuleType("paho"); mqtt = types.ModuleType("paho.mqtt"); client = types.ModuleType("paho.mqtt.client")
    paho.mqtt = mqtt; mqtt.client = client
    sys.modules.update({"paho": paho, "paho.mqtt": mqtt, "paho.mqtt.client": client})
    import app.db
    app.db = stub
    subprocess.run(shlex.split(PSQL) + ["-q", "-c", "TRUNCATE leituras, decisoes, alertas, sessoes, fcm_tokens, usuarios RESTART IDENTITY CASCADE"], check=True)
    from app import alertas, coletor, regras, repositorio
    return types.SimpleNamespace(alertas=alertas, coletor=coletor, regras=regras, repo=repositorio)


def _msg_dados(ts, pct, adc=2100):
    return json.dumps({"solo": {"ts": ts, "adc": adc, "do": 1, "pct": pct},
                       "chuva": {"ts": ts, "adc": 4095, "do": 1, "pct": 0},
                       "estacao": {"ts": ts - 600, "ts_consulta": ts, "temp": 31, "ur": 52}}).encode()


def test_fluxo_completo(mods):
    c, repo, al = mods.coletor, mods.repo, mods.alertas
    t0 = int((datetime.now(timezone.utc) - timedelta(minutes=30)).timestamp())
    # 20 leituras, uma por minuto, umidade caindo
    for i in range(28):
        assert c.processar("irrigacao/esp32-01/dados", _msg_dados(t0 + 60 * i, 21.0 - 0.02 * i)) == "leitura gravada"
    # mensagem retida/reenviada não duplica
    assert c.processar("irrigacao/esp32-01/dados", _msg_dados(t0, 21.0)) == "leitura repetida"
    # decisão de acionar 18 min atrás; depois disso a umidade NÃO sobe
    td = t0 + 60 * 12
    dec = {"ts": td, "acao": "acionar", "classe": "alta", "solo_pct": 20.8, "intensidade": 0.62,
           "dose_ml": 20.3, "duracao_ms": 1110, "acionou": True, "dpv_kpa": 2.16}
    assert c.processar("irrigacao/esp32-01/decisao", json.dumps(dec).encode()) == "decisão gravada"
    assert c.processar("irrigacao/esp32-01/decisao", json.dumps(dec).encode()) == "decisão repetida"
    # sem_estacao gera alerta de atenção uma única vez por hora
    se = {"ts": td + 600, "acao": "sem_estacao", "acionou": False}
    c.processar("irrigacao/esp32-01/decisao", json.dumps(se).encode())
    c.processar("irrigacao/esp32-01/decisao", json.dumps({**se, "ts": td + 660}).encode())
    # leitura anormal
    c.processar("irrigacao/esp32-01/dados", _msg_dados(t0 + 60 * 28, 0.0, adc=4095))

    al.checar_efeito()
    tipos = [a["tipo"] for a in repo.listar_alertas()]
    assert tipos.count("sem_estacao") == 1
    assert "leitura_anormal" in tipos
    assert "sem_efeito" in tipos, tipos
    sem = next(a for a in repo.listar_alertas() if a["tipo"] == "sem_efeito")
    assert sem["decisao_id"] is not None and sem["severidade"] == "critico"

    # irrigações e histórico
    agora = datetime.now(timezone.utc)
    irr = repo.irrigacoes(agora - timedelta(days=1), agora)
    assert len(irr) == 1 and irr[0]["sem_efeito"] is True
    pontos = repo.serie("umidade_solo", agora - timedelta(days=1), agora, "10 minutes")
    assert len(pontos) >= 3 and all(p["valor"] is not None for p in pontos)
    r = repo.resumo("umidade_solo", agora - timedelta(days=1), agora)
    assert r["minimo"] == 0.0 and r["maximo"] == 21.0

    # offline: a última leitura chegou "agora", então nada; força recebido_em antigo
    al.checar_offline()
    assert "sensor_offline" not in [a["tipo"] for a in repo.listar_alertas()]
    subprocess.run(shlex.split(PSQL) + ["-q", "-c", "UPDATE leituras SET recebido_em = now() - interval '10 minutes'"], check=True)
    al.checar_offline(); al.checar_offline()
    assert [a["tipo"] for a in repo.listar_alertas()].count("sensor_offline") == 1
    # ESP32 volta: alerta de offline é resolvido
    c.processar("irrigacao/esp32-01/dados", _msg_dados(t0 + 60 * 29 + 30, 20.5))
    off = next(a for a in repo.listar_alertas() if a["tipo"] == "sensor_offline")
    assert off["resolvido_em"] is not None

    # status do Painel com dados reais
    s = mods.regras.calcular_status(repo.ultima_recebida(), repo.ultima_decisao(), datetime.now(timezone.utc))
    assert s["estado"] == "sem_dados_clima"

    # marcar lidos
    assert repo.marcar_lido() >= 3
    assert all(a["lido"] for a in repo.listar_alertas())

    # preferências e usuário
    repo.salvar_preferencias({"concluida": True})
    assert repo.preferencias()["concluida"] is True
    from app import senhas as auth
    repo.criar_usuario("teste@mitha.app", auth.gerar_hash("senha-forte"))
    u = repo.usuario_por_email("TESTE@mitha.app")
    assert auth.conferir_senha("senha-forte", u["senha_hash"]) and not auth.conferir_senha("x", u["senha_hash"])


def test_irrigacao_com_efeito_gera_concluida(mods):
    c, repo, al = mods.coletor, mods.repo, mods.alertas
    t0 = int((datetime.now(timezone.utc) - timedelta(hours=3)).timestamp())
    for i in range(20):
        pct = 20.0 if i <= 5 else 23.0  # a umidade sobe após a irrigação
        c.processar("irrigacao/esp32-02/dados", _msg_dados(t0 + 60 * i, pct))
    dec = {"ts": t0 + 300, "acao": "acionar", "classe": "moderada", "solo_pct": 20.0, "intensidade": 0.5,
           "dose_ml": 16.4, "duracao_ms": 894, "acionou": True}
    c.processar("irrigacao/esp32-02/decisao", json.dumps(dec).encode())
    al.checar_efeito()
    conc = [a for a in repo.listar_alertas() if a["tipo"] == "concluida" and a["dispositivo"] == "esp32-02"]
    assert len(conc) == 1 and conc[0]["descricao"].startswith("0,9 s · 16 mL")


def test_demais_consultas(mods):
    repo = mods.repo
    agora = datetime.now(timezone.utc)
    assert repo.ultima_leitura() is not None and repo.ultima_leitura("esp32-02")["dispositivo"] == "esp32-02"
    assert repo.ultima_decisao("nao-existe") is None
    assert repo.leituras_no_momento(agora) is not None
    assert isinstance(repo.decisoes(agora - timedelta(days=1), agora), list)
    a = repo.listar_alertas(1)[0]
    assert repo.obter_alerta(a["id"])["id"] == a["id"]
    d = repo.ultima_decisao()
    assert repo.obter_decisao(d["id"])["id"] == d["id"]
    repo.salvar_config("fase_cultura", "floracao")
    assert repo.obter_config("fase_cultura") == "floracao"
    u = repo.usuario_por_email("teste@mitha.app")
    repo.criar_sessao("tok-valido", u["id"], agora + timedelta(days=1))
    repo.criar_sessao("tok-vencido", u["id"], agora - timedelta(days=1))
    assert repo.sessao_valida("tok-valido") and repo.sessao_valida("tok-vencido") is None
    repo.salvar_fcm_token("fcm-token-123", u["id"]); repo.salvar_fcm_token("fcm-token-123", u["id"])
    assert repo.fcm_tokens() == ["fcm-token-123"]
    repo.remover_fcm_token("fcm-token-123")
    assert repo.fcm_tokens() == []
    assert repo.marcar_lido(a["id"]) == 1
    assert sorted(repo.dispositivos()) == ["esp32-01", "esp32-02"]
