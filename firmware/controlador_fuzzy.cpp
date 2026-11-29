#include "controlador_fuzzy.h"

#include <Fuzzy.h>
#include <algorithm>
#include <cmath>

namespace {
enum Saida { DESLIGADA, CURTA, LONGA };

// Reproduz a interpolação entre amostras do universo do scikit-fuzzy.
void calcularPertinencias(FuzzySet (&conjuntos)[3], double entrada,
                          double minimo, double maximo, int pontos) {
  const double valor = std::max(minimo, std::min(maximo, entrada));
  const double passo = (maximo - minimo) / (pontos - 1);
  const int indice = std::min(static_cast<int>((valor - minimo) / passo), pontos - 2);
  const double esquerda = minimo + indice * passo;
  const double direita = esquerda + passo;
  const float fracao = static_cast<float>((valor - esquerda) / passo);

  for (FuzzySet& conjunto : conjuntos) {
    conjunto.calculatePertinence(esquerda);
    const float inicial = conjunto.getPertinence();
    conjunto.calculatePertinence(direita);
    const float final = conjunto.getPertinence();
    conjunto.reset();
    conjunto.setPertinence(inicial + fracao * (final - inicial));
  }
}

struct ControladorFuzzy {
  FuzzyOutput tempo{1};

  // Mesmos pontos de src/scripts/controladores.py.
  FuzzySet erros[3] = {
    {-10.0f, -10.0f, -1.60f, 0.0f},  // excesso
    {-1.60f, 0.0f, 3.0f, 5.07f},    // transição
    {0.0f, 3.0f, 27.0f, 27.0f},     // déficit
  };
  FuzzySet tendencias[3] = {
    {-0.18050f, -0.18050f, -0.010f, 0.0f},  // diminuindo
    {-0.010f, 0.0f, 0.0f, 0.009f},          // estável
    {0.0f, 0.009f, 0.8720f, 0.8720f},       // aumentando
  };
  FuzzySet tempos[3] = {
    {0.0f, 0.0f, 0.0f, 10.0f},
    {0.0f, 10.0f, 10.0f, 20.0f},
    // eFLL 1.5.1 soma massa de singleton no extremo de um triângulo
    // com B = C = D. Um platô de um ULP preserva a rampa e evita isso.
    {10.0f, std::nextafter(30.0f, 0.0f), 30.0f, 30.0f},
  };

  FuzzyRuleAntecedent antecedentes[9];
  FuzzyRuleConsequent consequentes[3];
  FuzzyRule regras[9];

  ControladorFuzzy() {
    for (int i = 0; i < 3; ++i) {
      tempo.addFuzzySet(&tempos[i]);
      consequentes[i].addOutput(&tempos[i]);
    }

    constexpr Saida saidas[3][3] = {
      {DESLIGADA, DESLIGADA, DESLIGADA},
      {DESLIGADA, DESLIGADA, DESLIGADA},
      {LONGA, LONGA, CURTA},
    };
    for (int e = 0; e < 3; ++e) {
      for (int d = 0; d < 3; ++d) {
        int i = e * 3 + d;
        antecedentes[i].joinWithAND(&erros[e], &tendencias[d]);
        regras[i] = FuzzyRule(i + 1, &antecedentes[i], &consequentes[saidas[e][d]]);
      }
    }
  }

  float centroide(float umidade, float dh20min) {
    calcularPertinencias(erros, 27.0 - umidade, -10.0, 27.0, 4701);
    calcularPertinencias(tendencias, dh20min, -0.18050, 0.8720, 3196);
    tempo.resetFuzzySets();
    for (FuzzyRule& regra : regras) {
      regra.evaluateExpression();
    }
    tempo.truncate();
    return tempo.getCrispOutput();
  }
};
}  // namespace

DecisaoFuzzy calcularFuzzy(float umidade, float dh20min) {
  if (!std::isfinite(umidade) || !std::isfinite(dh20min)) {
    return {0.0f, 0};
  }

  static ControladorFuzzy controlador;
  const float centroide = controlador.centroide(umidade, dh20min);

  if (centroide <= 5.0f) {
    return {centroide, 0};
  }
  if (centroide <= 20.0f) {
    return {centroide, 10};
  }
  return {centroide, 30};
}
