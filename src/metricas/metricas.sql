-- Métricas governadas da torre de controle
-- As fórmulas dos indicadores ficam definidas num único lugar, em três metric views da gold, para que
-- o dashboard, o app e o Genie calculem o mesmo número. A mv_entregas acompanha as entregas por
-- unidade e semana, a mv_custos acompanha o custo de entrega por unidade e mês, e a mv_unidades
-- apresenta a fotografia de cada unidade no dia da extração. Toda razão é calculada como a soma do
-- numerador dividida pela soma do denominador, nunca como a média de percentuais ou de custos já
-- calculados por linha. O aluguel do CD não é custo de entrega e fica fora da mv_custos. A regra de
-- corte do farol é a do projeto: abaixo de 95% no prazo é atenção e abaixo de 90% é crítico.

---------- mv_entregas ----------
CREATE OR REPLACE VIEW lakehouse_novarota.gold.mv_entregas
WITH METRICS
LANGUAGE YAML
AS $$
version: 1.1
source: lakehouse_novarota.gold.fato_unidade_semana
comment: "Entregas por unidade de entrega e semana, com o SLA do cliente, os insucessos e as baixas suspeitas"
dimensions:
  - name: unidade
    expr: unidade
    comment: "Unidade de entrega: CD01 a CD05 (frota própria de cada CD), transrapido ou viasul (parceiras inteiras)"
    synonyms: ["unidade de entrega", "CD", "transportadora", "parceira"]
  - name: tipo_unidade
    expr: tipo_unidade
    comment: "frota_propria ou parceira"
    synonyms: ["tipo", "frota própria ou parceira"]
  - name: semana
    expr: semana
    comment: "Segunda-feira que inicia a semana da entrega"
    synonyms: ["semana da entrega"]
  - name: mes
    expr: DATE_TRUNC('MONTH', semana)
    comment: "Primeiro dia do mês da semana"
    synonyms: ["mês", "mês da entrega"]
  - name: farol_da_semana
    expr: farol_da_semana
    comment: "ok, atenção (abaixo de 95% no prazo) ou crítico (abaixo de 90%)"
    synonyms: ["farol", "situação da semana"]
measures:
  - name: entregas
    expr: SUM(entregas)
    comment: "Pedidos entregues"
    synonyms: ["entregas realizadas", "volume"]
  - name: entregas_no_prazo
    expr: SUM(entregas_no_prazo)
    comment: "Entregas feitas até a data prometida ao cliente"
    synonyms: ["no prazo"]
  - name: entregas_atrasadas
    expr: SUM(entregas) - SUM(entregas_no_prazo)
    comment: "Entregas feitas depois da data prometida"
    synonyms: ["atrasos", "fora do prazo"]
  - name: pct_no_prazo
    expr: try_divide(SUM(entregas_no_prazo) * 100.0, SUM(entregas))
    comment: "Percentual de entregas no prazo (SLA do cliente), de 0 a 100"
    synonyms: ["SLA", "% no prazo", "percentual no prazo", "pontualidade", "OTD"]
  - name: tentativas_sem_sucesso
    expr: SUM(tentativas_sem_sucesso)
    comment: "Tentativas de entrega sem sucesso"
    synonyms: ["insucessos", "tentativas falhas"]
  - name: pct_insucesso
    expr: try_divide(SUM(tentativas_sem_sucesso) * 100.0, SUM(entregas) + SUM(tentativas_sem_sucesso))
    comment: "Percentual de tentativas sem sucesso sobre entregas mais tentativas, de 0 a 100"
    synonyms: ["% insucesso", "taxa de insucesso"]
  - name: devolvidos
    expr: SUM(devolvidos)
    comment: "Pedidos devolvidos ao CD"
    synonyms: ["devoluções"]
  - name: baixas_suspeitas
    expr: SUM(baixas_suspeitas)
    comment: "Entregas com o GPS da baixa a mais de 1 km do endereço do cliente"
    synonyms: ["baixa falsa", "baixa sem entrega", "baixa suspeita"]
  - name: semanas_criticas
    expr: COUNT(1) FILTER (WHERE farol_da_semana = 'crítico')
    comment: "Semanas com o farol crítico"
    synonyms: ["semanas no vermelho"]
$$;

---------- mv_custos ----------
CREATE OR REPLACE VIEW lakehouse_novarota.gold.mv_custos
WITH METRICS
LANGUAGE YAML
AS $$
version: 1.1
source: lakehouse_novarota.gold.fato_custo_mes
comment: "Custo de entrega por unidade e mês de competência, sem o aluguel do CD"
dimensions:
  - name: unidade
    expr: unidade
    comment: "Unidade de entrega: CD01 a CD05 (frota própria de cada CD), transrapido ou viasul (parceiras inteiras)"
    synonyms: ["unidade de entrega", "CD", "transportadora", "parceira"]
  - name: tipo_unidade
    expr: tipo_unidade
    comment: "frota_propria ou parceira"
    synonyms: ["tipo"]
  - name: mes
    expr: mes
    comment: "Mês de competência. A fatura da última semana de outubro das parceiras tem competência em novembro"
    synonyms: ["mês", "competência"]
