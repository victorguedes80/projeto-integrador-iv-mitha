#include "controle.h"

#include <Arduino.h>
#include <Preferences.h>
#include <driver/gpio.h>
#include <esp_timer.h>
#include <freertos/semphr.h>
#include <algorithm>
#include <cmath>
#include "calibracao_bomba.h"
#include "controlador_fuzzy.h"
#include "relogio.h"
#include "servidor.h"

namespace {
// Bomba: GPIO 23 -> IN do modulo rele
#define BOMBA_PIN 23

// Define a polaridade do rele. Use false para um modulo ativo em LOW.
const bool BOMBA_ATIVA_EM_HIGH = true;

// Tempo maximo que a bomba pode ficar ligada de uma vez
// (seguranca: evita alagar o vaso se algo travar)
const unsigned long BOMBA_MAX_MS = 10UL * 1000;

// O loop, o Monitor Serial e o timer rodam em tarefas diferentes.
SemaphoreHandle_t mutexBomba = nullptr;
esp_timer_handle_t timerBomba = nullptr;
int64_t fimPulsoUs = 0;
int64_t ultimoComandoManualUs = -1;

// Escreve no pino respeitando o nivel de acionamento do modulo
void escreverBomba(bool ligar) {
  digitalWrite(BOMBA_PIN, (ligar == BOMBA_ATIVA_EM_HIGH) ? HIGH : LOW);
}

bool pulsoVencido() {
  return fimPulsoUs != 0 && esp_timer_get_time() >= fimPulsoUs;
}

void desligarNoPrazo(void*) {
  xSemaphoreTake(mutexBomba, portMAX_DELAY);
  // Um alarme anterior pode chegar depois de um comando manual rearmar o timer.
  if (pulsoVencido()) {
    escreverBomba(false);
  }
  xSemaphoreGive(mutexBomba);
}

enum class ResultadoPulso { Ligado, Desligado, Ignorado, Falha };

ResultadoPulso acionarBomba(unsigned long duracaoMs, bool automatico, int64_t inicioAvaliacaoUs) {
  if (mutexBomba == nullptr || timerBomba == nullptr) {
    return ResultadoPulso::Falha;
  }

  xSemaphoreTake(mutexBomba, portMAX_DELAY);
  const int64_t agoraUs = esp_timer_get_time();
  if (automatico && (fimPulsoUs > agoraUs || ultimoComandoManualUs >= inicioAvaliacaoUs)) {
    xSemaphoreGive(mutexBomba);
    return ResultadoPulso::Ignorado;
  }
  if (!automatico) {
    ultimoComandoManualUs = agoraUs;
  }

  esp_timer_stop(timerBomba);
  fimPulsoUs = 0;
  ResultadoPulso resultado = ResultadoPulso::Desligado;
  if (duracaoMs > 0) {
    const uint64_t duracaoUs = std::min(duracaoMs, BOMBA_MAX_MS) * 1000ULL;
    const int64_t fimUs = esp_timer_get_time() + duracaoUs;
    resultado = ResultadoPulso::Falha;
    if (esp_timer_start_once(timerBomba, duracaoUs) == ESP_OK && esp_timer_get_time() < fimUs) {
      fimPulsoUs = fimUs;
      resultado = ResultadoPulso::Ligado;
    }
  }
  escreverBomba(resultado == ResultadoPulso::Ligado);
  xSemaphoreGive(mutexBomba);
  return resultado;
}

// ---------------------------------------------------------------- bloqueios
// Pausa remota: instante Unix ate quando o controle automatico fica pausado.
// Lida e escrita so na tarefa do loop (callback MQTT e coletas).
uint32_t pausaAteUnix = 0;
Preferences preferencias;

// Ultima leitura com chuva, em millis().
bool houveChuva = false;
uint32_t ultimaChuvaMs = 0;
constexpr uint32_t CHUVA_ESPERA_MS = CHUVA_ESPERA_MIN * 60UL * 1000;

bool pausaEmVigor() {
  if (pausaAteUnix == 0) {
    return false;
  }
  const uint32_t agora = obterUnix();
  // Sem relogio valido nao da para saber se a pausa venceu: continua pausado.
  return agora == 0 || agora < pausaAteUnix;
}

bool atualizarBloqueioChuva(uint32_t ms, float chuvaPct) {
  if (!BLOQUEAR_IRRIGACAO_COM_CHUVA) {
    return false;
  }
  if (chuvaPct >= CHUVA_LIMIAR_PCT) {
    houveChuva = true;
    ultimaChuvaMs = ms;
  }
  return houveChuva && ms - ultimaChuvaMs < CHUVA_ESPERA_MS;
}

constexpr uint32_t JANELA_MS = JANELA_TENDENCIA_MIN * 60UL * 1000;
// Converte uma dose em litros na linha de 105 m² para mL na parcela de 150 cm².
constexpr double ML_PARCELA_POR_L_LINHA = (0.015 / 105.0) * 1000.0;
constexpr double DOSE_MAXIMA_ML = 86.0 * ML_PARCELA_POR_L_LINHA;
static_assert(DOSE_MAXIMA_ML >= calibracaoBomba::MINIMO.volumeMl &&
              DOSE_MAXIMA_ML <= calibracaoBomba::MAXIMO.volumeMl,
              "A dose maxima deve estar na faixa calibrada");
static_assert(calibracaoBomba::MAXIMO.duracaoMs <= BOMBA_MAX_MS,
              "A curva calibrada deve caber no limite de tempo da bomba");

// Use true para reativar o fallback quando não houver amostra da estação.
constexpr bool BASELINE_ATIVO = false;
constexpr unsigned long PULSO_BASELINE_MS = 1000;
static_assert(PULSO_BASELINE_MS >= calibracaoBomba::MINIMO.duracaoMs &&
              PULSO_BASELINE_MS <= calibracaoBomba::MAXIMO.duracaoMs,
              "O pulso do baseline deve estar na faixa calibrada");

// A demanda da histerese persiste entre coletas, mesmo com a bomba desligada
// pelo temporizador no fim de cada pulso.
bool baselineAberto = false;

// Dois passos de histórico, com espaço para interpolar entre coletas.
constexpr int TOTAL_AMOSTRAS = JANELA_TENDENCIA_MIN / INTERVALO_COLETA_MIN + 2;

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
      tendencia = (atual.umidade - umidadeAnterior) / JANELA_TENDENCIA_MIN;
      return true;
    }
    maisRecente = anterior;
  }
  return false;
}

