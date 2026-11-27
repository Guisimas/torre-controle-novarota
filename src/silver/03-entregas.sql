-- Entregas: as três fontes de entrega viram uma
-- Os eventos de entrega chegam de três fontes com formatos distintos: o tracking do aplicativo do
-- motorista, as ocorrências da TransRápido e as da Via Sul. Cada fonte é convertida para as mesmas
-- colunas e para o vocabulário único de nove tipos de evento. No tracking, os eventos reenviados são
-- descartados pelo identificador do evento, o horário em texto UTC ou em epoch em milissegundos é
-- convertido para o horário de Brasília e as duas versões do schema, que mudou em outubro, são
-- conciliadas na posição GPS e no motivo da falha. Na TransRápido, o número do pedido sem prefixo e
-- com zeros à esquerda recebe o padrão PED com sete dígitos, a data é lida no formato brasileiro e o
-- código da ocorrência define o tipo de evento e o motivo; essa fonte não informa rota, motorista nem
-- GPS. Na Via Sul, o pedido perde o hífen, o horário ISO com fuso é convertido e o status em inglês é
-- traduzido. A tabela de entregas consolida os eventos em uma linha por pedido, com os marcos da
-- jornada, o SLA do cliente e a distância entre o GPS da baixa e o endereço do cliente, que indica as
-- baixas suspeitas quando passa de um quilômetro.

---------- eventos_tracking ----------
CREATE TEMPORARY VIEW eventos_tracking AS
WITH unicos AS (
  SELECT *,
         row_number() OVER (PARTITION BY event_id ORDER BY arquivo_modificado_em) AS ordem
  FROM lakehouse_novarota.bronze.tracking_eventos
)
SELECT
  order_id                                                                        AS pedido_id,
  'tracking'                                                                      AS origem,
  CASE event_type
    WHEN 'PEDIDO_SEPARADO'         THEN 'separado'
    WHEN 'PEDIDO_EXPEDIDO'         THEN 'expedido'
    WHEN 'COLETADO_TRANSPORTADORA' THEN 'coletado'
    WHEN 'SAIU_PARA_ENTREGA'       THEN 'saiu_para_entrega'
    WHEN 'ENTREGA_REALIZADA'       THEN 'entregue'
    WHEN 'TENTATIVA_SEM_SUCESSO'   THEN 'tentativa_sem_sucesso'
    WHEN 'DEVOLVIDO_AO_CD'         THEN 'devolvido'
  END                                                                             AS tipo_evento,
  CASE WHEN ts RLIKE '^[0-9]+$' THEN timestamp_millis(CAST(ts AS BIGINT))
       ELSE to_timestamp(ts) END                                                  AS ocorrido_em,
  upper(coalesce(failure_reason, reason))                                         AS motivo_falha,
  route_id                                                                        AS rota_id,
  driver_id                                                                       AS motorista_id,
  coalesce(geo.lat, lat)                                                          AS lat,
  coalesce(geo.lon, lon)                                                          AS lon,
  event_type                                                                      AS evento_como_veio,
  arquivo
FROM unicos
WHERE ordem = 1;

---------- eventos_transrapido ----------
CREATE TEMPORARY VIEW eventos_transrapido AS
SELECT
  'PED' || lpad(CAST(CAST(NR_PEDIDO_CLIENTE AS BIGINT) AS STRING), 7, '0')        AS pedido_id,
  'transrapido'                                                                   AS origem,
  CASE lpad(COD_OCORRENCIA, 2, '0')
    WHEN '01' THEN 'recebido_na_base'
    WHEN '02' THEN 'em_transferencia'
    WHEN '03' THEN 'saiu_para_entrega'
    WHEN '04' THEN 'entregue'
    WHEN '05' THEN 'tentativa_sem_sucesso'
    WHEN '06' THEN 'tentativa_sem_sucesso'
    WHEN '07' THEN 'tentativa_sem_sucesso'
    WHEN '08' THEN 'tentativa_sem_sucesso'
    WHEN '09' THEN 'devolvido'
  END                                                                             AS tipo_evento,
  to_timestamp(DT_OCORRENCIA, 'dd/MM/yyyy HH:mm')                                 AS ocorrido_em,
  CASE lpad(COD_OCORRENCIA, 2, '0')
    WHEN '05' THEN 'CLIENTE_AUSENTE'
    WHEN '06' THEN 'ENDERECO_NAO_LOCALIZADO'
    WHEN '07' THEN 'AREA_DE_RISCO'
    WHEN '08' THEN 'RECUSADO_PELO_CLIENTE'
  END                                                                             AS motivo_falha,
  CAST(NULL AS STRING)                                                            AS rota_id,
  CAST(NULL AS STRING)                                                            AS motorista_id,
  CAST(NULL AS DOUBLE)                                                            AS lat,
  CAST(NULL AS DOUBLE)                                                            AS lon,
  concat_ws(' ', COD_OCORRENCIA, DESC_OCORRENCIA)                                 AS evento_como_veio,
  arquivo
FROM lakehouse_novarota.bronze.transrapido_ocorrencias;

---------- eventos_viasul ----------
CREATE TEMPORARY VIEW eventos_viasul AS
SELECT
  replace(order_ref, '-', '')                                                     AS pedido_id,
  'viasul'                                                                        AS origem,
  CASE status
    WHEN 'PICKED_UP'        THEN 'recebido_na_base'
    WHEN 'IN_TRANSIT'       THEN 'em_transferencia'
    WHEN 'OUT_FOR_DELIVERY' THEN 'saiu_para_entrega'
    WHEN 'DELIVERED'        THEN 'entregue'
    WHEN 'FAILED_ATTEMPT'   THEN 'tentativa_sem_sucesso'
    WHEN 'RETURNED'         THEN 'devolvido'
  END                                                                             AS tipo_evento,
  to_timestamp(event_timestamp)                                                   AS ocorrido_em,
  upper(failure_reason)                                                           AS motivo_falha,
  CAST(NULL AS STRING)                                                            AS rota_id,
  CAST(NULL AS STRING)                                                            AS motorista_id,
  CAST(NULL AS DOUBLE)                                                            AS lat,
  CAST(NULL AS DOUBLE)                                                            AS lon,
  status                                                                          AS evento_como_veio,
  arquivo
