#include "controle.h"

#include <Arduino.h>
#include <Preferences.h>
#include <driver/gpio.h>
#include <esp_timer.h>
#include <freertos/semphr.h>
#include <algorithm>
#include <cmath>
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
// Pausa remota: instante Unix ate quando o fuzzy nao aciona a bomba (0 = sem pausa).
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
constexpr double VOLUME_CALIBRACAO_ML = 55.0;
constexpr unsigned long PULSO_CALIBRACAO_MS = 3000;
// Converte uma dose em litros na linha de 105 m² para mL na parcela de 150 cm².
constexpr double ML_PARCELA_POR_L_LINHA = (0.015 / 105.0) * 1000.0;
constexpr double DOSE_MAXIMA_ML = 86.0 * ML_PARCELA_POR_L_LINHA;
constexpr double MS_POR_ML = PULSO_CALIBRACAO_MS / VOLUME_CALIBRACAO_ML;
static_assert(DOSE_MAXIMA_ML * MS_POR_ML <= BOMBA_MAX_MS,
              "A dose maxima deve caber no limite de tempo da bomba");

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

AvaliacaoFuzzy aplicarIrrigacaoFuzzy(float umidade, float tendencia, bool pausada, bool chuva) {
  const int64_t inicioAvaliacaoUs = esp_timer_get_time();
  const double projetada = umidade + static_cast<double>(tendencia) * INTERVALO_COLETA_MIN;
  AvaliacaoFuzzy avaliacao;
  avaliacao.umidadeProjetada = projetada;

  float temperatura;
  float umidadeAr;
  uint32_t idadeEstacaoMs;
  if (!obterUltimaLeituraEstacao(temperatura, umidadeAr, idadeEstacaoMs)) {
    Serial.println("Fuzzy DPV | Sem amostra da estacao | Sem pulso automatico");
    avaliacao.estado = EstadoIrrigacao::SemEstacao;
    return avaliacao;
  }

  const double dpv = calcularDpv(temperatura, umidadeAr);
  const DecisaoFuzzy decisao = calcularFuzzyDpv(projetada, dpv);
  const double doseMl = DOSE_MAXIMA_ML * decisao.intensidade;
  const unsigned long duracaoMs = std::lround(doseMl * MS_POR_ML);
  avaliacao.dpvKpa = dpv;
  avaliacao.centroide = decisao.centroide;
  avaliacao.intensidade = decisao.intensidade;
  avaliacao.estado = EstadoIrrigacao::SemPulso;
  const char* acao = "Sem pulso automatico";
  if (duracaoMs > 0 && pausada) {
    avaliacao.estado = EstadoIrrigacao::Pausada;
    acao = "Pulso bloqueado (irrigacao pausada pelo app)";
  } else if (duracaoMs > 0 && chuva) {
    avaliacao.estado = EstadoIrrigacao::Chuva;
    acao = "Pulso bloqueado (chuva detectada)";
  } else if (duracaoMs > 0) {
    const ResultadoPulso resultado = acionarBomba(duracaoMs, true, inicioAvaliacaoUs);
    if (resultado == ResultadoPulso::Ligado) {
      avaliacao.estado = EstadoIrrigacao::Iniciada;
      avaliacao.duracaoMs = duracaoMs;
      avaliacao.volumeEstimadoMl = duracaoMs / MS_POR_ML;
      acao = "Pulso automatico iniciado";
    } else if (resultado == ResultadoPulso::Ignorado) {
      avaliacao.estado = EstadoIrrigacao::Ignorada;
      acao = "Pulso ignorado (bomba ocupada ou comando manual)";
    } else {
      avaliacao.estado = EstadoIrrigacao::FalhaTimer;
      acao = "Falha ao programar o temporizador";
    }
  }
  Serial.printf(
    "Fuzzy DPV | Solo: %.1f %% | Projetada: %.2f %% | DPV: %.3f kPa | "
    "Ultima consulta valida ha %lu s | Centroide: %.4f | Intensidade: %.2f %% | "
    "Dose calculada: %.2f mL em %.3f s | %s\n",
    umidade, projetada, dpv, static_cast<unsigned long>(idadeEstacaoMs / 1000),
    decisao.centroide, 100.0 * decisao.intensidade, doseMl, duracaoMs / 1000.0, acao
  );
  return avaliacao;
}

}  // namespace

// Comando manual: substitui o pulso em andamento ou desliga com B0.
void ligarBomba(unsigned long duracaoMs) {
  const ResultadoPulso resultado = acionarBomba(duracaoMs, false, 0);
  if (resultado == ResultadoPulso::Ligado) {
    Serial.printf("Bomba LIGADA (manual) por %lu ms\n", std::min(duracaoMs, BOMBA_MAX_MS));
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
    Serial.println("Irrigacao automatica RETOMADA (fuzzy)");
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
  const AmostraSolo atual{ms, umidade};
  const bool pausada = pausaEmVigor();
  const bool chuva = atualizarBloqueioChuva(ms, chuvaPct);
  AvaliacaoFuzzy avaliacao;
  float tendencia;
  if (calcularTendencia(atual, tendencia)) {
    avaliacao = aplicarIrrigacaoFuzzy(umidade, tendencia, pausada, chuva);
  }
  avaliacao.pausaAte = pausada ? pausaAteUnix : 0;
  avaliacao.bloqueioChuva = chuva;

  historico[proximaAmostra] = atual;
  proximaAmostra = (proximaAmostra + 1) % TOTAL_AMOSTRAS;
  if (amostrasValidas < TOTAL_AMOSTRAS) {
    ++amostrasValidas;
  }
  return avaliacao;
}
