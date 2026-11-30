"""Simula baseline/fuzzy no ARX congelado. Execute da raiz: .venv/bin/python -B src/scripts/comparar_controladores.py."""
import json
from comum import ROOT, RESULTADOS, CACHE

import numpy as np
import pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import matplotlib.dates as md
from matplotlib.transforms import Bbox
from arx import ARX, CORE, janelas
from controladores import baseline, calcular_dpv, fuzzy, fuzzy_dpv
from preparar_dinamica import preparar

SAIDA = RESULTADOS / "comparacao_controladores"
CORES = {"Baseline": "#793b99", "Fuzzy": "#13877f", "Fuzzy DPV": "#24659a"}
MODELO = RESULTADOS / "arx/modelo_escolhido.json"
MEDIANAS = RESULTADOS / "arx_inicial/medianas_janelas_abertas.csv"
DATASET_CHUVA = ROOT / "data/m3/dataset_enriquecido_2024_linha_3_chuva.csv"
LIMIAR_NULO = 0.125  # Centroide máximo do termo N recortado em [0, 0,25].
TOLERANCIA_CONVERGENCIA_PP = 0.5
LEITURAS_CONVERGENCIA = 4  # Quatro leituras consecutivas cobrem cerca de 30 min.


def simular(d, inicio, passos, modelo, controlador, doses):
    """Umidades reais só inicializam os lags. O clima é igual para os três."""
    h = d.humidity_soil.iloc[inicio - modelo.p:inicio + 1].tolist()
    u = d.delta_volume.iloc[inicio - modelo.q:inicio].tolist()
    estado = int(d.valve_state.iloc[inicio])
    restante, dose_passo = 0, 0.
    linhas = []
    for k in range(passos):
        row = d.iloc[inicio + k]
        tendencia = (h[-1] - h[-3]) / 20
        decisao = restante == 0
        comando = np.nan
        intensidade = np.nan
        if controlador == "Fuzzy DPV":
            proxima_umi = h[-1] + 10 * tendencia
            dpv = calcular_dpv(row.temperature_env, row.humidity_env)
            intensidade = fuzzy_dpv(proxima_umi, dpv)
            intensidade = np.clip(
                (intensidade - LIMIAR_NULO) / (1 - LIMIAR_NULO),
                0, 1
            )
            # Escala do atuador simulado em L por passo de 10 min.
            volume = doses[10] * intensidade
            ligado = volume > 0
        else:
            if decisao:
                comando = (baseline(h[-1], estado) if controlador == "Baseline"
                           else fuzzy(h[-1], tendencia))
                restante = comando
                dose_passo = doses[comando] / (comando / 10) if comando else 0.
            ligado = restante > 0
            volume = dose_passo if ligado else 0.
        abertura = estado == 0 and ligado
        estado = int(ligado)
        linhas.append(dict(ts_generation=row.ts_generation, umidade=h[-1],
                           dh_20min=tendencia, decisao=decisao,
                           comando_min=comando, restante_min=restante,
                           intensidade=intensidade, valvula=estado,
                           acionamento=abertura, volume=volume))
        u.append(volume)
        h.append(modelo.passo(h, u, row.to_dict()))
        restante = max(0, restante - 10)
    linhas.append(dict(ts_generation=d.ts_generation.iloc[inicio + passos],
                       umidade=h[-1], acionamento=False, volume=0.))
    return pd.DataFrame(linhas)


def medidas(trajeto):
    h = trajeto.umidade.to_numpy()
    # Exclui a linha final da soma de ações e volume.
    volumes = trajeto.volume.iloc[:-1]
    irrigando = volumes.gt(0)
    episodios = irrigando & ~irrigando.shift(fill_value=False)
    return dict(volume=volumes.sum(),
                acionamentos_valvula=int(trajeto.acionamento.iloc[:-1].sum()),
                episodios_irrigacao=int(episodios.sum()),
                quedas_abaixo_24=int(((h[:-1] >= 24) & (h[1:] < 24)).sum()),
                retornos_a_24=int(((h[:-1] < 24) & (h[1:] >= 24)).sum()),
                leituras_abaixo_24=int((h[1:] < 24).sum()),
                inicio_abaixo_24=int(h[0] < 24),
                umidade_minima=h.min())


