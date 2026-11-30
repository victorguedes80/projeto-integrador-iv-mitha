"""Baseline e os dois controladores fuzzy de analispi4.ipynb."""
import numpy as np
import skfuzzy as fuzz
from skfuzzy import control as ctrl


def baseline(umidade, estado_valvula):
    """Histerese: abre em ≤24%, fecha em ≥27%, mantém no intervalo."""
    if umidade >= 27:
        return 0
    return 30 if umidade <= 24 or estado_valvula == 1 else 0


# Define as entradas, a saída e as nove regras do fuzzy.
erro = ctrl.Antecedent(np.linspace(-10, 27, 4701), "erro")
erro["ex"] = fuzz.trapmf(erro.universe, [-10, -10, -1.60, 0])
erro["tr"] = fuzz.trapmf(erro.universe, [-1.60, 0, 3, 5.07])
erro["def"] = fuzz.trapmf(erro.universe, [0, 3, 27, 27])

dh = ctrl.Antecedent(np.linspace(-0.18050, 0.8720, 3196), "dh_20min")
dh["dim"] = fuzz.trapmf(dh.universe, [-0.18050, -0.18050, -0.010, 0])
dh["est"] = fuzz.trimf(dh.universe, [-0.010, 0, 0.009])
dh["aum"] = fuzz.trapmf(dh.universe, [0, 0.009, 0.8720, 0.8720])

ti = ctrl.Consequent(np.linspace(0, 30, 301), "tempo_irrigacao")
ti["D"] = fuzz.trimf(ti.universe, [0, 0, 10])
ti["C"] = fuzz.trimf(ti.universe, [0, 10, 20])
ti["L"] = fuzz.trimf(ti.universe, [10, 30, 30])

regras = [ctrl.Rule(erro[e] & dh[d], ti[t])
          for e, saidas in [("ex", ["D", "D", "D"]),
                            ("tr", ["D", "D", "D"]),
                            ("def", ["L", "L", "C"])]
          for d, t in zip(["dim", "est", "aum"], saidas)]
sistema = ctrl.ControlSystem(regras)
inferencia = ctrl.ControlSystemSimulation(sistema)


def fuzzy(umidade, dh_20min, continuo=False):
    """Mamdani/centroide original, seguido de arredondamento para 0/10/30.

    dh_20min = (H atual − H de 20 min atrás) / 20, em p.p./min.
    Entradas saturam nos universos do notebook. continuo=True devolve o
    centroide sem arredondamento; empates de arredondamento usam menor tempo.
    """
    inferencia.input["erro"] = 27 - umidade
    inferencia.input["dh_20min"] = dh_20min
    inferencia.compute()
    minutos = float(inferencia.output["tempo_irrigacao"])
    tempos = np.array([0, 10, 30])
    return minutos if continuo else int(tempos[np.argmin(abs(tempos - minutos))])


def calcular_dpv(temperatura, umidade_ar):
    # FAO-56, cap. 3, equação 11 e definição de umidade relativa.
    # https://www.fao.org/4/x0490e/x0490e07.htm
    pressao_saturacao = 0.6108 * np.exp(17.27 * temperatura / (temperatura + 237.3))
    return pressao_saturacao * (1 - umidade_ar / 100)


# DPV (kPa): P25, P50 e P75 de df_aut, com universo de 0 a 5,35 kPa.
dpv = ctrl.Antecedent(np.linspace(0, 5.35, 536), "dpv")
dpv["bai"] = fuzz.trapmf(dpv.universe, [0, 0, 0.45, 1.07])
dpv["med"] = fuzz.trimf(dpv.universe, [0.45, 1.07, 2.24])
dpv["alt"] = fuzz.trapmf(dpv.universe, [1.07, 2.24, 5.35, 5.35])

# Projeção (%): P10, P30 e P50 de df_aut, com universo físico a partir de 0%.
proxima_umi = ctrl.Antecedent(np.linspace(0, 41, 4101), "proxima_umi")
proxima_umi["seco"] = fuzz.trapmf(proxima_umi.universe, [0, 0, 20.17, 22.79])
proxima_umi["moderado"] = fuzz.trimf(proxima_umi.universe, [20.17, 22.79, 25.44])
proxima_umi["umido"] = fuzz.trapmf(proxima_umi.universe, [22.79, 25.44, 41, 41])

ti_normalizado = ctrl.Consequent(np.linspace(0, 1, 101), "ti")
ti_normalizado["N"] = fuzz.trimf(ti_normalizado.universe, [0, 0, 0.25])
ti_normalizado["B"] = fuzz.trimf(ti_normalizado.universe, [0, 0.25, 0.5])
ti_normalizado["M"] = fuzz.trimf(ti_normalizado.universe, [0.25, 0.5, 0.75])
ti_normalizado["A"] = fuzz.trimf(ti_normalizado.universe, [0.5, 0.75, 1])
ti_normalizado["MA"] = fuzz.trimf(ti_normalizado.universe, [0.75, 1, 1])
ti_normalizado.defuzzify_method = "centroid"

regras_dpv = [
    ctrl.Rule(proxima_umi[u] & dpv[d], ti_normalizado[t])
    for u, saidas in [
        ("seco", ["M", "A", "MA"]),
        ("moderado", ["N", "B", "M"]),
        ("umido", ["N", "N", "N"]),
    ]
    for d, t in zip(["bai", "med", "alt"], saidas)
]
inferencia_dpv = ctrl.ControlSystemSimulation(ctrl.ControlSystem(regras_dpv))


def fuzzy_dpv(umidade_projetada, dpv_kpa):
    """Retorna a intensidade pelo centroide, entre 0 e 1."""
    inferencia_dpv.input["proxima_umi"] = umidade_projetada
    inferencia_dpv.input["dpv"] = dpv_kpa
    inferencia_dpv.compute()
    return float(inferencia_dpv.output["ti"])
