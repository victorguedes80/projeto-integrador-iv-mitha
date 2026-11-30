#pragma once

struct DecisaoFuzzy {
  double centroide;
  double intensidade;
};

// Temperatura em °C, umidade relativa do ar em %, DPV em kPa.
double calcularDpv(double temperaturaC, double umidadeAr);

// Usa a umidade projetada do solo em % e devolve a intensidade aplicada entre 0 e 1.
DecisaoFuzzy calcularFuzzyDpv(double umidadeProjetada, double dpvKpa);
