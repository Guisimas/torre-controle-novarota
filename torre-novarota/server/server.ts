import { analytics, createApp, genie, getExecutionContext, getWarehouseId, server } from '@databricks/appkit';

const TABELA_SCORE = 'lakehouse_novarota.gold.score_atraso_pedido';

interface LinhaScore {
  unidade: string;
  pedidos_em_transito: number;
  alto_risco: number;
  prob_media: number | null;
}

interface RespostaScore {
  disponivel: boolean;
  linhas: LinhaScore[];
}

const INDISPONIVEL: RespostaScore = { disponivel: false, linhas: [] };

// O score do modelo pode ainda não existir. A existência é conferida pela API do Unity Catalog
// antes de qualquer SQL, para que a tela mostre "—" em vez de quebrar. Só entram os pedidos ainda
// no prazo, na data de referência mais recente: os vencidos já aparecem como atrasados em aberto.
async function lerScoreAtraso(): Promise<RespostaScore> {
  const { client } = getExecutionContext();
  const existe = await client.toLegacyWorkspaceClient().tables.exists({ full_name: TABELA_SCORE });
  if (!existe.table_exists) return INDISPONIVEL;

  const resposta = await client.statementExecution.executeStatement({
    warehouse_id: await getWarehouseId(),
    wait_timeout: '30s',
    statement: `
      SELECT CASE WHEN e.transportadora = 'propria' THEN e.cd_id ELSE e.transportadora END AS unidade,
             count(*)                          AS pedidos_em_transito,
             count_if(s.faixa_risco = 'alto')  AS alto_risco,
             avg(s.prob_atraso)                AS prob_media
      FROM ${TABELA_SCORE} s
      JOIN lakehouse_novarota.silver.entregas e ON e.pedido_id = s.pedido_id
      WHERE e.status_entrega = 'em_transito'
        AND s.data_referencia = (SELECT max(data_referencia) FROM ${TABELA_SCORE})
        AND s.data_prometida >= s.data_referencia
      GROUP BY 1`,
  });
  if (resposta.status?.state !== 'SUCCEEDED') return INDISPONIVEL;

  const linhas = (resposta.result?.data_array ?? []).map((l) => ({
    unidade: String(l[0] ?? ''),
    pedidos_em_transito: Number(l[1] ?? 0),
    alto_risco: Number(l[2] ?? 0),
    prob_media: l[3] === null || l[3] === undefined ? null : Number(l[3]),
  }));
  return { disponivel: true, linhas };
}

createApp({
  plugins: [analytics(), genie(), server()],
  cache: { enabled: false },
  onPluginsReady(appkit) {
    appkit.server.extend((app) => {
      app.get('/api/score-atraso', async (_req, res) => {
        try {
          res.json(await lerScoreAtraso());
        } catch (erro) {
          console.warn('score de atraso indisponível:', erro instanceof Error ? erro.message : erro);
          res.json(INDISPONIVEL);
        }
      });
    });
  },
}).catch(console.error);
