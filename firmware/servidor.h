#pragma once

struct LeituraSensor;

void iniciarServidor();
void atualizarServidor();
bool consultarMeteo();
void enfileirar(const LeituraSensor& solo, const LeituraSensor& chuva);
void enviarFila();
