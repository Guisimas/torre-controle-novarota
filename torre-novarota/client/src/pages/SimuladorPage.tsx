import { useState } from 'react';
import {
  useAnalyticsQuery,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Input,
  Label,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Skeleton,
} from '@databricks/appkit-ui/react';
import { SeloSituacao } from '../lib/farol';
import { fmtDec, fmtInt, fmtPct, fmtPp, fmtReais } from '../lib/formato';
import { DIAS_DE_ROTA_POR_MES, FATOR_ESTRADA, LIMITE_OCUPACAO_ORIGEM, SEMANAS_POR_MES, simular } from '../lib/simulacao';

function CampoNumero({ id, rotulo, valor, onChange, passo, sufixo }: { id: string; rotulo: string; valor: number; onChange: (v: number) => void; passo: number; sufixo: string }) {
  return (
    <div className="space-y-1.5">
      <Label htmlFor={id}>{rotulo}</Label>
      <div className="flex items-center gap-2">
        <Input
          id={id}
          type="number"
          step={passo}
          min={0}
          value={Number.isFinite(valor) ? valor : ''}
          onChange={(e) => onChange(Number(e.target.value))}
          className="num"
        />
        <span className="text-sm text-muted-foreground whitespace-nowrap">{sufixo}</span>
      </div>
    </div>
  );
}

function Linha({ rotulo, valor, destaque = false, cor }: { rotulo: string; valor: string; destaque?: boolean; cor?: string }) {
  return (
    <div className="flex items-baseline justify-between gap-4 border-b border-border py-2 last:border-0">
      <span className="text-sm text-muted-foreground">{rotulo}</span>
      <span className={`num ${destaque ? 'text-xl font-semibold' : 'font-medium'}`} style={cor ? { color: cor } : undefined}>
        {valor}
      </span>
    </div>
  );
}

