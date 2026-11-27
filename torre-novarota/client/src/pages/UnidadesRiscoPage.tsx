import {
  useAnalyticsQuery,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Skeleton,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from '@databricks/appkit-ui/react';
import { SeloSituacao } from '../lib/farol';
import { fmtInt, fmtPct, fmtReais, num, TRACO } from '../lib/formato';
import { useScoreAtraso } from '../lib/score';

const CATEGORIA_SAC: Record<string, string> = {
  nao_recebido: 'não recebido',
  atraso: 'atraso',
  cancelamento: 'cancelamento',
  avaria: 'avaria',
  endereco: 'endereço',
  cobranca: 'cobrança',
};

function Kpi({ titulo, valor, detalhe, carregando }: { titulo: string; valor: string; detalhe: string; carregando: boolean }) {
  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground">{titulo}</CardTitle>
      </CardHeader>
      <CardContent>
        {carregando ? <Skeleton className="h-9 w-24" /> : <div className="num text-3xl font-semibold text-foreground">{valor}</div>}
        <p className="mt-1 text-xs text-muted-foreground">{detalhe}</p>
      </CardContent>
    </Card>
  );
}

export function UnidadesRiscoPage() {
  const kpis = useAnalyticsQuery('kpis', {});
  const unidades = useAnalyticsQuery('unidades_risco', {});
  const score = useScoreAtraso();
  const k = kpis.data?.[0];

  return (
    <div className="mx-auto w-full max-w-7xl space-y-6">
      <div>
        <h2 className="text-2xl font-semibold text-foreground">Unidades em risco</h2>
        <p className="text-sm text-muted-foreground">
          Hoje é 01/11/2026. Últimas 4 semanas a partir de 05/10. Farol: abaixo de 95% é atenção, abaixo de 90% é crítico.
        </p>
      </div>

      {kpis.error && <div className="rounded-md bg-destructive/10 p-3 text-sm text-destructive">Não foi possível carregar os KPIs: {kpis.error}</div>}

      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
        <Kpi
          titulo="Unidades em risco"
          valor={k ? `${fmtInt(k.unidades_em_risco)} de 7` : TRACO}
          detalhe={k ? `${fmtInt(k.unidades_criticas)} críticas, pelas últimas 4 semanas` : 'atenção + crítico'}
          carregando={kpis.loading}
        />
        <Kpi
          titulo="% no prazo · últimas 4 semanas"
          valor={k ? fmtPct(k.pct_no_prazo_4_semanas) : TRACO}
          detalhe={k ? `${fmtPct(k.pct_no_prazo)} no período inteiro` : 'SUM/SUM das entregas'}
          carregando={kpis.loading}
        />
        <Kpi
          titulo="Entregas atrasadas em aberto hoje"
          valor={k ? fmtInt(k.atrasadas_em_aberto) : TRACO}
          detalhe="em trânsito com a data prometida vencida"
          carregando={kpis.loading}
        />
        <Kpi
          titulo="Pedidos com alto risco de atrasar"
          valor={score.disponivel ? fmtInt(score.altoRiscoTotal) : TRACO}
          detalhe={score.disponivel ? 'ainda no prazo, mas o modelo prevê atraso' : 'score do modelo ainda não disponível'}
          carregando={score.carregando}
        />
      </div>

      <Card>
        <CardHeader>
          <CardTitle>As 7 unidades, da pior para a melhor</CardTitle>
          <p className="text-sm text-muted-foreground">
            Ordenadas pelo % no prazo das últimas 4 semanas. SAC dos últimos 30 dias, sem elogios.
          </p>
        </CardHeader>
        <CardContent>
          {unidades.loading && <Skeleton className="h-64 w-full" />}
          {unidades.error && <div className="rounded-md bg-destructive/10 p-3 text-sm text-destructive">Não foi possível carregar as unidades: {unidades.error}</div>}
          {unidades.data && unidades.data.length === 0 && <p className="text-sm text-muted-foreground">Nenhuma unidade encontrada.</p>}
          {unidades.data && unidades.data.length > 0 && (
            <div className="overflow-x-auto">
              <Table>
                <TableHeader>
                  <TableRow>
                    <TableHead>Unidade</TableHead>
                    <TableHead>Situação</TableHead>
                    <TableHead className="text-right">% 4 semanas</TableHead>
                    <TableHead className="text-right">% período</TableHead>
                    <TableHead>Tendência</TableHead>
                    <TableHead className="text-right">Custo/entrega</TableHead>
                    <TableHead className="text-right">Baixas suspeitas</TableHead>
                    <TableHead className="text-right">Atrasadas em aberto</TableHead>
                    <TableHead>SAC mais frequente</TableHead>
                    <TableHead className="text-right">Tickets atraso</TableHead>
                    <TableHead className="text-right">Tickets não recebido</TableHead>
                    <TableHead className="text-right">P(atraso) média</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {unidades.data.map((u) => {
                    const s = score.porUnidade.get(u.unidade);
                    return (
                      <TableRow key={u.unidade}>
                        <TableCell>
                          <div className="font-medium text-foreground">{u.nome}</div>
                          <div className="text-xs text-muted-foreground">
                            {u.tipo_unidade === 'frota_propria' ? `frota própria · ${u.unidade}` : 'parceira'} · {fmtInt(u.entregas)} entregas
                          </div>
                        </TableCell>
                        <TableCell>
                          <SeloSituacao situacao={u.situacao} suspeita={Boolean(u.sla_sob_suspeita)} />
                        </TableCell>
                        <TableCell className="num text-right font-semibold">{fmtPct(u.pct_no_prazo_4_semanas)}</TableCell>
                        <TableCell className="num text-right">{fmtPct(u.pct_no_prazo)}</TableCell>
                        <TableCell className="text-muted-foreground">{u.tendencia}</TableCell>
                        <TableCell className="num text-right">{fmtReais(u.custo_por_entrega)}</TableCell>
                        <TableCell className="num text-right">{fmtInt(u.baixas_suspeitas)}</TableCell>
                        <TableCell className="num text-right">{fmtInt(u.atrasadas_em_aberto)}</TableCell>
                        <TableCell>{u.categoria_sac_mais_frequente ? (CATEGORIA_SAC[u.categoria_sac_mais_frequente] ?? u.categoria_sac_mais_frequente) : TRACO}</TableCell>
                        <TableCell className="num text-right">{fmtInt(u.tickets_atraso)}</TableCell>
                        <TableCell className="num text-right">{fmtInt(u.tickets_nao_recebido)}</TableCell>
                        <TableCell className="num text-right">{s && num(s.prob_media) !== null ? fmtPct(s.prob_media) : TRACO}</TableCell>
                      </TableRow>
                    );
                  })}
                </TableBody>
              </Table>
            </div>
          )}
          <p className="mt-3 text-xs text-muted-foreground">
            🔍 SLA sob suspeita: a unidade está ok no farol, mas tem baixas registradas a mais de 1 km do endereço do cliente.
          </p>
        </CardContent>
      </Card>
    </div>
  );
}
