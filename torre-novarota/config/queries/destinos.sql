-- CDs de frota propria em atencao ou critico (parceira nao recebe motorista), ordenados pelos atrasos por semana
-- nas ultimas 4 semanas: (entregas - entregas no prazo) / 4.
WITH ultimas AS (
  SELECT unidade,
         sum(entregas)          AS entregas_4s,
         sum(entregas_no_prazo) AS no_prazo_4s
  FROM lakehouse_novarota.gold.fato_unidade_semana
  WHERE semana >= DATE'2026-10-05'
  GROUP BY unidade
),
abertas AS (
  SELECT cd_id AS unidade, count(*) AS atrasadas_em_aberto
  FROM lakehouse_novarota.silver.entregas
  WHERE status_entrega = 'em_transito'
    AND data_prometida < DATE'2026-11-01'
    AND transportadora = 'propria'
  GROUP BY cd_id
)
SELECT
  u.unidade                                             AS cd_id,
  u.nome,
  u.situacao,
  CAST((l.entregas_4s - l.no_prazo_4s) / 4.0 AS DOUBLE) AS atrasos_por_semana,
  CAST(l.entregas_4s / 4.0 AS DOUBLE)                   AS entregas_por_semana,
  CAST(l.no_prazo_4s / l.entregas_4s AS DOUBLE)         AS pct_no_prazo_4_semanas,
  coalesce(a.atrasadas_em_aberto, 0)                    AS atrasadas_em_aberto,
  cd.latitude,
  cd.longitude
FROM lakehouse_novarota.gold.unidade_situacao_atual u
JOIN ultimas l                                         ON l.unidade = u.unidade
JOIN lakehouse_novarota.silver.centros_distribuicao cd ON cd.cd_id = u.unidade
LEFT JOIN abertas a                                    ON a.unidade = u.unidade
WHERE u.situacao IN ('atenção', 'crítico')
  AND u.tipo_unidade = 'frota_propria'
ORDER BY atrasos_por_semana DESC
