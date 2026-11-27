import { useEffect, useMemo, useRef, useState } from 'react';
import {
  BaseChart,
  Button,
  Card,
  GenieChatMessage,
  Spinner,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  Tabs,
  TabsContent,
  TabsList,
  TabsTrigger,
  getCompatibleChartTypes,
  inferChartType,
  transformGenieData,
  useChartUITokens,
  cn,
} from '@databricks/appkit-ui/react';
import type { ChartInference, ChartType, GenieMessageItem, GenieStatementResponse, UseGenieChatReturn } from '@databricks/appkit-ui/react';

// A lista de mensagens do AppKit desenha o gráfico com 250 px fixos e dentro de 80% da largura.
// Aqui o texto e o SQL continuam sendo do GenieChatMessage, e o gráfico ocupa a largura toda,
// com a altura calculada pelo número de barras ou de pontos.

const TERMINAL_STATUSES = new Set(['COMPLETED', 'FAILED']);
const ROTULOS: Record<string, string> = { bar: 'Barras', line: 'Linhas', area: 'Área', pie: 'Pizza', donut: 'Rosca', scatter: 'Dispersão' };
const ALTURA_POR_BARRA = 10;
const ALTURA_MAXIMA = 560;
const MAX_COLUNAS_VERTICAIS = 8;
const LIMITE_LINHAS_TABELA = 50;

function medidas(tipo: ChartType, inferencia: ChartInference, linhas: Record<string, unknown>[], empilhado: boolean) {
  const categorias = new Set(linhas.map((l) => l[inferencia.xKey])).size;
  const series = empilhado || !Array.isArray(inferencia.yKey) ? 1 : inferencia.yKey.length;
  if (tipo === 'pie' || tipo === 'donut') return { altura: 340, larguraMinima: 0, orientacao: undefined };
  if (tipo === 'bar' && categorias <= MAX_COLUNAS_VERTICAIS) return { altura: 380, larguraMinima: 0, orientacao: 'vertical' as const };
  if (tipo === 'bar') {
    const altura = Math.min(ALTURA_MAXIMA, Math.max(360, categorias * (series * ALTURA_POR_BARRA + 12) + 120));
    return { altura, larguraMinima: 0, orientacao: 'horizontal' as const };
  }
  return { altura: 360, larguraMinima: categorias > 40 ? categorias * 14 : 0, orientacao: undefined };
}

export function GraficoGenie({ dados }: { dados: GenieStatementResponse }) {
  const transformado = useMemo(() => transformGenieData(dados), [dados]);
  const inferencia = useMemo(() => (transformado ? inferChartType(transformado.rows, transformado.columns) : null), [transformado]);
  const compativeis = useMemo(() => (transformado ? getCompatibleChartTypes(transformado.rows, transformado.columns) : []), [transformado]);
  const [tipoEscolhido, setTipoEscolhido] = useState<ChartType | null>(null);
  const [empilhado, setEmpilhado] = useState(false);
  const ui = useChartUITokens();

  if (!transformado || transformado.rows.length === 0) return null;
  const { rows, columns } = transformado;

  const tabela = (
    <div className="overflow-auto max-h-[480px]">
      <Table>
        <TableHeader>
          <TableRow>{columns.map((c) => <TableHead key={c.name}>{c.name}</TableHead>)}</TableRow>
        </TableHeader>
        <TableBody>
          {rows.slice(0, LIMITE_LINHAS_TABELA).map((linha, i) => (
            <TableRow key={i}>{columns.map((c) => <TableCell key={c.name}>{linha[c.name] != null ? String(linha[c.name]) : ''}</TableCell>)}</TableRow>
          ))}
        </TableBody>
      </Table>
      {rows.length > LIMITE_LINHAS_TABELA && (
        <p className="text-xs text-muted-foreground px-2 py-1">Mostrando {LIMITE_LINHAS_TABELA} de {rows.length} linhas</p>
      )}
    </div>
  );

  const tipo = tipoEscolhido && compativeis.includes(tipoEscolhido) ? tipoEscolhido : inferencia?.chartType;
  if (!inferencia || !tipo) return tabela;

  const variasSeries = Array.isArray(inferencia.yKey);
  const { altura, larguraMinima, orientacao } = medidas(tipo, inferencia, rows, empilhado);
  const cartesiano = tipo !== 'pie' && tipo !== 'donut';
  const ajustes = cartesiano
    ? {
        grid: { left: 16, right: 24, top: variasSeries ? 48 : 24, bottom: 16, containLabel: true },
        ...(orientacao === 'vertical' && {
          xAxis: {
            type: 'category',
            data: rows.map((l) => {
              const v = l[inferencia.xKey];
              return typeof v === 'string' || typeof v === 'number' ? String(v) : '';
            }),
            axisLine: { lineStyle: { color: ui.grid } },
            axisTick: { lineStyle: { color: ui.grid } },
            axisLabel: { color: ui.axisLabel, interval: 0, formatter: (v: string) => v.replace(/_/g, ' ') },
          },
        }),
        ...(variasSeries && {
          legend: { type: 'scroll', top: 0, left: 'center', itemGap: 20, textStyle: { color: ui.axisTitle } },
        }),
      }
    : undefined;

  return (
    <Tabs defaultValue="grafico" className="min-w-0">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <TabsList>
          <TabsTrigger value="grafico">Gráfico</TabsTrigger>
          <TabsTrigger value="tabela">Tabela</TabsTrigger>
        </TabsList>
        <div className="flex flex-wrap gap-1">
          {compativeis.length > 1 && compativeis.map((t) => (
            <Button key={t} size="sm" variant={t === tipo ? 'secondary' : 'ghost'} onClick={() => setTipoEscolhido(t)}>
              {ROTULOS[t] ?? t}
            </Button>
          ))}
          {variasSeries && (tipo === 'bar' || tipo === 'area') && (
            <Button size="sm" variant="outline" onClick={() => setEmpilhado((v) => !v)}>
              {empilhado ? 'Agrupar' : 'Empilhar'}
            </Button>
          )}
        </div>
      </div>
      <TabsContent value="grafico">
        <div className="overflow-x-auto">
          <div style={{ minWidth: larguraMinima || undefined }}>
            <BaseChart
              data={rows}
              chartType={tipo}
              xKey={inferencia.xKey}
              yKey={inferencia.yKey}
              height={altura}
              orientation={orientacao}
              stacked={empilhado}
              showLegend={variasSeries}
              options={ajustes}
            />
          </div>
        </div>
      </TabsContent>
      <TabsContent value="tabela">{tabela}</TabsContent>
    </Tabs>
  );
}