def aproximacao_apos_irrigacao(curvas):
    """Mede a aproximação após cada episódio irrigado antes da próxima abertura."""
    umidades = pd.DataFrame({nome: curva.umidade for nome, curva in curvas.items()})
    volumes = pd.DataFrame({nome: curva.volume for nome, curva in curvas.items()})
    ts = next(iter(curvas.values())).ts_generation.to_numpy()
    amplitude = (umidades.max(axis=1) - umidades.min(axis=1)).to_numpy()
    irrigando = volumes.gt(0).any(axis=1).to_numpy()
    abertura_inicial = any(curva.acionamento.iloc[0] for curva in curvas.values())
    ja_irrigando = irrigando[0] and not abertura_inicial
    inicios = np.flatnonzero(irrigando & ~np.r_[ja_irrigando, irrigando[:-1]])

    resultados = []
    for inicio, limite in zip(inicios, np.r_[inicios[1:], len(ts)]):
        fim = inicio + np.count_nonzero(irrigando[inicio:limite])
        # A igualdade inicial dos três replays não conta como convergência.
        separadas = np.flatnonzero(amplitude[inicio + 1:limite] > TOLERANCIA_CONVERGENCIA_PP)
        evento = dict(inicio_ts=int(ts[inicio]), separados=bool(len(separadas)),
                      convergencia_min=None, menor_amplitude_pp=None)
        resultados.append(evento)
        if not len(separadas):
            continue
        primeiro = max(fim, inicio + 2 + separadas[0])
        if primeiro >= limite:
            continue
        melhor = primeiro + np.argmin(amplitude[primeiro:limite])
        evento.update(
            menor_amplitude_pp=float(amplitude[melhor]),
            min_ate_melhor=(ts[melhor] - ts[inicio]) / 60_000,
        )
        for t in range(primeiro, limite - LEITURAS_CONVERGENCIA + 1):
            if (amplitude[t:t + LEITURAS_CONVERGENCIA] <= TOLERANCIA_CONVERGENCIA_PP).all():
                evento["convergencia_min"] = (ts[t] - ts[inicio]) / 60_000
                break
    return resultados


def salvar(fig, nome):
    fig.savefig(SAIDA / nome, dpi=180, bbox_inches="tight", facecolor="white")
    plt.close(fig)


def grafico(d, exemplos, horizonte):
    fig, axs = plt.subplots(1, 2, figsize=(15, 5), sharey=True, layout="constrained")
    cores = {**CORES, "Baseline": "#b45309"} if horizonte == 6 else CORES
    estendido = False
    for ax, (inicio, curvas) in zip(axs, exemplos.items()):
        n = 12 if horizonte == 2 else len(curvas["Baseline"]) - 1
        datas = pd.to_datetime(d.ts_generation.iloc[inicio:inicio + n + 1], unit="ms", utc=True)
        for nome, curva in curvas.items():
            ax.plot(datas, curva.umidade.iloc[:n + 1], color=cores[nome], lw=2.6,
                    ls="--" if nome == "Baseline" else "-", label=nome,
                    zorder=4 if horizonte == 6 and nome == "Baseline" else 2)
        for limite in [24, 27]:
            ax.axhline(limite, color="#89969c", ls=":", lw=1.3,
                       label=f"Limiar de {limite}%RH")
        if n > horizonte * 6:
            estendido = True
            baseline_curva = curvas["Baseline"]
            aberturas = baseline_curva.loc[baseline_curva.acionamento].index
            if len(aberturas):
                abertura = aberturas[0]
                hora_abertura = datas.iloc[abertura]
                umidade_abertura = baseline_curva.umidade.iloc[abertura]
                ax.scatter(hora_abertura, umidade_abertura, color=cores["Baseline"], zorder=5)
                ax.annotate(hora_abertura.strftime("Baseline abre às %H:%M"),
                            (hora_abertura, umidade_abertura), xytext=(0, -24),
                            textcoords="offset points", ha="right", color=cores["Baseline"])
        titulo_painel = datas.iloc[0].strftime("%d/%m/%Y · início %H:%M UTC")
        if horizonte == 6:
            titulo_painel = datas.iloc[0].strftime("%d/%m/%Y · início %H:%M")
        ax.set(title=titulo_painel,
               xlabel="Horário UTC" if horizonte == 2 else "", ylabel="Umidade do solo (%RH)")
        if horizonte == 6:
            ax.yaxis.label.set_fontsize(17)
            ax.tick_params(axis="both", labelsize=15)
        ax.xaxis.set_major_locator(md.HourLocator(interval=1 if horizonte == 2 else 2))
        ax.xaxis.set_major_formatter(md.DateFormatter("%H:%M"))
        ax.grid(alpha=.18)
    titulo = "Comparação dos controladores · umidade simulada"
    if not estendido:
        titulo += f" por {horizonte} h"
    if horizonte == 2:
        fig.suptitle(titulo, fontsize=20, x=.055, y=1.14, ha="left")
    handles,labels=axs[0].get_legend_handles_labels()
    fig.legend(handles,labels,ncol=len(handles),loc="upper left",bbox_to_anchor=(.055,1.065),
               frameon=False,borderaxespad=0,columnspacing=1.2,
               fontsize=16 if horizonte == 6 else None)
    salvar(fig, f"umidade_{horizonte}h.png")