const char* aplicarPulsoAutomatico(AvaliacaoFuzzy& avaliacao, unsigned long duracaoMs,
                                  bool pausada, bool chuva, int64_t inicioAvaliacaoUs) {
  avaliacao.estado = EstadoIrrigacao::SemPulso;
  if (duracaoMs > 0 && pausada) {
    avaliacao.estado = EstadoIrrigacao::Pausada;
    return "Pulso bloqueado (irrigacao pausada pelo app)";
  } else if (duracaoMs > 0 && chuva) {
    avaliacao.estado = EstadoIrrigacao::Chuva;
    return "Pulso bloqueado (chuva detectada)";
  } else if (duracaoMs > 0) {
    const ResultadoPulso resultado = acionarBomba(duracaoMs, true, inicioAvaliacaoUs);
    if (resultado == ResultadoPulso::Ligado) {
      avaliacao.estado = EstadoIrrigacao::Iniciada;
      avaliacao.duracaoMs = duracaoMs;
      avaliacao.volumeEstimadoMl = calibracaoBomba::estimarVolumeMl(duracaoMs);
      return "Pulso automatico iniciado";
    } else if (resultado == ResultadoPulso::Ignorado) {
      avaliacao.estado = EstadoIrrigacao::Ignorada;
      return "Pulso ignorado (bomba ocupada ou comando manual)";
    } else {
      avaliacao.estado = EstadoIrrigacao::FalhaTimer;
      return "Falha ao programar o temporizador";
    }
  }
  return "Sem pulso automatico";
}

