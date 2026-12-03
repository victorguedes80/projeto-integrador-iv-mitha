"""Ajusta a curva do sensor de umidade do solo: mV (AO) -> umidade volumétrica (%).

Entrada: CSV com as colunas
    agua_total_ml  água acumulada adicionada à amostra até aquela etapa (0 = solo seco)
    mv             mediana do comando "C" do firmware naquela etapa

Uso (da raiz do repositório):
    python src/data/calibracao/ajustar_calibracao_solo.py \
        --csv data/calibracao/calibracao_solo.csv --volume-solo 500 \
        --saida-h firmware/calibracao_solo.h

Saídas:
    calibracao_solo.png       gráfico com os pontos e as curvas (na pasta do CSV)
    calibracao_solo.h         código C++ para o firmware (tabela + interpolação),
                              no caminho de --saida-h ou, sem ele, na pasta do CSV
"""
import argparse
from datetime import date
from pathlib import Path

import numpy as np
import pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--csv", required=True, type=Path)
    ap.add_argument("--volume-solo", required=True, type=float,
                    help="volume da amostra de solo seco, em mL")
    ap.add_argument("--extrapolar-ate-mv", type=float, default=None,
                    help="estende a curva abaixo do último ponto medido (solo além da "
                         "saturação) até este mV, com a inclinação dos dois últimos pontos")
    ap.add_argument("--saida-h", type=Path, default=None,
                    help="onde gravar o calibracao_solo.h (padrão: pasta do CSV)")
    args = ap.parse_args()

    # Aceita CSV salvo pelo Excel/LibreOffice em português: separador ";"
    # e vírgula decimal, além do formato padrão (",", ponto decimal)
    d = pd.read_csv(args.csv, sep=None, engine="python", dtype=str)
    d.columns = [c.strip() for c in d.columns]
    for col in ("agua_total_ml", "mv"):
        d[col] = pd.to_numeric(d[col].str.strip().str.replace(",", ".", regex=False), errors="coerce")
    d = d.dropna(subset=["agua_total_ml", "mv"])
    d["theta"] = d.agua_total_ml / args.volume_solo * 100
    # Etapas repetidas com a mesma água viram uma média
    d = d.groupby("theta", as_index=False).mv.mean().sort_values("mv")

    if len(d) < 4:
        raise SystemExit("Meça pelo menos 4 etapas (de preferência 6 a 10).")

    mv, theta = d.mv.to_numpy(), d.theta.to_numpy()
    # No sensor resistivo, mais mV = solo mais seco: theta deve cair quando mV sobe
    if np.any(np.diff(theta) > 0):
        print("AVISO: a curva não é monotônica (umidade subiu com mV maior).")
        print("       Refaça as etapas fora da tendência antes de usar no firmware.")

    # Extensão além da saturação: o solo não retém mais água nos poros, mas o
    # sensor continua respondendo à água livre. A extrapolação mantém a
    # inclinação do último trecho medido para a leitura seguir aumentando.
    mv_ext = theta_ext = None
    if args.extrapolar_ate_mv is not None:
        if args.extrapolar_ate_mv >= mv[0]:
            raise SystemExit("--extrapolar-ate-mv deve ser menor que o menor mV medido "
                             f"({mv[0]:.0f} mV).")
        inclinacao = (theta[1] - theta[0]) / (mv[1] - mv[0])   # % por mV (negativa)
        mv_ext = args.extrapolar_ate_mv
        theta_ext = theta[0] + inclinacao * (mv_ext - mv[0])
        print(f"Extrapolação: {mv_ext:.0f} mV -> {theta_ext:.1f} % "
              f"({-inclinacao * 100:.2f} % a cada 100 mV)")

    coef = np.polyfit(mv, theta, 2)
    pred = np.polyval(coef, mv)
    r2 = 1 - np.sum((theta - pred) ** 2) / np.sum((theta - theta.mean()) ** 2)
    print(f"Pontos: {len(d)} | faixa {mv.min():.0f}-{mv.max():.0f} mV | "
          f"umidade {theta.min():.1f}-{theta.max():.1f} %")
    print(f"Polinômio de 2º grau (só para comparação): R² = {r2:.3f}")

    # Gráfico
    xs = np.linspace(mv.min(), mv.max(), 200)
    fig, ax = plt.subplots(figsize=(7, 4.5))
    ax.plot(mv, theta, "o-", label="Pontos medidos (usados no firmware)")
    if mv_ext is not None:
        ax.plot([mv_ext, mv[0]], [theta_ext, theta[0]], ":", color="C0")
        ax.plot([mv_ext], [theta_ext], "o", color="C0", mfc="white",
                label="Extrapolação além da saturação")
        ax.axhline(theta[0], color="gray", lw=.8, ls="--")
        ax.annotate("saturação medida", (mv[-1], theta[0]), xytext=(0, 4),
                    textcoords="offset points", ha="right", fontsize=8, color="gray")
    ax.plot(xs, np.polyval(coef, xs), "--", label=f"Polinômio 2º grau (R²={r2:.3f})")
    ax.set(xlabel="Saída AO do sensor (mV)", ylabel="Umidade volumétrica (%)",
           title="Calibração do sensor de umidade do solo")
    ax.grid(alpha=.3); ax.legend()
    fig.tight_layout(); fig.savefig(args.csv.with_name("calibracao_solo.png"), dpi=150)

    # Código C++ (o ponto extrapolado entra na tabela antes dos medidos)
    if mv_ext is not None:
        mv, theta = np.r_[mv_ext, mv], np.r_[theta_ext, theta]
    linhas = ", ".join(f"{v:.0f}" for v in mv)
    thetas = ", ".join(f"{v:.2f}f" for v in theta)
    cpp = f"""// Gerado por ajustar_calibracao_solo.py em {date.today()}
// Volume da amostra: {args.volume_solo:.0f} mL | {len(d)} pontos medidos
// {"Ponto de " + f"{mv_ext:.0f} mV extrapolado além da saturação (" + f"{theta_ext:.1f} %)" if mv_ext is not None else "Sem extrapolação"}
#pragma once

static const int CAL_SOLO_N = {len(mv)};
static const uint32_t CAL_SOLO_MV[CAL_SOLO_N] = {{{linhas}}};   // crescente
static const float CAL_SOLO_THETA[CAL_SOLO_N] = {{{thetas}}};   // umidade volumetrica (%)

// Converte a mediana em mV do AO para umidade volumetrica (%),
// por interpolacao linear entre os pontos medidos.
// Fora da faixa calibrada, satura no ponto mais proximo.
inline float umidadeVolumetrica(uint32_t mv) {{
  if (mv <= CAL_SOLO_MV[0]) return CAL_SOLO_THETA[0];
  if (mv >= CAL_SOLO_MV[CAL_SOLO_N - 1]) return CAL_SOLO_THETA[CAL_SOLO_N - 1];
  for (int i = 1; i < CAL_SOLO_N; i++) {{
    if (mv <= CAL_SOLO_MV[i]) {{
      float t = (float)(mv - CAL_SOLO_MV[i - 1]) / (CAL_SOLO_MV[i] - CAL_SOLO_MV[i - 1]);
      return CAL_SOLO_THETA[i - 1] + t * (CAL_SOLO_THETA[i] - CAL_SOLO_THETA[i - 1]);
    }}
  }}
  return CAL_SOLO_THETA[CAL_SOLO_N - 1];
}}
"""
    saida_h = args.saida_h or args.csv.with_name("calibracao_solo.h")
    saida_h.write_text(cpp)
    print(f"Gerados: {args.csv.with_name('calibracao_solo.png')} e {saida_h}")


if __name__ == "__main__":
    main()
