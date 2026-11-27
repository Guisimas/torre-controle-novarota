-- KPIs da tela de unidades em risco: hoje = 2026-11-01, ultimas 4 semanas a partir de 2026-10-05, razoes SUM/SUM.
WITH semanas AS (
  SELECT
    sum(entregas)                                                        AS entregas,
    sum(entregas_no_prazo)                                               AS no_prazo,
    sum(CASE WHEN semana >= DATE'2026-10-05' THEN entregas END)          AS entregas_4s,
    sum(CASE WHEN semana >= DATE'2026-10-05' THEN entregas_no_prazo END) AS no_prazo_4s,
    sum(baixas_suspeitas)                                                AS baixas_suspeitas
  FROM lakehouse_novarota.gold.fato_unidade_semana
),
custo AS (
  SELECT sum(custo_total) AS custo_total FROM lakehouse_novarota.gold.fato_custo_mes
),
farol AS (
  SELECT
    count_if(situacao IN ('atenção', 'crítico')) AS unidades_em_risco,
    count_if(situacao = 'crítico')               AS unidades_criticas
  FROM lakehouse_novarota.gold.unidade_situacao_atual
),
abertas AS (
  SELECT count(*) AS atrasadas_em_aberto
  FROM lakehouse_novarota.silver.entregas
  WHERE status_entrega = 'em_transito' AND data_prometida < DATE'2026-11-01'
)
SELECT
  f.unidades_em_risco,
  f.unidades_criticas,
  s.entregas,
  CAST(s.no_prazo / s.entregas AS DOUBLE)       AS pct_no_prazo,
  CAST(s.no_prazo_4s / s.entregas_4s AS DOUBLE) AS pct_no_prazo_4_semanas,
  a.atrasadas_em_aberto,
  s.baixas_suspeitas,
  CAST(c.custo_total / s.entregas AS DOUBLE)    AS custo_por_entrega
FROM semanas s
CROSS JOIN custo c
CROSS JOIN farol f
CROSS JOIN abertas a
