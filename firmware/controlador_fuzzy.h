#pragma once

constexpr double DOSE_MAXIMA_FUZZY_ML = 20.99;

// Temperatura em °C, umidade relativa do ar em %, DPV em kPa.
double calcularDpv(double temperaturaC, double umidadeAr);

// Usa a umidade projetada do solo em % e devolve o centroide da dose solicitada em mL.
double calcularFuzzyDpv(double umidadeProjetada, double dpvKpa);