FROM lakehouse_novarota.bronze.viasul_ocorrencias;

---------- eventos_entrega ----------
CREATE OR REFRESH MATERIALIZED VIEW eventos_entrega (
  CONSTRAINT data_do_evento     EXPECT (ocorrido_em IS NOT NULL)                                   ON VIOLATION FAIL UPDATE,
  CONSTRAINT evento_conhecido   EXPECT (tipo_evento IN ('separado', 'expedido', 'coletado', 'recebido_na_base',
                                                        'em_transferencia', 'saiu_para_entrega', 'entregue',
                                                        'tentativa_sem_sucesso', 'devolvido'))     ON VIOLATION FAIL UPDATE,
  CONSTRAINT pedido_padronizado EXPECT (pedido_id RLIKE '^PED[0-9]{7}$')                           ON VIOLATION FAIL UPDATE
)
COMMENT 'Todos os eventos de entrega do tracking, da TransRápido e da Via Sul, num vocabulário único e no horário de Brasília'
AS WITH eventos AS (
  SELECT * FROM eventos_tracking
  UNION ALL
  SELECT * FROM eventos_transrapido
  UNION ALL
  SELECT * FROM eventos_viasul
)
SELECT
  concat_ws('-', origem, pedido_id, date_format(ocorrido_em, 'yyyyMMddHHmmss'), tipo_evento) AS evento_id,
  *
FROM eventos;

---------- entregas ----------
CREATE OR REFRESH MATERIALIZED VIEW entregas (
  CONSTRAINT achou_o_pedido EXPECT (data_pedido IS NOT NULL) ON VIOLATION FAIL UPDATE
)
COMMENT 'Uma linha por pedido entregue, devolvido ou em trânsito, com os marcos da entrega, o SLA do cliente e a distância da baixa'
AS WITH marcos AS (
  SELECT
    pedido_id,
    min(CASE WHEN tipo_evento = 'separado' THEN ocorrido_em END)                                    AS separado_em,
    min(CASE WHEN tipo_evento IN ('expedido', 'coletado') THEN ocorrido_em END)                     AS saida_cd_em,
    min(CASE WHEN tipo_evento = 'entregue' THEN ocorrido_em END)                                    AS entregue_em,
    min(CASE WHEN tipo_evento = 'devolvido' THEN ocorrido_em END)                                   AS devolvido_em,
    count_if(tipo_evento = 'tentativa_sem_sucesso')                                                 AS tentativas_sem_sucesso,
    min_by(rota_id, CASE WHEN tipo_evento = 'entregue' THEN ocorrido_em END)                        AS rota_id,
    min_by(motorista_id, CASE WHEN tipo_evento = 'entregue' THEN ocorrido_em END)                   AS motorista_id,
    min_by(lat, CASE WHEN tipo_evento = 'entregue' THEN ocorrido_em END)                            AS lat_baixa,
    min_by(lon, CASE WHEN tipo_evento = 'entregue' THEN ocorrido_em END)                            AS lon_baixa
  FROM eventos_entrega
  GROUP BY pedido_id
),
juntos AS (
  SELECT
    m.*,
    p.transportadora,
    p.cd_id,
    p.uf,
    p.regiao,
    p.cliente_id,
    p.data_pedido,
    p.data_prometida,
    c.latitude  AS lat_cliente,
    c.longitude AS lon_cliente,
    CASE WHEN m.entregue_em IS NOT NULL THEN 'entregue'
         WHEN m.devolvido_em IS NOT NULL THEN 'devolvido'
         ELSE 'em_transito' END AS status_entrega
  FROM marcos m
  LEFT JOIN pedidos p  ON p.pedido_id = m.pedido_id
  LEFT JOIN clientes c ON c.cliente_id = p.cliente_id
),
distancia AS (
  SELECT *,
         2 * 6371 * asin(sqrt(
           pow(sin(radians(lat_baixa - lat_cliente) / 2), 2) +
           cos(radians(lat_cliente)) * cos(radians(lat_baixa)) * pow(sin(radians(lon_baixa - lon_cliente) / 2), 2))) AS distancia_km
  FROM juntos
)
SELECT
  pedido_id,
  status_entrega,
  transportadora,
  cd_id,
  uf,
  regiao,
  cliente_id,
  data_pedido,
  data_prometida,
  separado_em,
  saida_cd_em,
  entregue_em,
  devolvido_em,
  tentativas_sem_sucesso,
  rota_id,
  motorista_id,
  CASE WHEN status_entrega = 'entregue' THEN to_date(entregue_em) <= data_prometida END                     AS no_prazo,
  CASE WHEN status_entrega = 'entregue'
       THEN greatest(datediff(to_date(entregue_em), data_prometida), 0) END                                 AS dias_de_atraso,
  CASE WHEN status_entrega = 'entregue'
       THEN round((unix_timestamp(entregue_em) - unix_timestamp(data_pedido)) / 3600.0, 1) END              AS horas_ate_entrega,
  lat_baixa,
  lon_baixa,
  lat_cliente,
  lon_cliente,
  round(distancia_km, 3)                                                                                    AS distancia_baixa_km,
  coalesce(distancia_km > 1, false)                                                                         AS baixa_suspeita
FROM distancia;
