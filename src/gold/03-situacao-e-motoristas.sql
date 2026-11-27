-- Situação atual das unidades e desempenho semanal dos motoristas
-- A situação atual apresenta a fotografia de cada unidade de entrega no dia da extração: o cadastro
-- do CD, ou, para as parceiras, o nome da transportadora e as UFs em que ela entregou, e os
-- indicadores do período inteiro e das últimas quatro semanas, iniciadas em 05/10. A tendência
-- compara as últimas quatro semanas com o período: uma queda de um ponto ou mais indica piora, e uma
-- alta de um ponto ou mais indica melhora. A situação aplica a regra de corte do farol às últimas
-- quatro semanas, e o custo por entrega divide o custo total do período pelas entregas do período. O
-- desempenho dos motoristas é apresentado por semana, somente nas semanas em que houve rota, com as
-- rotas, as paradas, a capacidade de paradas dos veículos das rotas e a ocupação, que divide as
-- paradas pela capacidade, o km planejado, as entregas, o SLA, as baixas suspeitas e os chamados do SAC
-- sobre pedidos entregues pelo motorista. O indicador sla_sob_suspeita identifica o motorista com SLA
-- de 95% ou mais numa semana em que registra baixas a mais de 1 km do endereço do cliente: o SLA
-- parece bom porque há baixa sem entrega.

---------- unidade_situacao_atual ----------
CREATE OR REFRESH MATERIALIZED VIEW lakehouse_novarota.gold.unidade_situacao_atual
COMMENT 'A fotografia de hoje de cada unidade de entrega: cadastro, SLA do período e das últimas 4 semanas, tendência, custo e situação'
AS WITH semanal AS (
  SELECT
    unidade,
    tipo_unidade,
    sum(entregas)                                                          AS entregas,
    sum(entregas_no_prazo)                                                 AS entregas_no_prazo,
    sum(CASE WHEN semana >= DATE'2026-10-05' THEN entregas END)            AS entregas_ultimas_4_semanas,
    sum(CASE WHEN semana >= DATE'2026-10-05' THEN entregas_no_prazo END)   AS no_prazo_ultimas_4_semanas,
    sum(tentativas_sem_sucesso)                                            AS tentativas_sem_sucesso,
    sum(devolvidos)                                                        AS devolvidos,
    sum(baixas_suspeitas)                                                  AS baixas_suspeitas
  FROM lakehouse_novarota.gold.fato_unidade_semana
  GROUP BY 1, 2
),
custo AS (
  SELECT unidade, sum(custo_total) AS custo_total
  FROM lakehouse_novarota.gold.fato_custo_mes
  GROUP BY 1
),
atraso AS (
  SELECT
    CASE WHEN transportadora = 'propria' THEN cd_id ELSE transportadora END AS unidade,
    avg(CASE WHEN NOT no_prazo THEN dias_de_atraso END)                     AS dias_de_atraso_medio
  FROM entregas
  WHERE status_entrega = 'entregue'
  GROUP BY 1
),
ufs_parceiras AS (
  SELECT transportadora AS unidade, array_sort(collect_set(uf)) AS ufs_atendidas
  FROM entregas
  WHERE status_entrega = 'entregue' AND transportadora <> 'propria'
  GROUP BY 1
),
kpis AS (
  SELECT
    s.*,
    round(try_divide(s.entregas_no_prazo, s.entregas) * 100, 2)                                    AS pct_no_prazo,
    round(try_divide(s.no_prazo_ultimas_4_semanas, s.entregas_ultimas_4_semanas) * 100, 2)         AS pct_no_prazo_ultimas_4_semanas,
    round(a.dias_de_atraso_medio, 2)                                                               AS dias_de_atraso_medio,
    round(try_divide(s.tentativas_sem_sucesso, s.entregas + s.tentativas_sem_sucesso) * 100, 2)    AS pct_insucesso,
    coalesce(c.custo_total, 0)                                                                     AS custo_total,
    round(try_divide(coalesce(c.custo_total, 0), s.entregas), 2)                                   AS custo_por_entrega
  FROM semanal s
  LEFT JOIN custo c  ON c.unidade = s.unidade
  LEFT JOIN atraso a ON a.unidade = s.unidade
)
SELECT
  k.unidade,
  k.tipo_unidade,
  CASE k.unidade WHEN 'transrapido' THEN 'TransRápido'
                 WHEN 'viasul'      THEN 'Via Sul'
                 ELSE cd.nome END                                         AS nome,
  cd.cidade,
  cd.uf,
  cd.horario_corte,
  cd.capacidade_pedidos_dia,
  cd.gerente,
  coalesce(cd.ufs_atendidas, up.ufs_atendidas)                            AS ufs_atendidas,
  k.entregas,
  k.entregas_no_prazo,
  k.pct_no_prazo,
  k.pct_no_prazo_ultimas_4_semanas,
  CASE WHEN k.pct_no_prazo_ultimas_4_semanas - k.pct_no_prazo <= -1 THEN 'piorando'
       WHEN k.pct_no_prazo_ultimas_4_semanas - k.pct_no_prazo >= 1  THEN 'melhorando'
       ELSE 'estável' END                                                 AS tendencia,
  k.dias_de_atraso_medio,
  k.pct_insucesso,
  k.devolvidos,
  k.custo_total,
  k.custo_por_entrega,
  k.baixas_suspeitas,
  CASE WHEN k.pct_no_prazo_ultimas_4_semanas < 90 THEN 'crítico'
       WHEN k.pct_no_prazo_ultimas_4_semanas < 95 THEN 'atenção'
       ELSE 'ok' END                                                      AS situacao