void aplicarIrrigacaoFuzzy(AvaliacaoFuzzy& avaliacao, float umidade, float tendencia,
                          double dpv, uint32_t idadeEstacaoMs, bool pausada, bool chuva,
                          int64_t inicioAvaliacaoUs) {
  const double projetada = umidade + static_cast<double>(tendencia) * INTERVALO_COLETA_MIN;
  const DecisaoFuzzy decisao = calcularFuzzyDpv(projetada, dpv);
  const double doseMl = DOSE_MAXIMA_ML * decisao.intensidade;
  const unsigned long duracaoMs = calibracaoBomba::calcularDuracaoMs(doseMl);
  avaliacao.umidadeProjetada = projetada;
  avaliacao.dpvKpa = dpv;
  avaliacao.centroide = decisao.centroide;
  avaliacao.intensidade = decisao.intensidade;
  const char* acao = aplicarPulsoAutomatico(avaliacao, duracaoMs, pausada, chuva, inicioAvaliacaoUs);
  if (doseMl > 0.0 && duracaoMs == 0) {
    acao = "Sem pulso (dose abaixo da faixa calibrada)";
  }
  Serial.printf(
    "Fuzzy DPV | Solo: %.1f %% | Projetada: %.2f %% | DPV: %.3f kPa | "
    "Ultima consulta valida ha %lu s | Centroide: %.4f | Intensidade: %.2f %% | "
    "Dose solicitada: %.2f mL | Pulso aplicado: %lu ms | Volume estimado: %.2f mL | %s\n",
    umidade, projetada, dpv, static_cast<unsigned long>(idadeEstacaoMs / 1000),
    decisao.centroide, 100.0 * decisao.intensidade, doseMl,
    static_cast<unsigned long>(avaliacao.duracaoMs), avaliacao.volumeEstimadoMl, acao
  );
}

}  // namespace

// Comando manual: substitui o pulso em andamento ou desliga com B0.
void ligarBomba(unsigned long duracaoMs) {
  const ResultadoPulso resultado = acionarBomba(duracaoMs, false, 0);
  if (resultado == ResultadoPulso::Ligado) {
    const unsigned long msAplicados = std::min(duracaoMs, BOMBA_MAX_MS);
    const double volumeMl = calibracaoBomba::estimarVolumeMl(msAplicados);
    if (std::isfinite(volumeMl)) {
      Serial.printf("Bomba LIGADA (manual) por %lu ms | Volume estimado: %.2f mL\n",
                    msAplicados, volumeMl);
    } else {
      Serial.printf("Bomba LIGADA (manual) por %lu ms | Fora da faixa calibrada\n", msAplicados);
    }
  } else if (resultado == ResultadoPulso::Desligado) {
    Serial.println("Bomba DESLIGADA (manual)");
  } else {
    Serial.println("Bomba DESLIGADA (falha no temporizador)");
  }
}

void verificarBomba() {
  if (mutexBomba == nullptr) {
    return;
  }
  xSemaphoreTake(mutexBomba, portMAX_DELAY);
  const bool vencido = pulsoVencido();
  if (vencido) {
    escreverBomba(false);
    fimPulsoUs = 0;
  }
  xSemaphoreGive(mutexBomba);
  if (vencido) {
    Serial.println("Bomba DESLIGADA (fim do pulso)");
  }
}

