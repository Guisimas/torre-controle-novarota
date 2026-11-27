import { useEffect, useState } from 'react';
import { z } from 'zod';

// O score do modelo (gold.score_atraso_pedido) pode não existir. A rota do servidor responde
// {disponivel, linhas}; se não estiver disponível ou falhar, as telas mostram "—".

const linhaScore = z.object({
  unidade: z.string(),
  pedidos_em_transito: z.coerce.number(),
  alto_risco: z.coerce.number(),
  prob_media: z.coerce.number().nullable(),
});

const respostaScore = z.object({
  disponivel: z.boolean(),
  linhas: z.array(linhaScore),
});

export type LinhaScore = z.infer<typeof linhaScore>;

export interface EstadoScore {
  carregando: boolean;
  disponivel: boolean;
  porUnidade: Map<string, LinhaScore>;
  altoRiscoTotal: number | null;
}

export function useScoreAtraso(): EstadoScore {
  const [estado, setEstado] = useState<EstadoScore>({
    carregando: true,
    disponivel: false,
    porUnidade: new Map(),
    altoRiscoTotal: null,
  });

  useEffect(() => {
    let ativo = true;
    fetch('/api/score-atraso')
      .then((r) => r.json())
      .then((json: unknown) => {
        const r = respostaScore.safeParse(json);
        if (!ativo) return;
        if (!r.success || !r.data.disponivel) {
          setEstado({ carregando: false, disponivel: false, porUnidade: new Map(), altoRiscoTotal: null });
          return;
        }
        const porUnidade = new Map(r.data.linhas.map((l) => [l.unidade, l]));
        const altoRiscoTotal = r.data.linhas.reduce((s, l) => s + l.alto_risco, 0);
        setEstado({ carregando: false, disponivel: true, porUnidade, altoRiscoTotal });
      })
      .catch(() => {
        if (ativo) setEstado({ carregando: false, disponivel: false, porUnidade: new Map(), altoRiscoTotal: null });
      });
    return () => {
      ativo = false;
    };
  }, []);

  return estado;
}
