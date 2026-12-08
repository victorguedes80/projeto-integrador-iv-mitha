#pragma once

#include <cmath>
#include <cstddef>
#include <limits>

namespace calibracaoBomba {
struct Ponto {
  unsigned long duracaoMs;
  double volumeMl;
};

// Volume líquido com tara de 12 g. O valor de 3.000 ms é a média de seis pulsos.
// Os ensaios de 830, 910, 1.100 e 1.500 ms ficaram fora do ajuste para validar a curva.
constexpr Ponto CURVA[] = {
  {300, 1.0},
  {500, 4.0},
  {670, 7.0},
  {1000, 14.0},
  {2000, 32.0},
  {3000, 51.0},
};
constexpr std::size_t N_PONTOS = sizeof(CURVA) / sizeof(CURVA[0]);
constexpr Ponto MINIMO = CURVA[0];
constexpr Ponto MAXIMO = CURVA[N_PONTOS - 1];

inline double interpolar(double valor, double x0, double x1, double y0, double y1) {
  return y0 + (valor - x0) * (y1 - y0) / (x1 - x0);
}

inline double estimarVolumeMl(unsigned long duracaoMs) {
  if (duracaoMs == 0) {
    return 0.0;
  }
  if (duracaoMs < MINIMO.duracaoMs || duracaoMs > MAXIMO.duracaoMs) {
    return std::numeric_limits<double>::quiet_NaN();
  }
  for (std::size_t i = 1; i < N_PONTOS; ++i) {
    const Ponto& inicio = CURVA[i - 1];
    const Ponto& fim = CURVA[i];
    if (duracaoMs <= fim.duracaoMs) {
      return interpolar(duracaoMs, inicio.duracaoMs, fim.duracaoMs, inicio.volumeMl, fim.volumeMl);
    }
  }
  return MAXIMO.volumeMl;
}

inline unsigned long calcularDuracaoMs(double volumeMl) {
  // Pedidos fora da faixa medida não geram pulso automático.
  if (!(volumeMl >= MINIMO.volumeMl && volumeMl <= MAXIMO.volumeMl)) {
    return 0;
  }
  for (std::size_t i = 1; i < N_PONTOS; ++i) {
    const Ponto& inicio = CURVA[i - 1];
    const Ponto& fim = CURVA[i];
    if (volumeMl <= fim.volumeMl) {
      const double ms = interpolar(volumeMl, inicio.volumeMl, fim.volumeMl,
                                   inicio.duracaoMs, fim.duracaoMs);
      return static_cast<unsigned long>(std::lround(ms));
    }
  }
  return MAXIMO.duracaoMs;
}
constexpr double DOSE_MINIMA_AUTOMATICA_ML = 4.0;
static_assert(CURVA[1].volumeMl == DOSE_MINIMA_AUTOMATICA_ML && CURVA[1].duracaoMs == 500,
              "O piso automatico deve coincidir com o pulso medido de 500 ms");

inline unsigned long calcularPulsoAutomaticoMs(double doseMl) {
  return doseMl >= DOSE_MINIMA_AUTOMATICA_ML ? calcularDuracaoMs(doseMl) : 0;
}
}  // namespace calibracaoBomba
