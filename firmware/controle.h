#pragma once

#include <stdint.h>

// Coleta de solo e chuva a cada minuto durante os testes.
constexpr uint32_t INTERVALO_COLETA_MIN = 1;
constexpr uint32_t INTERVALO_COLETA_MS = INTERVALO_COLETA_MIN * 60UL * 1000;
constexpr uint32_t JANELA_TENDENCIA_MIN = 2 * INTERVALO_COLETA_MIN;

// Use false para desativar o Fuzzy DPV durante o teste manual da bomba.
constexpr bool FUZZY_ATIVO = true;

// Bloqueio por chuva para os dois controladores automaticos.
constexpr bool BLOQUEAR_IRRIGACAO_COM_CHUVA = true;
// Molhamento (0-100 %) a partir do qual conta como chuva (o app usa o mesmo valor).
constexpr float CHUVA_LIMIAR_PCT = 30.0f;
// Tempo que o bloqueio continua depois da ultima leitura com chuva.
constexpr uint32_t CHUVA_ESPERA_MIN = 60;

void iniciarControle();
void ligarBomba(unsigned long duracaoMs);
void verificarBomba();

// Pausa remota (comando do app pelo MQTT): sem irrigacao automatica
// ate o instante Unix informado. 0 retoma o controle. Fica salva na flash.
void definirPausa(uint32_t ateUnix);
void definirLimiteDiario(uint32_t limiteMl);  // 0 = sem limite

// Irrigacao manual pedida pelo app (MQTT): liga a bomba na hora, sem olhar a
// pausa, a chuva nem as esperas do controle automatico. Continua respeitando o
// limite diario configurado e o tempo maximo do pulso (BOMBA_MAX_MS).
void irrigarManual(float doseMl);

// Resultado da ultima irrigacao manual, enviado uma vez na proxima leitura.
struct IrrigacaoManual {
  uint32_t ts = 0;               // instante Unix do pedido (0 = nenhuma pendente)
  float doseMl = 0;
  uint32_t duracaoMs = 0;
  const char* estado = nullptr;  // "iniciada", "bloqueio_diario" ou "falha"
};

enum class EstadoIrrigacao : uint8_t {
  NaoAvaliada, SemPulso, Iniciada, Ignorada, FalhaTimer, Pausada, Chuva, EsperaInicial, EsperaPosPulso, BloqueioDiario
};

struct AvaliacaoFuzzy {
  EstadoIrrigacao estado = EstadoIrrigacao::NaoAvaliada;
  bool baseline = false;
  float umidadeProjetada = 0;
  float dpvKpa = 0;
  float doseSolicitadaMl = 0;
  float centroide = 0;  // Centroide normalizado para a telemetria legada.
  float intensidade = 0;  // 0 a 1, zero para doses abaixo do mínimo automático.
  uint32_t duracaoMs = 0;
  float volumeEstimadoMl = 0;
  uint32_t pausaAte = 0;       // pausa remota em vigor na coleta (0 = nenhuma)
  bool bloqueioChuva = false;  // chuva detectada ha menos de CHUVA_ESPERA_MIN
  IrrigacaoManual manual;      // irrigacao manual feita desde a leitura anterior
};

AvaliacaoFuzzy avaliarIrrigacao(uint32_t ms, float umidade, float chuvaPct);