def exemplos_irrigacao(d, elegiveis, modelo, doses):
    eventos = [i for i in elegiveis if d.delta_volume.iloc[i] > 0 and d.delta_volume.iloc[i - 1] == 0]
    exemplos = {}
    for dia, passos in [("2024-08-20", 36), ("2024-08-28", 54)]:
        i = next(i for i in eventos if pd.to_datetime(d.ts_generation.iloc[i], unit="ms", utc=True).strftime("%Y-%m-%d") == dia)
        exemplos[i] = {nome: simular(d, i, passos, modelo, nome, doses) for nome in CORES}
    return exemplos


def tabela(resumo):
    fig, ax = plt.subplots(figsize=(20, 4.8))
    fig.subplots_adjust(left=0, right=1, bottom=0, top=1)
    ax.axis("off")
    periodos = {2: "Primeiras 2 h", 6: "Todas as 6 h"}
    linhas = []
    cores_economia = {}
    for r in resumo.itertuples():
        economia = "-"
        if r.controlador != "Baseline" and pd.notna(r.economia_pct):
            percentual = round(r.economia_pct, 1)
            if percentual != 0:
                economia = f"{percentual:+,.1f}%".translate(str.maketrans(",.", ".,"))
                cores_economia[len(linhas) + 1] = "#167044" if percentual > 0 else "#8d472c"
            else:
                economia = "0,0%"
        linhas.append([periodos[r.horizonte_h], r.controlador, f"{r.volume:.1f}".replace(".",","),
                       economia, r.quedas_abaixo_24, r.episodios_irrigacao])
    tab = ax.table(cellText=linhas, colLabels=["Período avaliado por janela", "Controlador", "Irrigação (L)",
                   "Economia de água (%)", "Quedas abaixo de 24%", "Episódios de irrigação"],
                   colWidths=[.22, .14, .12, .16, .18, .18], bbox=[0, 0, 1, 1], cellLoc="center")
    tab.auto_set_font_size(False)
    tab.set_fontsize(19)
    for (i, j), c in tab.get_celld().items():
        c.set_edgecolor("white")
        c.set_facecolor("#554a43" if i == 0 else "#f0e2d6" if i % 2 else "#f8f3ed")
        if i == 0:
            c.set_text_props(color="#fff9f3", weight="bold", fontsize=17)
        elif j == 3 and i in cores_economia:
            c.set_text_props(color=cores_economia[i], weight="bold")
        else:
            c.set_text_props(color="#342923")
    # Recorta o traço branco externo das células, preservando as divisórias.
    largura, altura = fig.get_size_inches()
    borda = 0.02
    recorte = Bbox.from_extents(borda, borda, largura - borda, altura - borda)
    fig.savefig(SAIDA / "tabela_comparacao.png", dpi=180, bbox_inches=recorte)
    plt.close(fig)


