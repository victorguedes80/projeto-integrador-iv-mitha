#pragma once

#include <stdint.h>

struct LeituraSensor {
  uint32_t ts = 0;
  int adc = 0;
  uint32_t mv = 0;
  int digital = 0;
  float percentual = 0;
};

void iniciarSensores();
void lerSensores(LeituraSensor& solo, LeituraSensor& chuva);
