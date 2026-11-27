-- Rotas da frota própria
-- As rotas planejadas pelo RoteiriZ são padronizadas: o motorista, que chega em três formatos
-- (MOT-0007, 7 e mot_0007), passa a seguir o padrão do FleetOne, mantendo-se o valor original em
-- motorista_como_veio; a placa do veículo é normalizada sem hífen e o km planejado com vírgula
-- decimal é convertido antes da tipagem. A lista de paradas é separada em uma tabela própria, com uma
-- linha por pedido e a ordem de visita.

---------- rotas ----------
CREATE OR REFRESH MATERIALIZED VIEW rotas (
  CONSTRAINT motorista_padronizado EXPECT (motorista_id RLIKE '^MOT-[0-9]{4}$') ON VIOLATION FAIL UPDATE,
  CONSTRAINT km_positivo           EXPECT (km_planejado > 0)                     ON VIOLATION FAIL UPDATE
)
COMMENT 'Rotas da frota própria: CD, motorista, veículo, km planejado e número de paradas'
AS SELECT
  _id                                                                    AS rota_id,
  _data                                                                  AS data_rota,
  cd                                                                     AS cd_id,
  'MOT-' || lpad(regexp_extract(motorista, '([0-9]+)$', 1), 4, '0')      AS motorista_id,
  motorista                                                              AS motorista_como_veio,
  veiculo._placa                                                         AS placa,
  upper(replace(veiculo._placa, '-', ''))                                AS placa_normalizada,
  saida_prevista,
  CAST(replace(km_planejado, ',', '.') AS DECIMAL(10, 2))                AS km_planejado,
  CAST(paradas._total AS INT)                                            AS total_paradas,
  arquivo
FROM lakehouse_novarota.bronze.rotas;

---------- rota_paradas ----------
CREATE OR REFRESH MATERIALIZED VIEW rota_paradas
COMMENT 'Uma linha por parada de rota: qual pedido, em que ordem'
AS SELECT
  rota_id,
  CAST(parada._seq AS INT) AS seq,
  parada._pedido           AS pedido_id
FROM (
  SELECT _id AS rota_id, explode(paradas.parada) AS parada
  FROM lakehouse_novarota.bronze.rotas
);
