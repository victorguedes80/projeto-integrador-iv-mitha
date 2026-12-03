#include "sensores.h"

#include <Arduino.h>
#include "relogio.h"
#include "calibracao_solo.h"

namespace {
#define SOLO_AO 36
#define SOLO_DO 27

#define RAIN_AO 39
#define RAIN_DO 26

// Sensor de chuva
const int CHUVA_SECO = 4095;
const int CHUVA_MOLHADO = 1700;

// Mediana de n leituras do AO do solo em milivolts.
// analogReadMilliVolts corrige parte da nao linearidade do ADC;
// a mediana descarta os picos de ruido do sensor resistivo.
uint32_t medianaSoloMv(int n = 21) {
  uint32_t mv[21];
  if (n > 21) n = 21;

  for (int i = 0; i < n; i++) {
    mv[i] = analogReadMilliVolts(SOLO_AO);
    delay(5);
  }

  for (int i = 1; i < n; i++) {
    uint32_t v = mv[i];
    int j = i - 1;
    while (j >= 0 && mv[j] > v) {
      mv[j + 1] = mv[j];
      j--;
    }
    mv[j + 1] = v;
  }

  return mv[n / 2];
}

float calcularMolhamento(int adc) {
  float molhamento = 100.0 *
    (CHUVA_SECO - adc) /
    (CHUVA_SECO - CHUVA_MOLHADO);

  return constrain(molhamento, 0.0, 100.0);
}

}  // namespace

void iniciarSensores() {
  pinMode(SOLO_DO, INPUT);
  pinMode(RAIN_DO, INPUT);
  analogReadResolution(12);
}

void lerSensores(LeituraSensor& solo, LeituraSensor& chuva) {
  // Sem NTP, ts = 0: o horario sera
  // reconstruido antes do envio
  uint32_t ts = obterUnix();

  // Solo
  solo.ts = ts;
  solo.adc = analogRead(SOLO_AO);        // valor bruto, para comparacao
  solo.mv = medianaSoloMv();
  solo.digital = digitalRead(SOLO_DO);

  // Umidade volumetrica (%) pela curva medida em 03/12/2026
  // (calibracao_solo.h, solo do vaso, sensor no 3V3)
  solo.percentual =
    umidadeVolumetrica(solo.mv);

  // Chuva
  chuva.ts = ts;
  chuva.adc = analogRead(RAIN_AO);
  chuva.digital = digitalRead(RAIN_DO);

  chuva.percentual =
    calcularMolhamento(chuva.adc);

  Serial.println("\n--- Sensores locais ---");

  Serial.printf(
    "Solo | TS: %lu | AO: %d | %lu mV | DO: %d | Umidade volumetrica: %.1f %%\n",
    (unsigned long)solo.ts,
    solo.adc,
    (unsigned long)solo.mv,
    solo.digital,
    solo.percentual
  );

  Serial.printf(
    "Chuva | TS: %lu | AO: %d | DO: %d | Molhamento: %.1f %%\n",
    (unsigned long)chuva.ts,
    chuva.adc,
    chuva.digital,
    chuva.percentual
  );
}
