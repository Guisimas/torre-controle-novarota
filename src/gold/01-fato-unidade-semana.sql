-- Fato semanal por unidade de entrega
-- A torre de controle acompanha sete unidades de entrega: a frota própria de cada um dos cinco CDs
-- e as duas transportadoras parceiras, consideradas por inteiro, de todos os CDs. Numa entrega, a
-- unidade é o CD quando a transportadora é a frota própria e, nos demais casos, a própria
-- transportadora. A grade de semanas, iniciadas na segunda-feira, vai da semana de 01/08 até a
-- semana do dia da extração, 01/11/2026, e é cruzada com as sete unidades, de modo que a semana sem
-- entrega aparece com zero. As entregas são contadas na semana em que foram realizadas, e as
-- tentativas sem sucesso e as devoluções, na semana do respectivo evento. O percentual acumulado é
-- calculado sobre as somas acumuladas de entregas, e não pela média dos percentuais semanais. O farol
-- da semana segue a regra de corte do projeto: abaixo de 90% é crítico e abaixo de 95% é atenção.

---------- unidades_de_entrega ----------
CREATE TEMPORARY VIEW unidades_de_entrega AS
SELECT * FROM VALUES
  ('CD01', 'frota_propria'),
  ('CD02', 'frota_propria'),
  ('CD03', 'frota_propria'),
  ('CD04', 'frota_propria'),
  ('CD05', 'frota_propria'),
  ('transrapido', 'parceira'),
  ('viasul', 'parceira')
AS t(unidade, tipo_unidade);

---------- semanas_do_periodo ----------
CREATE TEMPORARY VIEW semanas_do_periodo AS
SELECT explode(sequence(DATE'2026-07-27', to_date(date_trunc('WEEK', DATE'2026-11-01')), INTERVAL 1 WEEK)) AS semana;

---------- fato_unidade_semana ----------
CREATE OR REFRESH MATERIALIZED VIEW lakehouse_novarota.gold.fato_unidade_semana (
  CONSTRAINT no_prazo_dentro_das_entregas EXPECT (entregas_no_prazo <= entregas)                          ON VIOLATION FAIL UPDATE,
  CONSTRAINT pct_no_prazo_valido          EXPECT (pct_no_prazo IS NULL OR pct_no_prazo BETWEEN 0 AND 100) ON VIOLATION FAIL UPDATE
)
COMMENT 'Uma linha por unidade de entrega e semana, com o SLA do cliente, os insucessos, as baixas suspeitas e o farol'
AS WITH entregues AS (
  SELECT
    CASE WHEN transportadora = 'propria' THEN cd_id ELSE transportadora END    AS unidade,
    to_date(date_trunc('WEEK', entregue_em))                                    AS semana,
    count(*)                                                                    AS entregas,
    count_if(no_prazo)                                                          AS entregas_no_prazo,
    avg(CASE WHEN NOT no_prazo THEN dias_de_atraso END)                         AS dias_de_atraso_medio,
    avg(horas_ate_entrega)                                                      AS horas_ate_entrega_media,
    count_if(baixa_suspeita)                                                    AS baixas_suspeitas
  FROM entregas
  WHERE status_entrega = 'entregue'
  GROUP BY 1, 2
),
ocorrencias AS (
  SELECT
    CASE WHEN p.transportadora = 'propria' THEN p.cd_id ELSE p.transportadora END AS unidade,
    to_date(date_trunc('WEEK', e.ocorrido_em))                                    AS semana,
    count_if(e.tipo_evento = 'tentativa_sem_sucesso')                             AS tentativas_sem_sucesso,
    count_if(e.tipo_evento = 'devolvido')                                         AS devolvidos
  FROM eventos_entrega e
  JOIN pedidos p ON p.pedido_id = e.pedido_id
  WHERE e.tipo_evento IN ('tentativa_sem_sucesso', 'devolvido')
  GROUP BY 1, 2
),
grade AS (
  SELECT
    u.unidade,
    u.tipo_unidade,
    s.semana,
    coalesce(en.entregas, 0)               AS entregas,
    coalesce(en.entregas_no_prazo, 0)      AS entregas_no_prazo,
    en.dias_de_atraso_medio,
    en.horas_ate_entrega_media,
    coalesce(oc.tentativas_sem_sucesso, 0) AS tentativas_sem_sucesso,
    coalesce(oc.devolvidos, 0)             AS devolvidos,
    coalesce(en.baixas_suspeitas, 0)       AS baixas_suspeitas
  FROM unidades_de_entrega u
  CROSS JOIN semanas_do_periodo s
  LEFT JOIN entregues en   ON en.unidade = u.unidade AND en.semana = s.semana
  LEFT JOIN ocorrencias oc ON oc.unidade = u.unidade AND oc.semana = s.semana
),
indicadores AS (
  SELECT
    *,
    round(try_divide(entregas_no_prazo, entregas) * 100, 2)                                  AS pct_no_prazo,
    round(try_divide(sum(entregas_no_prazo) OVER (PARTITION BY unidade ORDER BY semana),
                     sum(entregas) OVER (PARTITION BY unidade ORDER BY semana)) * 100, 2)    AS pct_no_prazo_acumulado
  FROM grade
)
SELECT
  unidade,
  tipo_unidade,
  semana,
  entregas,
  entregas_no_prazo,
  pct_no_prazo,
  pct_no_prazo_acumulado,
  round(dias_de_atraso_medio, 2)    AS dias_de_atraso_medio,
  round(horas_ate_entrega_media, 1) AS horas_ate_entrega_media,
  tentativas_sem_sucesso,
  devolvidos,
  baixas_suspeitas,
  CASE WHEN entregas = 0     THEN NULL
       WHEN pct_no_prazo < 90 THEN 'crítico'
       WHEN pct_no_prazo < 95 THEN 'atenção'
       ELSE 'ok' END                AS farol_da_semana
FROM indicadores;