function MensagemGenie({ mensagem }: { mensagem: GenieMessageItem }) {
  const semGrafico = useMemo(() => ({ ...mensagem, queryResults: new Map() }), [mensagem]);
  const resultados = mensagem.attachments.flatMap((a) => {
    const dados = a.attachmentId ? mensagem.queryResults.get(a.attachmentId) : undefined;
    return a.attachmentId && dados ? [{ id: a.attachmentId, dados }] : [];
  });

  return (
    <div className="flex flex-col gap-2">
      <GenieChatMessage message={semGrafico} />
      {resultados.map((r) => (
        <Card key={r.id} className="ml-11 px-4 py-3 overflow-hidden">
          <GraficoGenie dados={r.dados} />
        </Card>
      ))}
    </div>
  );
}

export function ConversaGenie({ chat, className }: { chat: UseGenieChatReturn; className?: string }) {
  const rolagem = useRef<HTMLDivElement>(null);
  const { messages, status } = chat;

  useEffect(() => {
    const el = rolagem.current;
    if (el && status !== 'loading-older') el.scrollTop = el.scrollHeight;
  }, [messages.length, status]);

  const ultima = messages[messages.length - 1];
  const pensando = status === 'streaming' && ultima?.role === 'assistant' && !ultima.content && !TERMINAL_STATUSES.has(ultima.status);
  const visiveis = messages.filter((m) => m.role !== 'assistant' || m.content || (m.id !== '' && TERMINAL_STATUSES.has(m.status)));

  return (
    <div ref={rolagem} className={cn('overflow-y-auto p-4', className)}>
      <div className="flex flex-col gap-4 min-w-0">
        {chat.hasPreviousPage && (
          <Button variant="ghost" size="sm" className="self-center" disabled={status === 'loading-older'} onClick={chat.fetchPreviousPage}>
            {status === 'loading-older' ? 'Carregando…' : 'Carregar mensagens anteriores'}
          </Button>
        )}
        {status === 'loading-history' && messages.length === 0 && (
          <div className="flex items-center gap-2 text-sm text-muted-foreground"><Spinner className="h-3 w-3" /> Carregando a conversa…</div>
        )}
        {visiveis.map((m) => <MensagemGenie key={m.id} mensagem={m} />)}
        {pensando && (
          <div className="flex items-center gap-2 text-sm text-muted-foreground px-11"><Spinner className="h-3 w-3" /> Consultando os dados…</div>
        )}
        {messages.length === 0 && status === 'idle' && (
          <div className="text-center text-muted-foreground text-sm py-12">Escolha uma pergunta acima ou escreva a sua abaixo.</div>
        )}
      </div>
    </div>
  );
}
