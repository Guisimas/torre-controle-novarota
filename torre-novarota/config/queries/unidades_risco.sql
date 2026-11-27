-- As 7 unidades de entrega da pior para a melhor (% das ultimas 4 semanas), com o SAC dos ultimos 30 dias.
-- sla_sob_suspeita: situacao ok, mas com baixas suspeitas (parte das entregas no prazo pode nao ter acontecido).
WITH abertas AS (
  SELECT CASE WHEN transportadora = 'propria' THEN cd_id ELSE transportadora END AS unidade,
         count(*) AS atrasadas_em_aberto
  FROM lakehouse_novarota.silver.entregas
  WHERE status_entrega = 'em_transito' AND data_prometida < DATE'2026-11-01'
  GROUP BY 1
),
sac AS (
  SELECT CASE WHEN e.transportadora = 'propria' THEN e.cd_id ELSE e.transportadora END AS unidade,
         s.categoria,
         count(*) AS chamados
  FROM lakehouse_novarota.gold.sac_classificado s
  JOIN lakehouse_novarota.silver.entregas e ON e.pedido_id = s.pedido_id
  WHERE s.aberto_em >= DATE'2026-10-02'
    AND s.categoria NOT IN ('elogio', 'outros')
  GROUP BY 1, 2
),
sac_unidade AS (
  SELECT unidade,
         max_by(categoria, chamados)                                              AS categoria_sac_mais_frequente,
         coalesce(sum(CASE WHEN categoria = 'atraso' THEN chamados END), 0)       AS tickets_atraso,
         coalesce(sum(CASE WHEN categoria = 'nao_recebido' THEN chamados END), 0) AS tickets_nao_recebido
  FROM sac
  GROUP BY unidade
)
SELECT
  u.unidade,
  u.tipo_unidade,
  u.nome,
  u.entregas,
  CAST(u.pct_no_prazo / 100 AS DOUBLE)                   AS pct_no_prazo,
  CAST(u.pct_no_prazo_ultimas_4_semanas / 100 AS DOUBLE) AS pct_no_prazo_4_semanas,
  u.tendencia,
  CAST(u.custo_por_entrega AS DOUBLE)                    AS custo_por_entrega,
  u.baixas_suspeitas,
  u.situacao,
  u.situacao = 'ok' AND u.baixas_suspeitas > 0           AS sla_sob_suspeita,
  coalesce(a.atrasadas_em_aberto, 0)                     AS atrasadas_em_aberto,
  s.categoria_sac_mais_frequente,
  coalesce(s.tickets_atraso, 0)                          AS tickets_atraso,
  coalesce(s.tickets_nao_recebido, 0)                    AS tickets_nao_recebido
FROM lakehouse_novarota.gold.unidade_situacao_atual u
LEFT JOIN abertas a     ON a.unidade = u.unidade
LEFT JOIN sac_unidade s ON s.unidade = u.unidade
ORDER BY u.pct_no_prazo_ultimas_4_semanas ASC
