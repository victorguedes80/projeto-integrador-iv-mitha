#include "controle.h"

#include <Arduino.h>
#include "controlador_fuzzy.h"

namespace {
constexpr uint32_t JANELA_MINUTOS = 20;
constexpr uint32_t JANELA_MS = JANELA_MINUTOS * 60UL * 1000;
// Uma leitura por minuto, com espaço para as amostras antes e depois do alvo.
constexpr int TOTAL_AMOSTRAS = JANELA_MINUTOS + 2;

struct AmostraSolo {
  uint32_t ms;
  float umidade;
};

AmostraSolo historico[TOTAL_AMOSTRAS];
int proximaAmostra = 0;
int amostrasValidas = 0;

bool calcularTendencia(const AmostraSolo& atual, float& tendencia) {
  AmostraSolo maisRecente = atual;
  for (int i = 1; i <= amostrasValidas; ++i) {
    const AmostraSolo& anterior =
      historico[(proximaAmostra + TOTAL_AMOSTRAS - i) % TOTAL_AMOSTRAS];
    const uint32_t idade = atual.ms - anterior.ms;
    if (idade >= JANELA_MS) {
      // Interpola no instante exato, mesmo com atrasos no loop ou sem NTP.
      const uint32_t intervalo = maisRecente.ms - anterior.ms;
      const float fracao = static_cast<float>(idade - JANELA_MS) / intervalo;
      const float umidadeAnterior =
        anterior.umidade + fracao * (maisRecente.umidade - anterior.umidade);
      tendencia = (atual.umidade - umidadeAnterior) / JANELA_MINUTOS;
      return true;
    }
    maisRecente = anterior;
  }
  return false;
}

}  // namespace

void avaliarIrrigacao(uint32_t ms, float umidade) {
  const AmostraSolo atual{ms, umidade};
  float tendencia;
  if (calcularTendencia(atual, tendencia)) {
    const DecisaoFuzzy decisao = calcularFuzzy(umidade, tendencia);
    Serial.printf(
      "Fuzzy | Solo: %.1f %% | Tendencia: %.4f p.p./min | Centroide: %.3f min | Sugestao: %d min\n",
      umidade, tendencia, decisao.centroide, decisao.minutos
    );
  }

  historico[proximaAmostra] = atual;
  proximaAmostra = (proximaAmostra + 1) % TOTAL_AMOSTRAS;
  if (amostrasValidas < TOTAL_AMOSTRAS) {
    ++amostrasValidas;
  }
}