FROM kpis k
LEFT JOIN centros_distribuicao cd ON cd.cd_id = k.unidade
LEFT JOIN ufs_parceiras up        ON up.unidade = k.unidade;

---------- motorista_semana ----------
CREATE OR REFRESH MATERIALIZED VIEW lakehouse_novarota.gold.motorista_semana (
  CONSTRAINT no_prazo_dentro_das_entregas EXPECT (entregas_no_prazo <= entregas) ON VIOLATION FAIL UPDATE
)
COMMENT 'Uma linha por motorista e semana com rota: rotas, paradas, entregas, SLA, baixas suspeitas, SLA sob suspeita, chamados do SAC e o SLA do CD'
AS WITH rotas_semana AS (
  SELECT
    r.motorista_id,
    to_date(date_trunc('WEEK', r.data_rota))    AS semana,
    count(DISTINCT r.rota_id)                   AS rotas,
    sum(r.km_planejado)                         AS km_planejado,
    sum(CAST(v.capacidade_paradas AS INT))      AS capacidade_paradas
  FROM rotas r
  LEFT JOIN veiculos v ON v.placa_normalizada = r.placa_normalizada
  GROUP BY 1, 2
),
paradas_semana AS (
  SELECT
    r.motorista_id,
    to_date(date_trunc('WEEK', r.data_rota)) AS semana,
    count(*)                                 AS paradas
  FROM rota_paradas p
  JOIN rotas r ON r.rota_id = p.rota_id
  GROUP BY 1, 2
),
entregas_semana AS (
  SELECT
    motorista_id,
    to_date(date_trunc('WEEK', entregue_em)) AS semana,
    count(*)                                 AS entregas,
    count_if(no_prazo)                       AS entregas_no_prazo,
    count_if(baixa_suspeita)                 AS baixas_suspeitas
  FROM entregas
  WHERE status_entrega = 'entregue' AND motorista_id IS NOT NULL
  GROUP BY 1, 2
),
tentativas_semana AS (
  SELECT
    motorista_id,
    to_date(date_trunc('WEEK', ocorrido_em)) AS semana,
    count(*)                                 AS tentativas_sem_sucesso
  FROM eventos_entrega
  WHERE tipo_evento = 'tentativa_sem_sucesso' AND motorista_id IS NOT NULL
  GROUP BY 1, 2
),
tickets_semana AS (
  SELECT
    e.motorista_id,
    to_date(date_trunc('WEEK', e.entregue_em)) AS semana,
    count(DISTINCT t.protocolo)                AS tickets_sac
  FROM sac_tickets t
  JOIN entregas e ON e.pedido_id = t.pedido_id
  WHERE e.status_entrega = 'entregue' AND e.motorista_id IS NOT NULL
  GROUP BY 1, 2
),
juntos AS (
  SELECT
    rs.motorista_id,
    m.nome,
    m.vinculo,
    m.temporario,
    m.cd_id,
    rs.semana,
    rs.rotas,
    coalesce(ps.paradas, 0)                AS paradas,
    rs.capacidade_paradas,
    rs.km_planejado,
    coalesce(es.entregas, 0)               AS entregas,
    coalesce(ts.tentativas_sem_sucesso, 0) AS tentativas_sem_sucesso,
    coalesce(es.entregas_no_prazo, 0)      AS entregas_no_prazo,
    coalesce(es.baixas_suspeitas, 0)       AS baixas_suspeitas,
    coalesce(tk.tickets_sac, 0)            AS tickets_sac,
    f.pct_no_prazo                         AS pct_no_prazo_do_cd
  FROM rotas_semana rs
  LEFT JOIN motoristas m         ON m.motorista_id = rs.motorista_id
  LEFT JOIN paradas_semana ps    ON ps.motorista_id = rs.motorista_id AND ps.semana = rs.semana
  LEFT JOIN entregas_semana es   ON es.motorista_id = rs.motorista_id AND es.semana = rs.semana
  LEFT JOIN tentativas_semana ts ON ts.motorista_id = rs.motorista_id AND ts.semana = rs.semana
  LEFT JOIN tickets_semana tk    ON tk.motorista_id = rs.motorista_id AND tk.semana = rs.semana
  LEFT JOIN lakehouse_novarota.gold.fato_unidade_semana f
                                 ON f.unidade = m.cd_id AND f.semana = rs.semana
),
indicadores AS (
  SELECT
    *,
    round(try_divide(tentativas_sem_sucesso, entregas + tentativas_sem_sucesso) * 100, 2) AS pct_insucesso,
    round(try_divide(entregas_no_prazo, entregas) * 100, 2)                               AS pct_no_prazo
  FROM juntos
)
SELECT
  motorista_id,
  nome,
  vinculo,
  temporario,
  cd_id,
  semana,
  rotas,
  paradas,
  capacidade_paradas,
  round(try_divide(paradas, capacidade_paradas) * 100, 2) AS pct_ocupacao,
  km_planejado,
  entregas,
  tentativas_sem_sucesso,
  pct_insucesso,
  entregas_no_prazo,
  pct_no_prazo,
  baixas_suspeitas,
  tickets_sac,
  pct_no_prazo_do_cd,
  coalesce(pct_no_prazo >= 95 AND baixas_suspeitas > 0, false) AS sla_sob_suspeita
FROM indicadores;
