// A conta do simulador de realocação, numa função pura para ser lida e testada sem a tela.

export const DIAS_DE_ROTA_POR_MES = 26;
export const SEMANAS_POR_MES = 4.33;
export const FATOR_ESTRADA = 1.3;
export const LIMITE_OCUPACAO_ORIGEM = 0.9;

export interface EntradaSimulacao {
  capacidadeParadas: number;
  ocupacaoAlvo: number;
  atrasosPorSemanaDestino: number;
  entregasPorSemanaDestino: number;
  custoDeUmAtraso: number;
  reaisPorKm: number;
  ajudaDeCusto: number;
  origem: { lat: number; lon: number };
  destino: { lat: number; lon: number };
  paradasCdOrigem: number;
  capacidadeCdOrigem: number;
  capacidadeMotorista: number;
}

export interface ResultadoSimulacao {
  capacidadeExtraMes: number;
  atrasosMesDestino: number;
  atrasosEvitadosMes: number;
  ganhoSlaPp: number;
  custoDeNaoAgir: number;
  distanciaKm: number;
  mobilizacao: number;
  saldoPrimeiroMes: number;
  ocupacaoOrigemSemMotorista: number | null;
  origemSobrecarregada: boolean;
}

export function distanciaHaversineKm(a: { lat: number; lon: number }, b: { lat: number; lon: number }): number {
  const rad = (g: number) => (g * Math.PI) / 180;
  const dLat = rad(b.lat - a.lat);
  const dLon = rad(b.lon - a.lon);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLon / 2) ** 2;
  return 2 * 6371 * Math.asin(Math.sqrt(h));
}

export function simular(e: EntradaSimulacao): ResultadoSimulacao {
  const capacidadeExtraMes = e.capacidadeParadas * e.ocupacaoAlvo * DIAS_DE_ROTA_POR_MES;
  const atrasosMesDestino = e.atrasosPorSemanaDestino * SEMANAS_POR_MES;
  const atrasosEvitadosMes = Math.min(capacidadeExtraMes, atrasosMesDestino);
  const entregasMesDestino = e.entregasPorSemanaDestino * SEMANAS_POR_MES;
  const ganhoSlaPp = entregasMesDestino > 0 ? (atrasosEvitadosMes / entregasMesDestino) * 100 : 0;
  const custoDeNaoAgir = atrasosEvitadosMes * e.custoDeUmAtraso;
  const distanciaKm = distanciaHaversineKm(e.origem, e.destino) * FATOR_ESTRADA;
  const mobilizacao = distanciaKm * 2 * e.reaisPorKm + e.ajudaDeCusto;
  const saldoPrimeiroMes = custoDeNaoAgir - mobilizacao;
  const capacidadeRestante = e.capacidadeCdOrigem - e.capacidadeMotorista;
  const ocupacaoOrigemSemMotorista = capacidadeRestante > 0 ? e.paradasCdOrigem / capacidadeRestante : null;
  const origemSobrecarregada = ocupacaoOrigemSemMotorista === null || ocupacaoOrigemSemMotorista > LIMITE_OCUPACAO_ORIGEM;

  return {
    capacidadeExtraMes,
    atrasosMesDestino,
    atrasosEvitadosMes,
    ganhoSlaPp,
    custoDeNaoAgir,
    distanciaKm,
    mobilizacao,
    saldoPrimeiroMes,
    ocupacaoOrigemSemMotorista,
    origemSobrecarregada,
  };
}
