#include "controlador_fuzzy.h"

#include <algorithm>
#include <cmath>

namespace {
enum Saida { NULA, CURTA, LONGA, TOTAL_SAIDAS };
constexpr double PICO_CURTA = 10.43;
constexpr double PICO_LONGA = 15.71;
constexpr double MEIA_LARGURA = PICO_LONGA - PICO_CURTA;

double limitarUnidade(double valor) {
  return std::max(0.0, std::min(1.0, valor));
}

void calcularPertinencias(double valor, double baixo, double medio, double alto,
                          double (&graus)[3]) {
  const double subida = limitarUnidade((valor - baixo) / (medio - baixo));
  const double descida = limitarUnidade((alto - valor) / (alto - medio));
  graus[0] = 1.0 - subida;
  graus[1] = std::min(subida, descida);
  graus[2] = 1.0 - descida;
}

double pertinenciaAgregada(double x, const double (&cortes)[TOTAL_SAIDAS]) {
  const double nula = limitarUnidade((4.0 - x) / 2.0);
  const double curta = limitarUnidade(1.0 - std::abs(x - PICO_CURTA) / MEIA_LARGURA);
  const double longa = limitarUnidade(1.0 - std::abs(x - PICO_LONGA) / MEIA_LARGURA);
  return std::max({std::min(cortes[NULA], nula), std::min(cortes[CURTA], curta),
                   std::min(cortes[LONGA], longa)});
}

double calcularCentroide(const double (&cortes)[TOTAL_SAIDAS]) {
  // Na sobreposição, o envelope também pode trocar de ramo onde a rampa
  // de um triângulo cruza o patamar recortado do outro.
  double pontos[] = {
    0.0, 4.0 - 2.0 * cortes[NULA], 4.0,
    PICO_CURTA - MEIA_LARGURA, PICO_CURTA, PICO_LONGA, DOSE_MAXIMA_FUZZY_ML,
    PICO_CURTA - MEIA_LARGURA * (1.0 - cortes[CURTA]),
    PICO_LONGA + MEIA_LARGURA * (1.0 - cortes[LONGA]),
    PICO_CURTA + MEIA_LARGURA * cortes[CURTA],
    PICO_CURTA + MEIA_LARGURA * cortes[LONGA],
    PICO_LONGA - MEIA_LARGURA * cortes[CURTA],
    PICO_LONGA - MEIA_LARGURA * cortes[LONGA],
    (PICO_CURTA + PICO_LONGA) / 2.0,
  };
  constexpr int total = sizeof(pontos) / sizeof(pontos[0]);
  std::sort(pontos, pontos + total);

  double area = 0.0;
  double momento = 0.0;
  double anterior = pertinenciaAgregada(pontos[0], cortes);
  for (int i = 1; i < total; ++i) {
    const double atual = pertinenciaAgregada(pontos[i], cortes);
    const double dx = pontos[i] - pontos[i - 1];
    const double areaSegmento = dx * (anterior + atual) / 2.0;
    area += areaSegmento;
    momento += pontos[i - 1] * areaSegmento + dx * dx * (anterior + 2.0 * atual) / 6.0;
    anterior = atual;
  }
  return area > 0.0 ? momento / area : 0.0;
}
}  // namespace

double calcularDpv(double temperaturaC, double umidadeAr) {
  const double saturacao = 0.6108 * std::exp(17.27 * temperaturaC / (temperaturaC + 237.3));
  return saturacao * (1.0 - umidadeAr / 100.0);
}

double calcularFuzzyDpv(double umidadeProjetada, double dpvKpa) {
  if (!std::isfinite(umidadeProjetada) || !std::isfinite(dpvKpa)) {
    return 0.0;
  }

  // Percentis da Linha 4 para o vaso.
  double solo[3];
  double dpv[3];
  calcularPertinencias(umidadeProjetada, 18.385, 20.02, 24.25, solo);
  calcularPertinencias(dpvKpa, 0.44, 1.08, 2.23, dpv);
  constexpr Saida regras[3][3] = {
    {CURTA, LONGA, LONGA},
    {NULA, CURTA, CURTA},
    {NULA, NULA, NULA},
  };

  double cortes[TOTAL_SAIDAS] = {};
  for (int s = 0; s < 3; ++s) {
    for (int d = 0; d < 3; ++d) {
      const Saida saida = regras[s][d];
      cortes[saida] = std::max(cortes[saida], std::min(solo[s], dpv[d]));
    }
  }

  return calcularCentroide(cortes);
}
