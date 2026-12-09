"""Rotas da API consumidas pelo app (mesmos nomes das anotações do Figma)."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
from typing import Annotated, Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from . import auth, coletor, config, regras, repositorio as repo

publico = APIRouter()
rotas = APIRouter(dependencies=[Depends(auth.usuario_atual)])


def agora() -> datetime:
    return datetime.now(timezone.utc)


# ---------------------------------------------------------------- públicas

@publico.get("/saude")
def saude():
    ultima = repo.ultima_recebida()
    return {"ok": True, "ultima_leitura": ultima["recebido_em"] if ultima else None}


class Login(BaseModel):
    email: str
    senha: str


@publico.post("/auth/login")
def fazer_login(dados: Login):
    token = auth.login(dados.email, dados.senha)
    if token is None:
        raise HTTPException(401, "E-mail ou senha incorretos")
    return {"token": token, "expira_em_dias": config.SESSAO_DIAS}


# ---------------------------------------------------------------- Painel

@rotas.get("/status")
def status():
    """Card/StatusSistema: em_espera | irrigando | sem_dados_clima | offline."""
    s = regras.calcular_status(repo.ultima_recebida(), repo.ultima_decisao(), agora(),
                               config.OFFLINE_APOS_MIN, config.INTERVALO_FUZZY_MIN, repo.obter_pausa())
    return {**s, "atualizado_em": agora()}


# ---------------------------------------------------------------- Pausa remota

def _estado_pausa(enviado: bool | None = None) -> dict:
    momento = agora()
    pausa_ate = repo.obter_pausa()
    pausado = regras.pausa_em_vigor(pausa_ate, momento)
    r = {"pausado": pausado, "pausa_ate": pausa_ate if pausado else None,
         "limite_diario_ml": repo.obter_limite_diario(),
         "confirmado": regras.pausa_confirmada(pausa_ate, repo.ultima_recebida(), momento)}
    if enviado is not None:
        r["enviado"] = enviado
    return r


class Pausa(BaseModel):
    horas: float = Field(default=10, gt=0, le=48)


class LimiteDiario(BaseModel):
    limite_diario_ml: Annotated[int, Field(strict=True, gt=0, le=4294967)] | None = Field(...)


@rotas.put("/irrigacao/limite-diario")
def definir_limite_diario(p: LimiteDiario):
    repo.salvar_limite_diario(p.limite_diario_ml)
    return _estado_pausa(coletor.publicar_controle())


@rotas.get("/irrigacao/pausa")
def ler_pausa():
    return _estado_pausa()


@rotas.post("/irrigacao/pausa")
def pausar(p: Pausa | None = None):
    """Pausa a irrigação automática por `horas` (padrão 10 h) a partir de agora."""
    horas = p.horas if p else 10
    repo.salvar_pausa(agora() + timedelta(hours=horas))
    return _estado_pausa(coletor.publicar_controle())


@rotas.post("/irrigacao/retomar")
def retomar():
    """Encerra a pausa: o fuzzy volta a decidir na próxima coleta."""
    repo.salvar_pausa(None)
    return _estado_pausa(coletor.publicar_controle())


@rotas.get("/leituras/ultima")
def leitura_ultima():
    r = repo.ultima_leitura()
    if r is None:
        raise HTTPException(404, "Nenhuma leitura ainda")
    return r


@rotas.get("/dispositivo")
def dispositivo():
    r = repo.ultima_recebida()
    online = bool(r) and agora() - r["recebido_em"] <= timedelta(minutes=config.OFFLINE_APOS_MIN)
    return {"id": r["dispositivo"] if r else None, "online": online,
            "ultima_leitura": r["recebido_em"] if r else None}


# ---------------------------------------------------------------- Histórico

# Passo da média de cada período: fino o bastante para o zoom do gráfico no app
# (dia ≈ 720 pontos, semana ≈ 670, safra ≈ 960).
PERIODOS = {"dia": (timedelta(days=1), "2 minutes"),
            "semana": (timedelta(days=7), "15 minutes"),
            "safra": (timedelta(days=120), "3 hours")}


def passo_para_janela(janela: timedelta) -> str:
    """Passo da média para um trecho pedido pelo zoom do app (inicio/fim): ~60 a 400 pontos.

    As leituras chegam a cada 1 min, então trechos de até 3 h vêm com todas as medições.
    """
    if janela <= timedelta(hours=3):
        return "1 minute"
    if janela <= timedelta(hours=12):
        return "2 minutes"
    if janela <= timedelta(days=2):
        return "5 minutes"
    if janela <= timedelta(days=8):
        return "15 minutes"
    return "3 hours"


@rotas.get("/historico")
def historico(sensor: Literal["umidade_solo", "chuva", "temperatura", "umidade_ar"] = "umidade_solo",
              periodo: Literal["dia", "semana", "safra"] = "semana",
              inicio: datetime | None = None, fim: datetime | None = None):
    duracao, passo = PERIODOS[periodo]
    if inicio is not None and fim is not None:  # trecho ampliado no app
        passo = passo_para_janela(fim - inicio)
    fim = fim or agora()
    inicio = inicio or fim - duracao
    return {
        "sensor": sensor, "periodo": periodo, "inicio": inicio, "fim": fim,
        "pontos": repo.serie(sensor, inicio, fim, passo),
        "resumo": repo.resumo(sensor, inicio, fim),
        "irrigacoes": [{"t": i["ts"], "dose_ml": i["dose_ml"]} for i in repo.irrigacoes(inicio, fim)],
    }


@rotas.get("/leituras")
def leitura_no_momento(em: datetime):
    r = repo.leituras_no_momento(em)
    if r is None:
        raise HTTPException(404, "Nenhuma leitura")
    return r


class IrrigarAgora(BaseModel):
    dose_ml: float = Field(default=10, ge=1, le=20)


@rotas.post("/irrigacao/manual")
def irrigar_agora(p: IrrigarAgora | None = None):
    """Irriga agora, sem esperar o fuzzy: ignora a pausa e a chuva (só vale para o automático).

    O ESP32 ainda respeita o limite diário configurado e o tempo máximo do pulso.
    """
    dose = p.dose_ml if p else 10
    return {"enviado": coletor.publicar_irrigacao(dose), "dose_ml": dose}


# ---------------------------------------------------------------- Irrigações

@rotas.get("/irrigacoes")
def irrigacoes(periodo: Literal["dia", "semana", "safra"] = "semana"):
    fim = agora()
    inicio = fim - PERIODOS[periodo][0]
    itens = repo.irrigacoes(inicio, fim)
    for i in itens:
        manual = i.get("acao") == "manual"
        i["tipo"] = "sem_efeito" if i["sem_efeito"] else ("manual" if manual else "fuzzy")
        i["rotulo"] = "Sem efeito" if i["sem_efeito"] else ("Manual" if manual else "Fuzzy")
    return {
        "resumo": {"quantidade": len(itens), "total_ml": round(sum(i["dose_ml"] or 0 for i in itens), 1)},
        "itens": itens,
    }


@rotas.get("/decisoes")
def decisoes(horas: int = 24):
    fim = agora()
    return repo.decisoes(fim - timedelta(hours=horas), fim)


# ---------------------------------------------------------------- Alertas

@rotas.get("/alertas")
def alertas(limite: int = 100):
    lista = repo.listar_alertas(limite)
    return {"nao_lidos": sum(1 for a in lista if not a["lido"]), "itens": lista}


@rotas.get("/alertas/{alerta_id}")
def alerta(alerta_id: int):
    a = repo.obter_alerta(alerta_id)
    if a is None:
        raise HTTPException(404, "Alerta não encontrado")
    decisao = repo.obter_decisao(a["decisao_id"]) if a["decisao_id"] else None
    momento = decisao["ts"] if decisao else a["criado_em"]
    janela = (momento - timedelta(hours=2), momento + timedelta(hours=2))
    return {
        "alerta": a,
        "decisao": decisao,
        "leituras_no_momento": repo.leituras_no_momento(momento),
        "grafico": repo.serie("umidade_solo", janela[0], janela[1], "5 minutes"),
    }


@rotas.post("/alertas/{alerta_id}/lido")
def marcar_lido(alerta_id: int):
    return {"alterados": repo.marcar_lido(alerta_id)}


@rotas.post("/alertas/lidos")
def marcar_todos():
    return {"alterados": repo.marcar_lido()}


# ---------------------------------------------------------------- Configurações

class Preferencias(BaseModel):
    sensor_offline: bool | None = None
    leitura_anormal: bool | None = None
    sem_efeito: bool | None = None
    sem_estacao: bool | None = None
    concluida: bool | None = None


@rotas.get("/preferencias/notificacoes")
def ler_preferencias():
    return repo.preferencias()


@rotas.put("/preferencias/notificacoes")
def salvar_preferencias(p: Preferencias):
    repo.salvar_preferencias({k: v for k, v in p.model_dump().items() if v is not None})
    return repo.preferencias()


class Fase(BaseModel):
    fase: Literal["muda", "floracao", "frutificacao"]


@rotas.get("/cultura/fase")
def ler_fase():
    return {"fase": repo.obter_config("fase_cultura")}


@rotas.put("/cultura/fase")
def salvar_fase(f: Fase):
    repo.salvar_config("fase_cultura", f.fase)
    return {"fase": f.fase}


class TokenFcm(BaseModel):
    token: str = Field(min_length=10)


@rotas.post("/dispositivos/fcm-token")
def registrar_fcm(t: TokenFcm, usuario_id: int = Depends(auth.usuario_atual)):
    repo.salvar_fcm_token(t.token, usuario_id)
    return {"ok": True}
