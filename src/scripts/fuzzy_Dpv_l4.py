"""Replay da calibração do vaso nas janelas congeladas da comparação ARX."""
import json
import math

import numpy as np
import pandas as pd
from skfuzzy import centroid

from comparar_controladores import DATASET_CHUVA, MODELO, SAIDA, ARX, calcular_dpv, medidas, simular

VOLUMES_ML = [1, 4, 7, 14, 32, 51]
DURACOES_MS = [300, 500, 670, 1000, 2000, 3000]
ESPERA_MS = 15 * 60_000


def pertinencias(valor, pontos):
    return [np.interp(valor, pontos, graus) for graus in np.eye(3)]


def fuzzy_Dpv_l4(umidade_projetada, dpv):
    """Centroide Mamdani em mL com os recortes e cruzamentos do firmware."""
    if not np.isfinite([umidade_projetada, dpv]).all():
        return 0.
    seco, moderado, umido = pertinencias(umidade_projetada, [18.385, 20.02, 24.25])
    baixo, medio, alto = pertinencias(dpv, [.44, 1.08, 2.23])
    nulo = max(min(umido, max(baixo, medio, alto)), min(moderado, baixo))
    curto = max(min(seco, baixo), min(moderado, max(medio, alto)))
    longo = min(seco, max(medio, alto))
    pontos = [0, 4 - 2*nulo, 4, 5.15, 10.43, 13.07, 15.71, 20.99,
              5.15 + 5.28*curto, 20.99 - 5.28*longo]
    for corte in (curto, longo):
        pontos.extend([10.43 + 5.28*corte, 15.71 - 5.28*corte])
    x = np.unique(pontos)
    termos = [np.minimum(nulo, np.clip((4-x)/2, 0, 1)),
              np.minimum(curto, np.interp(x, [5.15, 10.43, 15.71], [0, 1, 0])),
              np.minimum(longo, np.interp(x, [10.43, 15.71, 20.99], [0, 1, 0]))]
    return centroid(x, np.max(termos, axis=0))


def main():
    config = json.loads((SAIDA / "configuracao.json").read_text())
    modelo = ARX.carregar(MODELO)
    d = pd.read_csv(DATASET_CHUVA)
    por_ts = pd.Index(d.ts_generation)
    doses = {int(k): v for k, v in config["doses"].items()}
    saldo_usado = {}
    proximo = config["inicios_ts"][0] + ESPERA_MS
    registros = []
    maior_dose = 0.
    for ts in config["inicios_ts"]:
        i = por_ts.get_loc(ts)
        h = d.humidity_soil.iloc[i-modelo.p:i+1].tolist()
        u = d.delta_volume.iloc[i-modelo.q:i].tolist()
        linhas = []
        for row in d.iloc[i:i+36].itertuples():
            agora = row.ts_generation
            dia = (agora-3*3600_000)//86_400_000
            volume = 0.
            dose = fuzzy_Dpv_l4(h[-1] + (h[-1]-h[-3])/2,
                                calcular_dpv(row.temperature_env, row.humidity_env))
            maior_dose = max(maior_dose, dose)
            if dose >= 4 and agora >= proximo:
                ms = math.floor(np.interp(dose, VOLUMES_ML, DURACOES_MS) + .5)
                aplicado = np.interp(ms, DURACOES_MS, VOLUMES_ML)
                total = saldo_usado.get(dia, 0) + math.ceil(aplicado*1000)
                segundos_restantes = 86399 - (agora//1000-3*3600)%86400
                if total <= 50000 and ms <= segundos_restantes*1000:
                    saldo_usado[dia] = total
                    proximo = agora + ms + ESPERA_MS
                    volume = aplicado * 7  # L na linha por mL no vaso.
            linhas.append(dict(umidade=h[-1], volume=volume, acionamento=volume>0))
            u.append(volume)
            h.append(modelo.passo(h, u, row._asdict()))
        linhas.append(dict(umidade=h[-1], volume=0., acionamento=False))
        curvas = {nome: simular(d, i, 36, modelo, nome, doses)
                  for nome in ("Baseline", "Fuzzy", "Fuzzy DPV")}
        curvas["fuzzy_Dpv_l4"] = pd.DataFrame(linhas)
        for nome, curva in curvas.items():
            for horas in (2, 6):
                registros.append(dict(horas=horas, controlador=nome,
                                      **medidas(curva.iloc[:horas*6+1])))
    tabela = pd.DataFrame(registros).groupby(["horas", "controlador"]).sum()
    base = tabela.xs("Baseline", level="controlador").volume
    tabela["economia_pct"] = 100*(1-tabela.volume/tabela.index.get_level_values("horas").map(base))
    print(tabela[["volume", "economia_pct", "quedas_abaixo_24", "episodios_irrigacao"]].round(2).to_string())
    print(f"Maior dose solicitada: {maior_dose:.4f} mL")


if __name__ == "__main__":
    main()
