// Formatação em português: R$ com 2 casas, % com 1 casa. Tudo que vem do warehouse passa por Number().

const reais = new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL', minimumFractionDigits: 2, maximumFractionDigits: 2 });
const porcento = new Intl.NumberFormat('pt-BR', { style: 'percent', minimumFractionDigits: 1, maximumFractionDigits: 1 });
const inteiro = new Intl.NumberFormat('pt-BR', { maximumFractionDigits: 0 });
const decimal = new Intl.NumberFormat('pt-BR', { minimumFractionDigits: 1, maximumFractionDigits: 1 });

export const TRACO = '—';

export function num(v: unknown): number | null {
  if (v === null || v === undefined || v === '') return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
}

export function fmtReais(v: unknown): string {
  const n = num(v);
  return n === null ? TRACO : reais.format(n);
}

/** Recebe a razão de 0 a 1. */
export function fmtPct(v: unknown): string {
  const n = num(v);
  return n === null ? TRACO : porcento.format(n);
}

export function fmtInt(v: unknown): string {
  const n = num(v);
  return n === null ? TRACO : inteiro.format(n);
}

export function fmtDec(v: unknown): string {
  const n = num(v);
  return n === null ? TRACO : decimal.format(n);
}

/** Pontos percentuais, com sinal. */
export function fmtPp(v: unknown): string {
  const n = num(v);
  if (n === null) return TRACO;
  return `${n > 0 ? '+' : ''}${decimal.format(n)} p.p.`;
}
