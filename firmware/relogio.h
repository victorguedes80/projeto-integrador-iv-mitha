#pragma once

#include <stdint.h>

void iniciarNTP();
void iniciarRelogioLocal(const char* dataBuild, const char* horaBuild);
void aplicarHoraSerial(const char* linha);
uint32_t obterUnix();
uint32_t reconstruirUnix(uint32_t ms);