void definirPausa(uint32_t ateUnix) {
  if (ateUnix == pausaAteUnix) {
    return;  // o broker reenvia o comando retido a cada conexao
  }
  const bool estavaPausada = pausaEmVigor();
  pausaAteUnix = ateUnix;
  preferencias.putUInt("pausa_ate", pausaAteUnix);

  if (pausaEmVigor()) {
    Serial.printf("Irrigacao automatica PAUSADA ate %lu (Unix)\n", static_cast<unsigned long>(pausaAteUnix));
    if (!estavaPausada) {
      // Interrompe um pulso automatico em andamento.
      acionarBomba(0, false, 0);
    }
  } else {
    Serial.println("Irrigacao automatica RETOMADA");
  }
}

void iniciarControle() {
  // Carrega o nivel desligado antes de habilitar a saida.
  gpio_set_level(static_cast<gpio_num_t>(BOMBA_PIN), BOMBA_ATIVA_EM_HIGH ? 0 : 1);
  pinMode(BOMBA_PIN, OUTPUT);
  mutexBomba = xSemaphoreCreateMutex();
  if (mutexBomba != nullptr) {
    esp_timer_create_args_t config{};
    config.callback = desligarNoPrazo;
    config.name = "bomba";
    esp_timer_create(&config, &timerBomba);
  }

  // A pausa sobrevive a reinicios; o comando retido no broker a confirma depois.
  preferencias.begin("mitha", false);
  pausaAteUnix = preferencias.getUInt("pausa_ate", 0);
  if (pausaAteUnix != 0) {
    Serial.printf("Pausa remota salva: ate %lu (Unix)\n", static_cast<unsigned long>(pausaAteUnix));
  }
}

AvaliacaoFuzzy avaliarIrrigacao(uint32_t ms, float umidade, float chuvaPct) {
  const int64_t inicioAvaliacaoUs = esp_timer_get_time();
  const bool pausada = pausaEmVigor();
  const bool chuva = atualizarBloqueioChuva(ms, chuvaPct);
  AvaliacaoFuzzy avaliacao;
  avaliacao.pausaAte = pausada ? pausaAteUnix : 0;
  avaliacao.bloqueioChuva = chuva;
  if (!std::isfinite(umidade) || umidade < 0.0f || umidade > 100.0f) {
    baselineAberto = false;
    Serial.println("Irrigacao | Sem leitura valida do solo | Sem pulso automatico");
    return avaliacao;
  }

  const AmostraSolo atual{ms, umidade};
  float temperatura;
  float umidadeAr;
  uint32_t idadeEstacaoMs;
  // O servidor só substitui a amostra em memória quando uma consulta é válida.
  if (obterUltimaLeituraEstacao(temperatura, umidadeAr, idadeEstacaoMs)) {
    baselineAberto = false;
    float tendencia;
    if (FUZZY_ATIVO && calcularTendencia(atual, tendencia)) {
      aplicarIrrigacaoFuzzy(avaliacao, umidade, tendencia, calcularDpv(temperatura, umidadeAr),
                            idadeEstacaoMs, pausada, chuva, inicioAvaliacaoUs);
    }
  } else if (BASELINE_ATIVO) {
    avaliacao.baseline = true;
    const bool pedeAgua = umidade <= 24.0f || (umidade < 27.0f && baselineAberto);
    const unsigned long duracaoMs = pedeAgua ? PULSO_BASELINE_MS : 0;
    const char* acao = aplicarPulsoAutomatico(avaliacao, duracaoMs, pausada, chuva, inicioAvaliacaoUs);
    baselineAberto = pedeAgua && !pausada && !chuva;
    Serial.printf("Baseline | Sem amostra da estacao | Solo: %.1f %% | Pulso aplicado: %lu ms | %s\n",
                  umidade, static_cast<unsigned long>(avaliacao.duracaoMs), acao);
  } else {
    Serial.println("Irrigacao | Sem amostra da estacao | Sem pulso automatico");
  }

  historico[proximaAmostra] = atual;
  proximaAmostra = (proximaAmostra + 1) % TOTAL_AMOSTRAS;
  if (amostrasValidas < TOTAL_AMOSTRAS) {
    ++amostrasValidas;
  }
  return avaliacao;
}