measures:
  - name: custo_total
    expr: SUM(custo_total)
    comment: "Custo de entrega em reais, sem o aluguel do CD"
    synonyms: ["custo", "gasto", "custo de entrega"]
  - name: custo_combustivel
    expr: SUM(custo_combustivel)
    synonyms: ["combustível"]
  - name: custo_agregado
    expr: SUM(custo_agregado)
    comment: "Frete pago aos motoristas agregados"
    synonyms: ["frete agregado"]
  - name: custo_pedagio
    expr: SUM(custo_pedagio)
    synonyms: ["pedágio"]
  - name: custo_folha
    expr: SUM(custo_folha)
    comment: "Folha dos motoristas CLT"
    synonyms: ["folha", "salários"]
  - name: custo_manutencao
    expr: SUM(custo_manutencao)
    synonyms: ["manutenção", "manutenção da frota"]
  - name: custo_transportadora
    expr: SUM(custo_transportadora)
    comment: "Fatura bruta das parceiras, sem multa nem desconto"
    synonyms: ["frete transportadora", "fatura da parceira"]
  - name: entregas
    expr: SUM(entregas)
    comment: "Pedidos entregues no mês"
  - name: custo_por_entrega
    expr: try_divide(SUM(custo_total), SUM(entregas))
    comment: "Custo total dividido pelas entregas, em reais"
    synonyms: ["custo unitário", "custo médio por entrega", "CPE"]
$$;

---------- mv_unidades ----------
CREATE OR REPLACE VIEW lakehouse_novarota.gold.mv_unidades
WITH METRICS
LANGUAGE YAML
AS $$
version: 1.1
source: lakehouse_novarota.gold.unidade_situacao_atual
comment: "A fotografia de hoje (01/11/2026) de cada unidade de entrega: SLA do período, custo, tendência e situação"
dimensions:
  - name: unidade
    expr: unidade
    comment: "Unidade de entrega: CD01 a CD05 (frota própria de cada CD), transrapido ou viasul (parceiras inteiras)"
    synonyms: ["unidade de entrega", "CD", "transportadora", "parceira"]
  - name: tipo_unidade
    expr: tipo_unidade
    comment: "frota_propria ou parceira"
    synonyms: ["tipo"]
  - name: nome
    expr: nome
    comment: "Nome do CD ou da parceira"
  - name: uf
    expr: uf
    comment: "UF do CD (nula para as parceiras)"
  - name: situacao
    expr: situacao
    comment: "Farol das últimas 4 semanas: ok, atenção (abaixo de 95%) ou crítico (abaixo de 90%)"
    synonyms: ["farol", "status", "risco"]
  - name: tendencia
    expr: tendencia
    comment: "Últimas 4 semanas contra o período: piorando, estável ou melhorando"
    synonyms: ["evolução"]
  - name: gerente
    expr: gerente
    comment: "Gerente do CD"
measures:
  - name: unidades
    expr: COUNT(1)
    comment: "Quantidade de unidades de entrega"
  - name: entregas
    expr: SUM(entregas)
    comment: "Pedidos entregues no período"
  - name: pct_no_prazo
    expr: try_divide(SUM(entregas_no_prazo) * 100.0, SUM(entregas))
    comment: "Percentual de entregas no prazo no período (SLA do cliente), de 0 a 100"
    synonyms: ["SLA", "% no prazo", "pontualidade"]
  - name: custo_total
    expr: SUM(custo_total)
    comment: "Custo de entrega do período, sem o aluguel do CD"
  - name: custo_por_entrega
    expr: try_divide(SUM(custo_total), SUM(entregas))
    comment: "Custo total dividido pelas entregas do período, em reais"
    synonyms: ["custo unitário", "CPE"]
  - name: baixas_suspeitas
    expr: SUM(baixas_suspeitas)
    comment: "Entregas com o GPS da baixa a mais de 1 km do endereço do cliente"
    synonyms: ["baixa falsa", "baixa sem entrega"]
  - name: unidades_em_risco
    expr: COUNT(1) FILTER (WHERE situacao IN ('atenção', 'crítico'))
    comment: "Unidades em atenção ou críticas"
    synonyms: ["unidades estourando o SLA", "unidades em alerta"]
  - name: unidades_criticas
    expr: COUNT(1) FILTER (WHERE situacao = 'crítico')
    synonyms: ["unidades no vermelho"]
  - name: unidades_piorando
    expr: COUNT(1) FILTER (WHERE tendencia = 'piorando')
  - name: unidades_sla_sob_suspeita
    expr: COUNT(1) FILTER (WHERE situacao = 'ok' AND baixas_suspeitas > 0)
    comment: "SLA sob suspeita: a unidade está ok no farol, mas o SLA parece bom porque tem baixa sem entrega"
    synonyms: ["SLA sob suspeita", "unidades sob suspeita"]
$$;
