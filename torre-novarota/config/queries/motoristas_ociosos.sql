-- Motoristas de frota propria (sem os temporarios, ja desligados) com ocupacao abaixo de 60% nas ultimas 4 semanas.
-- Ocupacao = paradas / (rotas x capacidade de paradas do veiculo atual). Custo por parada = lancamentos das rotas / paradas.
WITH semanas AS (
  SELECT
    ms.motorista_id,
    m.nome,
    m.cd_id,
    m.vinculo,
    m.temporario,
    v.tipo               AS tipo_veiculo,
    v.capacidade_paradas,
    sum(ms.rotas)        AS rotas,
    sum(ms.paradas)      AS paradas
  FROM lakehouse_novarota.gold.motorista_semana ms
  JOIN lakehouse_novarota.silver.motoristas m ON m.motorista_id = ms.motorista_id
  JOIN lakehouse_novarota.silver.veiculos v   ON v.placa_normalizada = m.placa_normalizada
  WHERE ms.semana >= DATE'2026-10-05'
  GROUP BY ms.motorista_id, m.nome, m.cd_id, m.vinculo, m.temporario, v.tipo, v.capacidade_paradas
),
custo_rotas AS (
  SELECT r.motorista_id, sum(l.valor) AS custo_rotas
  FROM lakehouse_novarota.silver.rotas r
  JOIN lakehouse_novarota.silver.lancamentos_custo l ON l.rota_id = r.rota_id
  WHERE r.data_rota >= DATE'2026-10-05'
  GROUP BY r.motorista_id
),
com_cd AS (
  SELECT
    s.*,
    s.rotas * s.capacidade_paradas                                   AS capacidade_motorista,
    sum(s.paradas) OVER (PARTITION BY s.cd_id)                       AS paradas_cd,
    sum(s.rotas * s.capacidade_paradas) OVER (PARTITION BY s.cd_id)  AS capacidade_cd
  FROM semanas s
  WHERE NOT s.temporario
)
SELECT
  c.motorista_id,
  c.nome,
  c.cd_id,
  c.vinculo,
  c.temporario,
  c.tipo_veiculo,
  CAST(c.capacidade_paradas AS INT)                            AS capacidade_paradas,
  CAST(c.rotas / 4.0 AS DOUBLE)                                AS rotas_por_semana,
  CAST(c.paradas / c.rotas AS DOUBLE)                          AS paradas_por_rota,
  CAST(c.paradas / (c.rotas * c.capacidade_paradas) AS DOUBLE) AS ocupacao,
  CAST(try_divide(cr.custo_rotas, c.paradas) AS DOUBLE)        AS custo_por_parada,
  CAST(c.paradas_cd AS BIGINT)                                 AS paradas_cd,
  CAST(c.capacidade_cd AS BIGINT)                              AS capacidade_cd,
  CAST(c.capacidade_motorista AS BIGINT)                       AS capacidade_motorista,
  cd.latitude                                                  AS latitude_cd,
  cd.longitude                                                 AS longitude_cd
FROM com_cd c
JOIN lakehouse_novarota.silver.centros_distribuicao cd ON cd.cd_id = c.cd_id
LEFT JOIN custo_rotas cr ON cr.motorista_id = c.motorista_id
WHERE c.paradas / (c.rotas * c.capacidade_paradas) < 0.6
ORDER BY ocupacao ASC
