#include "relogio.h"

#include <Arduino.h>
#include <Preferences.h>
#include <esp_sntp.h>
#include <sys/time.h>
#include <time.h>

namespace {
bool ntpIniciado = false;

// Vira true quando o NTP acerta o relogio pela primeira vez
volatile bool ntpSincronizado = false;

// Chamada pelo ESP32 a cada sincronizacao NTP bem-sucedida
void aoSincronizarNTP(struct timeval*) {
  ntpSincronizado = true;
}

// Ordem de prioridade do relogio:
//   1. NTP (quando a rede permitir);
//   2. hora digitada no Monitor Serial;
//   3. hora da compilacao, so no 1o boot apos gravar.
// Nenhum programa extra e necessario no computador.

// Tempo medio entre compilar e o ESP comecar a rodar
// (compilacao final + upload + boot). Ajuste se necessario.
const uint32_t ATRASO_GRAVACAO_S = 20;

// Dias desde 1970-01-01 (calendario gregoriano)
int32_t diasDesdeEpoch(int ano, int mes, int dia) {
  ano -= (mes <= 2);
  int era = (ano >= 0 ? ano : ano - 399) / 400;
  int anoEra = ano - era * 400;
  int diaAno = (153 * (mes > 2 ? mes - 3 : mes + 9) + 2) / 5 + dia - 1;
  int diaEra = anoEra * 365 + anoEra / 4 - anoEra / 100 + diaAno;
  return era * 146097 + diaEra - 719468;
}

// Converte data e hora de Fortaleza (UTC-3) em Unix UTC
uint32_t fortalezaParaUnix(int ano, int mes, int dia,
                           int hora, int minuto, int segundo) {
  return (uint32_t)diasDesdeEpoch(ano, mes, dia) * 86400UL
         + hora * 3600UL + minuto * 60UL + segundo
         + 3 * 3600UL;
}

void definirRelogio(uint32_t ts, const char* origem) {
  struct timeval tv;
  tv.tv_sec = (time_t)ts;
  tv.tv_usec = 0;
  settimeofday(&tv, nullptr);

  Serial.printf(
    "Relogio acertado (%s): %lu\n",
    origem,
    (unsigned long)ts
  );
}

// Hora em que este firmware foi compilado,
// no relogio do computador (Fortaleza)
uint32_t horaDaCompilacao(const char* dataBuild, const char* horaBuild) {
  char nomeMes[4];
  int dia, ano, hora, minuto, segundo;

  sscanf(dataBuild, "%3s %d %d", nomeMes, &dia, &ano);
  sscanf(horaBuild, "%d:%d:%d", &hora, &minuto, &segundo);

  const char* meses = "JanFebMarAprMayJunJulAugSepOctNovDec";
  int mes = (strstr(meses, nomeMes) - meses) / 3 + 1;

  return fortalezaParaUnix(ano, mes, dia, hora, minuto, segundo)
         + ATRASO_GRAVACAO_S;
}

// True apenas no primeiro boot depois de gravar este firmware.
// Nos boots seguintes, a hora da compilacao ja esta velha.
bool primeiroBootAposGravar(const char* dataBuild, const char* horaBuild) {
  Preferences prefs;
  prefs.begin("mitha", false);

  String atual = String(dataBuild) + " " + horaBuild;
  bool primeiro = (prefs.getString("build", "") != atual);

  if (primeiro) {
    prefs.putString("build", atual);
  }

  prefs.end();
  return primeiro;
}

}  // namespace

uint32_t obterUnix() {
  time_t agora = time(nullptr);

  // NTP ainda nao sincronizado
  if (agora < 1700000000) {
    return 0;
  }

  return (uint32_t)agora;
}

// Converte um instante de millis() em timestamp Unix,
// usando o relogio atual como referencia.
// Retorna 0 se o relogio ainda nao foi sincronizado.

uint32_t reconstruirUnix(uint32_t ms) {
  uint32_t agora = obterUnix();

  if (agora == 0) {
    return 0;
  }

  // Subtracao sem sinal: funciona mesmo
  // quando millis() reinicia (a cada ~49 dias)
  uint32_t decorrido = (millis() - ms) / 1000;

  return agora - decorrido;
}

// Inicia o cliente NTP uma unica vez.
// Depois disso, o proprio ESP32 tenta sincronizar
// sozinho em segundo plano, sem precisar chamar de novo.

void iniciarNTP() {
  if (ntpIniciado) {
    return;
  }

  // Fuso de Fortaleza (UTC-3, sem horario de verao).
  // O timestamp Unix continua em UTC; o fuso so afeta
  // a exibicao do horario local no Monitor Serial.
  sntp_set_time_sync_notification_cb(aoSincronizarNTP);

  configTzTime(
    "<-03>3",
    "pool.ntp.org",
    "time.google.com",
    "a.st1.ntp.br"
  );

  ntpIniciado = true;
  Serial.println("Cliente NTP iniciado");
}

void iniciarRelogioLocal(const char* dataBuild, const char* horaBuild) {
  // Sem NTP no boot: usa a hora da compilacao
  // (so no primeiro boot apos gravar) ou pede
  // para digitar a hora no Monitor Serial
  bool primeiroBoot = primeiroBootAposGravar(dataBuild, horaBuild);

  if (obterUnix() == 0) {
    if (primeiroBoot) {
      definirRelogio(horaDaCompilacao(dataBuild, horaBuild), "hora da compilacao");
    } else {
      Serial.println(
        "Sem hora valida. Digite no Monitor Serial "
        "(horario de Fortaleza): AAAA-MM-DD HH:MM:SS"
      );
    }
  }
}

// Aceita, no Monitor Serial:
//   "2026-11-18 12:05:30" ou "2026-11-18 12:05" (Fortaleza)
//   "T1795000000" (Unix UTC)
void aplicarHoraSerial(const char* linha) {
  if (ntpSincronizado) {
    Serial.println("NTP ja sincronizado: hora digitada ignorada");
    return;
  }

  uint32_t ts = 0;
  int ano, mes, dia, hora, minuto, segundo = 0;

  if (linha[0] == 'T') {
    ts = strtoul(linha + 1, nullptr, 10);
  } else if (sscanf(linha, "%d-%d-%d %d:%d:%d",
                    &ano, &mes, &dia,
                    &hora, &minuto, &segundo) >= 5) {
    ts = fortalezaParaUnix(ano, mes, dia, hora, minuto, segundo);
  }

  // Ignora valores claramente invalidos
  if (ts < 1700000000UL) {
    Serial.println("Formato invalido. Use: AAAA-MM-DD HH:MM:SS");
    return;
  }

  definirRelogio(ts, "Monitor Serial");
}