def main():
    SAIDA.mkdir(parents=True, exist_ok=True)
    plt.rcParams.update({"font.size": 13, "axes.spines.top": False, "axes.spines.right": False})
    dinamica = preparar()
    modelo = ARX.carregar(MODELO)
    if MEDIANAS.exists():
        med = pd.read_csv(MEDIANAS).set_index("janela_min").mediana
        doses = {0: 0., 10: float(med.loc[10]), 30: float(med.loc[30])}
        fonte_mediana = str(MEDIANAS.relative_to(ROOT))
    else:
        # Medianas em litros congeladas na comparação original.
        doses = {0: 0., 10: 86., 30: 268.}
        fonte_mediana = "Medianas congeladas da comparação original (86 L e 268 L)"
    cache_chuva = CACHE / "dataset_chuva.csv"
    fonte_dados = cache_chuva if cache_chuva.exists() else DATASET_CHUVA
    d = pd.read_csv(fonte_dados, usecols=[
        "ts_generation", "valve_state", "delta_volume", "humidity_soil",
        "humidity_soil_fim", "precipitation_mm", *CORE,
    ])
    stamp = lambda s: pd.Timestamp(s, tz="UTC").value // 1_000_000
    d = d[d.ts_generation.between(stamp("2024-08-01"), stamp("2024-09-04") - 1)].reset_index(drop=True)
    elegiveis = janelas(d, 36, stamp("2024-08-19"), stamp("2024-09-04"))
    timestamps_dinamica = set(dinamica.ts_generation)
    elegiveis = [i for i in elegiveis if d.ts_generation.iloc[i] in timestamps_dinamica
                 and np.isfinite(d.valve_state.iloc[i])]
    # Seleciona janelas cronológicas sem sobreposição.
    inicios = []
    for i in elegiveis:
        if not inicios or d.ts_generation.iloc[i] >= d.ts_generation.iloc[inicios[-1] + 36]:
            inicios.append(i)
    registros = []
    aproximacoes = []
    for i in inicios:
        curvas = {nome: simular(d, i, 36, modelo, nome, doses) for nome in CORES}
        aproximacoes.extend(aproximacao_apos_irrigacao(curvas))
        for nome, curva in curvas.items():
            for horizonte in [2, 6]:
                registros.append(dict(inicio=d.ts_generation.iloc[i], horizonte_h=horizonte,
                                      controlador=nome, **medidas(curva.iloc[:horizonte * 6 + 1])))
    metricas = pd.DataFrame(registros)
    resumo = metricas.groupby(["horizonte_h", "controlador"], as_index=False)[
        ["volume", "acionamentos_valvula", "episodios_irrigacao", "quedas_abaixo_24", "retornos_a_24",
         "leituras_abaixo_24", "inicio_abaixo_24"]].sum()
    agua_base = resumo[resumo.controlador.eq("Baseline")].set_index("horizonte_h").volume
    referencia = resumo.horizonte_h.map(agua_base).replace(0, np.nan)
    resumo["economia_pct"] = (1 - resumo.volume / referencia) * 100
    # metricas.to_csv(SAIDA / "metricas_por_janela.csv", index=False)
    # resumo.to_csv(SAIDA / "resumo.csv", index=False)
    # pd.concat(trajetorias, ignore_index=True).to_csv(SAIDA / "trajetorias.csv", index=False)
    exemplos = exemplos_irrigacao(d, elegiveis, modelo, doses)
    # pd.concat([c.assign(inicio=d.ts_generation.iloc[i], controlador=nome)
    #            for i, curvas in exemplos.items() for nome, c in curvas.items()], ignore_index=True
    #           ).to_csv(SAIDA / "trajetorias_figuras.csv", index=False)
    for horizonte in [2, 6]:
        grafico(d, exemplos, horizonte)
    tabela(resumo)
    tempos = [e["convergencia_min"] for e in aproximacoes if e["convergencia_min"] is not None]
    melhor_aproximacao = min(
        (e for e in aproximacoes if e["menor_amplitude_pp"] is not None),
        key=lambda e: e["menor_amplitude_pp"], default=None,
    )
    convergencia = dict(
        tolerancia_pp=TOLERANCIA_CONVERGENCIA_PP, leituras_consecutivas=LEITURAS_CONVERGENCIA,
        episodios=len(aproximacoes), episodios_com_separacao=sum(e["separados"] for e in aproximacoes),
        tempos_desde_abertura_min=tempos, melhor_aproximacao=melhor_aproximacao,
    )
    (SAIDA / "configuracao.json").write_text(json.dumps(dict(
        modelo=modelo.__dict__, doses=doses, janela_passo_min=10,
        n_janelas=len(inicios), periodo=["2024-08-19", "2024-09-04 (exclusivo)"],
        inicios_ts=[int(d.ts_generation.iloc[i]) for i in inicios],
        episodios_irrigacao="Sequências de passos com volume positivo, incluindo as que já começam irrigando",
        fonte_mediana=fonte_mediana, fonte_dados=str(fonte_dados.relative_to(ROOT)),
        unidade_volume="L",
        convergencia_pos_irrigacao=convergencia,
        regra_excesso_queda="desligado",
        regra_transicao_estavel="desligado",
        regra_transicao_queda="desligado",
        acionamento="Baseline e fuzzy original: pulsos completos de 0/10/30 min",
        fuzzy_dpv=dict(
            projecao_min=10, historico_tendencia_min=20,
            escala_maxima_l_por_passo=doses[10], limiar_nulo=LIMIAR_NULO,
            acionamento="A cada passo: escala máxima × clip((centroide - limiar) / (1 - limiar), 0, 1)",
        )),
        indent=2, ensure_ascii=False), encoding="utf-8")
    print(resumo.to_string(index=False, float_format=lambda x: f"{x:.2f}"))
    print(f"Convergência após irrigação: {len(tempos)}/{len(aproximacoes)} episódios.")
    if melhor_aproximacao:
        melhor = melhor_aproximacao
        inicio_utc = pd.Timestamp(melhor["inicio_ts"], unit="ms", tz="UTC")
        print(f"Menor amplitude: {melhor['menor_amplitude_pp']:.3f} p.p. "
              f"{melhor['min_ate_melhor']:.1f} min após a abertura de {inicio_utc}.")
    print(f"\nArtefatos: {SAIDA}")


if __name__ == "__main__":
    main()
