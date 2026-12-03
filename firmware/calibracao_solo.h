// Gerado por ajustar_calibracao_solo.py em 2026-12-03
// Volume da amostra: 500 mL | 11 pontos medidos
// Ponto de 660 mV extrapolado além da saturação (70.6 %)
#pragma once

static const int CAL_SOLO_N = 12;
static const uint32_t CAL_SOLO_MV[CAL_SOLO_N] = {660, 1056, 1152, 1254, 1367, 1434, 1504, 1631, 1825, 2260, 3054, 3171};   // crescente
static const float CAL_SOLO_THETA[CAL_SOLO_N] = {70.62f, 50.00f, 45.00f, 40.00f, 35.00f, 30.00f, 25.00f, 20.00f, 15.00f, 10.00f, 5.00f, 0.00f};   // umidade volumetrica (%)

// Converte a mediana em mV do AO para umidade volumetrica (%),
// por interpolacao linear entre os pontos medidos.
// Fora da faixa calibrada, satura no ponto mais proximo.
inline float umidadeVolumetrica(uint32_t mv) {
  if (mv <= CAL_SOLO_MV[0]) return CAL_SOLO_THETA[0];
  if (mv >= CAL_SOLO_MV[CAL_SOLO_N - 1]) return CAL_SOLO_THETA[CAL_SOLO_N - 1];
  for (int i = 1; i < CAL_SOLO_N; i++) {
    if (mv <= CAL_SOLO_MV[i]) {
      float t = (float)(mv - CAL_SOLO_MV[i - 1]) / (CAL_SOLO_MV[i] - CAL_SOLO_MV[i - 1]);
      return CAL_SOLO_THETA[i - 1] + t * (CAL_SOLO_THETA[i] - CAL_SOLO_THETA[i - 1]);
    }
  }
  return CAL_SOLO_THETA[CAL_SOLO_N - 1];
}
