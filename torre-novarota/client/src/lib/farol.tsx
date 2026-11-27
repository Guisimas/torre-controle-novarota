import { COR_SITUACAO } from './cores';

const TEXTO_SUSPEITA =
  'SLA sob suspeita: a unidade aparece como ok, mas tem baixas registradas a mais de 1 km do cliente. ' +
  'Parte das entregas "no prazo" pode não ter acontecido.';

export function SeloSituacao({ situacao, suspeita = false }: { situacao: string; suspeita?: boolean }) {
  const cor = COR_SITUACAO[situacao] ?? '#93A89F';
  return (
    <span className="inline-flex items-center gap-1.5 whitespace-nowrap">
      <span
        className="inline-flex items-center rounded-full px-2 py-0.5 text-xs font-semibold"
        style={{ backgroundColor: `${cor}26`, color: cor, border: `1px solid ${cor}66` }}
      >
        {situacao}
      </span>
      {suspeita && (
        <span title={TEXTO_SUSPEITA} aria-label={TEXTO_SUSPEITA} className="text-xs text-muted-foreground cursor-help">
          🔍 SLA sob suspeita
        </span>
      )}
    </span>
  );
}
