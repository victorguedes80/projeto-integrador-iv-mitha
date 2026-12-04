#pragma once

#include <stdint.h>

// Alterar para 10 para usar o mesmo passo da simulação.
constexpr uint32_t INTERVALO_COLETA_MIN = 1;
constexpr uint32_t INTERVALO_COLETA_MS = INTERVALO_COLETA_MIN * 60UL * 1000;
constexpr uint32_t JANELA_TENDENCIA_MIN = 2 * INTERVALO_COLETA_MIN;

// Bloqueio por chuva: com o sensor de chuva molhado, o fuzzy continua
// avaliando, mas nao liga a bomba. Use false para desativar.
constexpr bool BLOQUEAR_IRRIGACAO_COM_CHUVA = true;
// Molhamento (0-100 %) a partir do qual conta como chuva (o app usa o mesmo valor).
constexpr float CHUVA_LIMIAR_PCT = 30.0f;
// Tempo que o bloqueio continua depois da ultima leitura com chuva.
constexpr uint32_t CHUVA_ESPERA_MIN = 60;

void iniciarControle();
void ligarBomba(unsigned long duracaoMs);
void verificarBomba();

// Pausa remota (comando do app pelo MQTT): sem irrigacao automatica
// ate o instante Unix informado. 0 retoma o fuzzy. Fica salva na flash.
void definirPausa(uint32_t ateUnix);

enum class EstadoIrrigacao : uint8_t {
  NaoAvaliada, SemEstacao, SemPulso, Iniciada, Ignorada, FalhaTimer, Pausada, Chuva
};

struct AvaliacaoFuzzy {
  EstadoIrrigacao estado = EstadoIrrigacao::NaoAvaliada;
  float umidadeProjetada = 0;
  float dpvKpa = 0;
  float centroide = 0;
  float intensidade = 0;  // 0 a 1, depois de descontar o limiar nulo.
  uint32_t duracaoMs = 0;
  float volumeEstimadoMl = 0;
  uint32_t pausaAte = 0;       // pausa remota em vigor na coleta (0 = nenhuma)
  bool bloqueioChuva = false;  // chuva detectada ha menos de CHUVA_ESPERA_MIN
};

AvaliacaoFuzzy avaliarIrrigacao(uint32_t ms, float umidade, float chuvaPct);
