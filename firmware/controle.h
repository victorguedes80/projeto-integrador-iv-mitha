#pragma once

#include <stdint.h>

// Alterar para 10 para usar o mesmo passo da simulação.
constexpr uint32_t INTERVALO_COLETA_MIN = 1;
constexpr uint32_t INTERVALO_COLETA_MS = INTERVALO_COLETA_MIN * 60UL * 1000;
constexpr uint32_t JANELA_TENDENCIA_MIN = 2 * INTERVALO_COLETA_MIN;

void iniciarControle();
void ligarBomba(unsigned long duracaoMs);
void verificarBomba();

enum class EstadoIrrigacao : uint8_t {
  NaoAvaliada, SemEstacao, SemPulso, Iniciada, Ignorada, FalhaTimer
};

struct AvaliacaoFuzzy {
  EstadoIrrigacao estado = EstadoIrrigacao::NaoAvaliada;
  float umidadeProjetada = 0;
  float dpvKpa = 0;
  float centroide = 0;
  float intensidade = 0;  // 0 a 1, depois de descontar o limiar nulo.
  uint32_t duracaoMs = 0;
  float volumeEstimadoMl = 0;
};

AvaliacaoFuzzy avaliarIrrigacao(uint32_t ms, float umidade);
