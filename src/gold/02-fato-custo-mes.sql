-- Fato mensal de custo por unidade de entrega
-- Os lançamentos de custo da silver são consolidados por unidade de entrega e mês de competência,
-- de agosto até o mês do dia da extração, com o mês sem custo apresentado com zero. Na frota própria,
-- o custo do CD é aberto nas categorias de combustível, frete agregado, pedágio, folha dos motoristas
-- e manutenção; o aluguel do galpão é apresentado em coluna separada e não compõe o custo total, por
-- não ser custo de entrega. Nas parceiras, o custo é a fatura bruta do frete da transportadora,
-- atribuída pela transportadora do lançamento; a multa contratual depende dos contratos em PDF e é
-- tratada em etapa posterior. A fatura da última semana de outubro tem competência em 01/11 e por
-- isso permanece em novembro. O custo por entrega divide o custo total pelas entregas realizadas no
-- mês.

---------- meses_do_periodo ----------
CREATE TEMPORARY VIEW meses_do_periodo AS
SELECT explode(sequence(DATE'2026-08-01', trunc(DATE'2026-11-01', 'MM'), INTERVAL 1 MONTH)) AS mes;

---------- fato_custo_mes ----------
CREATE OR REFRESH MATERIALIZED VIEW lakehouse_novarota.gold.fato_custo_mes (
  CONSTRAINT custo_nao_negativo EXPECT (custo_total >= 0) ON VIOLATION FAIL UPDATE
)
COMMENT 'Uma linha por unidade de entrega e mês, com o custo por categoria, o custo total sem aluguel e o custo por entrega'
AS WITH custos AS (
  SELECT
    CASE WHEN categoria = 'frete_transportadora' THEN transportadora ELSE cd_id END AS unidade,
    trunc(data_competencia, 'MM')                                                   AS mes,
    sum(CASE WHEN categoria = 'combustivel'          THEN valor END)                AS custo_combustivel,
    sum(CASE WHEN categoria = 'frete_agregado'       THEN valor END)                AS custo_agregado,
    sum(CASE WHEN categoria = 'pedagio'              THEN valor END)                AS custo_pedagio,
    sum(CASE WHEN categoria = 'folha_motoristas'     THEN valor END)                AS custo_folha,
    sum(CASE WHEN categoria = 'manutencao_frota'     THEN valor END)                AS custo_manutencao,
    sum(CASE WHEN categoria = 'frete_transportadora' THEN valor END)                AS custo_transportadora,
    sum(CASE WHEN categoria = 'aluguel_cd'           THEN valor END)                AS aluguel_cd
  FROM lancamentos_custo
  GROUP BY 1, 2
),
entregues AS (
  SELECT
    CASE WHEN transportadora = 'propria' THEN cd_id ELSE transportadora END AS unidade,
    trunc(to_date(entregue_em), 'MM')                                        AS mes,
    count(*)                                                                 AS entregas
  FROM entregas
  WHERE status_entrega = 'entregue'
  GROUP BY 1, 2
),
grade AS (
  SELECT
    u.unidade,
    u.tipo_unidade,
    m.mes,
    coalesce(c.custo_combustivel, 0)    AS custo_combustivel,
    coalesce(c.custo_agregado, 0)       AS custo_agregado,
    coalesce(c.custo_pedagio, 0)        AS custo_pedagio,
    coalesce(c.custo_folha, 0)          AS custo_folha,
    coalesce(c.custo_manutencao, 0)     AS custo_manutencao,
    coalesce(c.custo_transportadora, 0) AS custo_transportadora,
    coalesce(c.aluguel_cd, 0)           AS aluguel_cd,
    coalesce(e.entregas, 0)             AS entregas
  FROM unidades_de_entrega u
  CROSS JOIN meses_do_periodo m
  LEFT JOIN custos c    ON c.unidade = u.unidade AND c.mes = m.mes
  LEFT JOIN entregues e ON e.unidade = u.unidade AND e.mes = m.mes
),
totais AS (
  SELECT
    *,
    custo_combustivel + custo_agregado + custo_pedagio + custo_folha
      + custo_manutencao + custo_transportadora AS custo_total
  FROM grade
)
SELECT
  unidade,
  tipo_unidade,
  mes,
  custo_combustivel,
  custo_agregado,
  custo_pedagio,
  custo_folha,
  custo_manutencao,
  custo_transportadora,
  custo_total,
  aluguel_cd,
  entregas,
  round(try_divide(custo_total, entregas), 2) AS custo_por_entrega
FROM totais;
