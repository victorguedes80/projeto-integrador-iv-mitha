#pragma once

#include <stdint.h>

struct LeituraSensor;

void iniciarServidor();
void atualizarServidor();
bool consultarMeteo();
bool obterUltimaLeituraEstacao(float& temperatura, float& umidadeRelativa, uint32_t& idadeMs);
void enfileirar(const LeituraSensor& solo, const LeituraSensor& chuva);
void enviarFila();
