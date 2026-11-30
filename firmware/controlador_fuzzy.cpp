#include "controlador_fuzzy.h"

#include <algorithm>
#include <cmath>

namespace {
enum Saida { NULA, BAIXA, MODERADA, ALTA, MUITO_ALTA, TOTAL_SAIDAS };

constexpr double PASSO_SAIDA = 0.25;
constexpr double LIMIAR_NULO = 0.125;
constexpr int PONTOS_SAIDA = 101;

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
  double agregada = 0.0;
  for (int i = 0; i < TOTAL_SAIDAS; ++i) {
    const double pertinencia = 1.0 - std::abs(x - i * PASSO_SAIDA) / PASSO_SAIDA;
    agregada = std::max(agregada, std::min(cortes[i], pertinencia));
  }
  return agregada;
}

double calcularCentroide(const double (&cortes)[TOTAL_SAIDAS]) {
  // Mesma malha do scikit-fuzzy, acrescida das interseções com cada corte.
  double pontos[PONTOS_SAIDA + 2 * TOTAL_SAIDAS];
  int total = 0;
  for (int i = 0; i < PONTOS_SAIDA; ++i) {
    pontos[total++] = static_cast<double>(i) / (PONTOS_SAIDA - 1);
  }
  for (int i = 0; i < TOTAL_SAIDAS; ++i) {
    if (cortes[i] > 0.0 && cortes[i] < 1.0) {
      const double pico = i * PASSO_SAIDA;
      const double largura = (1.0 - cortes[i]) * PASSO_SAIDA;
      if (i != NULA) {
        pontos[total++] = pico - largura;
      }
      if (i != MUITO_ALTA) {
        pontos[total++] = pico + largura;
      }
    }
  }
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

DecisaoFuzzy calcularFuzzyDpv(double umidadeProjetada, double dpvKpa) {
  if (!std::isfinite(umidadeProjetada) || !std::isfinite(dpvKpa)) {
    return {0.0, 0.0};
  }

  // Mesmas funções de pertinência e regras de src/scripts/controladores.py.
  double solo[3];
  double dpv[3];
  calcularPertinencias(umidadeProjetada, 20.17, 22.79, 25.44, solo);
  calcularPertinencias(dpvKpa, 0.45, 1.07, 2.24, dpv);
  constexpr Saida regras[3][3] = {
    {MODERADA, ALTA, MUITO_ALTA},
    {NULA, BAIXA, MODERADA},
    {NULA, NULA, NULA},
  };

  double cortes[TOTAL_SAIDAS] = {};
  for (int s = 0; s < 3; ++s) {
    for (int d = 0; d < 3; ++d) {
      const Saida saida = regras[s][d];
      cortes[saida] = std::max(cortes[saida], std::min(solo[s], dpv[d]));
    }
  }

  const double centroide = calcularCentroide(cortes);
  const double intensidade = limitarUnidade((centroide - LIMIAR_NULO) / (1.0 - LIMIAR_NULO));
  return {centroide, intensidade};
}