export function SimuladorPage() {
  const ociosos = useAnalyticsQuery('motoristas_ociosos', {});
  const destinos = useAnalyticsQuery('destinos', {});

  const [motoristaId, setMotoristaId] = useState<string>('');
  const [destinoId, setDestinoId] = useState<string>('');
  const [ocupacaoAlvoPct, setOcupacaoAlvoPct] = useState(85);
  const [custoAtraso, setCustoAtraso] = useState(12);
  const [reaisPorKm, setReaisPorKm] = useState(1.15);
  const [ajudaDeCusto, setAjudaDeCusto] = useState(1500);

  const motorista = ociosos.data?.find((m) => m.motorista_id === motoristaId) ?? ociosos.data?.[0];
  const destino = destinos.data?.find((d) => d.cd_id === destinoId) ?? destinos.data?.[0];

  const resultado =
    motorista && destino
      ? simular({
          capacidadeParadas: Number(motorista.capacidade_paradas),
          ocupacaoAlvo: ocupacaoAlvoPct / 100,
          atrasosPorSemanaDestino: Number(destino.atrasos_por_semana),
          entregasPorSemanaDestino: Number(destino.entregas_por_semana),
          custoDeUmAtraso: custoAtraso,
          reaisPorKm,
          ajudaDeCusto,
          origem: { lat: Number(motorista.latitude_cd), lon: Number(motorista.longitude_cd) },
          destino: { lat: Number(destino.latitude), lon: Number(destino.longitude) },
          paradasCdOrigem: Number(motorista.paradas_cd),
          capacidadeCdOrigem: Number(motorista.capacidade_cd),
          capacidadeMotorista: Number(motorista.capacidade_motorista),
        })
      : null;

  const carregando = ociosos.loading || destinos.loading;
  const erro = ociosos.error ?? destinos.error;

  return (
    <div className="mx-auto w-full max-w-7xl space-y-6">
      <div>
        <h2 className="text-2xl font-semibold text-foreground">Simulador de realocação</h2>
        <p className="text-sm text-muted-foreground">
          Leve um motorista com a rota ociosa para um CD que está estourando o SLA e veja quanto se ganha no primeiro mês.
        </p>
      </div>

      {erro && <div className="rounded-md bg-destructive/10 p-3 text-sm text-destructive">Não foi possível carregar os dados do simulador: {erro}</div>}

      <div className="grid grid-cols-1 gap-6 lg:grid-cols-5">
        <Card className="lg:col-span-2">
          <CardHeader>
            <CardTitle>Quem vai e para onde</CardTitle>
          </CardHeader>
          <CardContent className="space-y-4">
            {carregando && <Skeleton className="h-40 w-full" />}
            {!carregando && ociosos.data && ociosos.data.length === 0 && (
              <p className="text-sm text-muted-foreground">Nenhum motorista de frota própria abaixo de 60% de ocupação nas últimas 4 semanas.</p>
            )}
            {!carregando && destinos.data && destinos.data.length === 0 && (
              <p className="text-sm text-muted-foreground">Nenhum CD em atenção ou crítico: não há para onde realocar.</p>
            )}
            {!carregando && ociosos.data && ociosos.data.length > 0 && (
              <div className="space-y-1.5">
                <Label htmlFor="motorista">Motorista ocioso (abaixo de 60% de ocupação)</Label>
                <Select value={motorista?.motorista_id ?? ''} onValueChange={setMotoristaId}>
                  <SelectTrigger id="motorista">
                    <SelectValue placeholder="Escolha um motorista" />
                  </SelectTrigger>
                  <SelectContent>
                    {ociosos.data.map((m) => (
                      <SelectItem key={m.motorista_id} value={m.motorista_id}>
                        {m.motorista_id} · {m.nome} · {m.cd_id} · {fmtPct(m.ocupacao)} ocupado
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
                {motorista && (
                  <p className="text-xs text-muted-foreground">
                    {motorista.vinculo === 'clt' ? 'CLT' : 'agregado'} · {motorista.tipo_veiculo} com {fmtInt(motorista.capacidade_paradas)} paradas ·{' '}
                    {fmtDec(motorista.rotas_por_semana)} rotas/semana · {fmtDec(motorista.paradas_por_rota)} paradas/rota ·{' '}
                    {fmtReais(motorista.custo_por_parada)} por parada
                  </p>
                )}
              </div>
            )}
            {!carregando && destinos.data && destinos.data.length > 0 && (
              <div className="space-y-1.5">
                <Label htmlFor="destino">CD de destino (atenção ou crítico)</Label>
                <Select value={destino?.cd_id ?? ''} onValueChange={setDestinoId}>
                  <SelectTrigger id="destino">
                    <SelectValue placeholder="Escolha um CD" />
                  </SelectTrigger>
                  <SelectContent>
                    {destinos.data.map((d) => (
                      <SelectItem key={d.cd_id} value={d.cd_id}>
                        {d.cd_id} · {d.nome} · {fmtDec(d.atrasos_por_semana)} atrasos/semana
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
                {destino && (
                  <div className="flex flex-wrap items-center gap-2 text-xs text-muted-foreground">
                    <SeloSituacao situacao={destino.situacao} />
                    <span>
                      {fmtPct(destino.pct_no_prazo_4_semanas)} nas últimas 4 semanas · {fmtInt(destino.entregas_por_semana)} entregas/semana ·{' '}
                      {fmtInt(destino.atrasadas_em_aberto)} atrasadas em aberto
                    </span>
                  </div>
                )}
              </div>
            )}

            <div className="grid grid-cols-1 gap-4 pt-2 sm:grid-cols-2">
              <CampoNumero id="alvo" rotulo="Ocupação alvo no destino" valor={ocupacaoAlvoPct} onChange={setOcupacaoAlvoPct} passo={1} sufixo="%" />
              <CampoNumero id="custo-atraso" rotulo="Custo de um atraso" valor={custoAtraso} onChange={setCustoAtraso} passo={0.5} sufixo="R$" />
              <CampoNumero id="km" rotulo="Custo por km" valor={reaisPorKm} onChange={setReaisPorKm} passo={0.05} sufixo="R$/km" />
              <CampoNumero id="ajuda" rotulo="Ajuda de custo" valor={ajudaDeCusto} onChange={setAjudaDeCusto} passo={100} sufixo="R$" />
            </div>
          </CardContent>
        </Card>

        <Card className="lg:col-span-3">
          <CardHeader>
            <CardTitle>Resultado do primeiro mês</CardTitle>
          </CardHeader>
          <CardContent>
            {carregando && <Skeleton className="h-64 w-full" />}
            {!carregando && !resultado && <p className="text-sm text-muted-foreground">Escolha um motorista e um CD de destino.</p>}
            {resultado && motorista && destino && (
              <div className="space-y-4">
                <div>
                  <Linha rotulo="Capacidade extra no destino por mês" valor={`${fmtInt(resultado.capacidadeExtraMes)} paradas`} />
                  <Linha rotulo="Atrasos por mês no destino hoje" valor={fmtInt(resultado.atrasosMesDestino)} />
                  <Linha rotulo="Atrasos evitados por mês" valor={fmtInt(resultado.atrasosEvitadosMes)} destaque />
                  <Linha rotulo={`Ganho estimado de SLA no ${destino.cd_id}`} valor={fmtPp(resultado.ganhoSlaPp)} destaque cor="#00B37E" />
                  <Linha rotulo="Custo de não agir (por mês)" valor={fmtReais(resultado.custoDeNaoAgir)} />
                  <Linha rotulo={`Mobilização (${fmtInt(resultado.distanciaKm)} km de estrada, ida e volta + ajuda)`} valor={fmtReais(resultado.mobilizacao)} />
                  <Linha
                    rotulo="Saldo do primeiro mês"
                    valor={fmtReais(resultado.saldoPrimeiroMes)}
                    destaque
                    cor={resultado.saldoPrimeiroMes >= 0 ? '#4FD1C5' : '#F25C54'}
                  />
                  <Linha
                    rotulo={`Ocupação do ${motorista.cd_id} sem ${motorista.nome.split(' ')[0]}`}
                    valor={resultado.ocupacaoOrigemSemMotorista === null ? '—' : fmtPct(resultado.ocupacaoOrigemSemMotorista)}
                    cor={resultado.origemSobrecarregada ? '#F4B942' : undefined}
                  />
                </div>

                {resultado.origemSobrecarregada && (
                  <div className="rounded-md border border-[#F4B942]/50 bg-[#F4B942]/10 p-3 text-sm text-[#F4B942]">
                    Atenção: sem esse motorista, o {motorista.cd_id} passa de {fmtPct(LIMITE_OCUPACAO_ORIGEM)} de ocupação. A origem pode começar a atrasar.
                  </div>
                )}

                <details className="rounded-md bg-muted p-3 text-sm">
                  <summary className="cursor-pointer font-medium text-foreground">Como a conta é feita</summary>
                  <div className="mt-2 space-y-2 text-muted-foreground">
                    <p>
                      <strong>Capacidade extra:</strong> o veículo do motorista leva até {fmtInt(motorista.capacidade_paradas)} paradas por rota. Rodando com{' '}
                      {fmtInt(ocupacaoAlvoPct)}% de ocupação durante {DIAS_DE_ROTA_POR_MES} dias de rota no mês, ele faz cerca de{' '}
                      {fmtInt(resultado.capacidadeExtraMes)} entregas a mais no destino.
                    </p>
                    <p>
                      <strong>Atrasos evitados:</strong> o {destino.cd_id} atrasou em média {fmtDec(destino.atrasos_por_semana)} entregas por semana nas últimas 4
                      semanas, o que dá {fmtInt(resultado.atrasosMesDestino)} por mês ({SEMANAS_POR_MES} semanas). O motorista só evita atrasos até o limite da
                      capacidade dele, então vale o menor dos dois números.
                    </p>
                    <p>
                      <strong>Ganho de SLA:</strong> os atrasos evitados divididos pelas entregas do mês no destino, em pontos percentuais.
                    </p>
                    <p>
                      <strong>Custo de não agir:</strong> cada atraso custa cerca de {fmtReais(custoAtraso)} em cupom e reembolso. Multiplicado pelos atrasos
                      evitados, é o que se perde por mês sem a realocação.
                    </p>
                    <p>
                      <strong>Mobilização:</strong> a distância em linha reta entre os dois CDs, vezes {FATOR_ESTRADA} para virar distância de estrada, ida e volta,
                      a {fmtReais(reaisPorKm)} por km, mais a ajuda de custo de {fmtReais(ajudaDeCusto)}.
                    </p>
                    <p>
                      <strong>Saldo:</strong> o custo de não agir menos a mobilização. Positivo quer dizer que a realocação se paga já no primeiro mês.
                    </p>
                    <p>
                      <strong>Origem:</strong> as paradas que o {motorista.cd_id} fez nas últimas 4 semanas, divididas pela capacidade dos motoristas que ficam. Acima
                      de {fmtPct(LIMITE_OCUPACAO_ORIGEM)}, a origem fica no limite.
                    </p>
                  </div>
                </details>
              </div>
            )}
          </CardContent>
        </Card>
      </div>
    </div>
  );
}
