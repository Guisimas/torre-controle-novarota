-- Pedidos: o ERP depois da faxina
-- A exportação do ERP repete pedidos, tanto em linhas idênticas quanto em versões com o status
-- antigo; permanece apenas a versão com a atualização mais recente de cada pedido. As datas chegam em
-- quatro formatos para o pedido e em dois para a data prometida, e são convertidas pela primeira
-- interpretação válida. O status, escrito de dezessete maneiras, e a transportadora, escrita de nove,
-- são reduzidos aos vocabulários do projeto, mantendo-se o status original em status_como_veio. O CD
-- de origem, informado por código ou pelo nome da cidade, é convertido para o código do WMS por meio
-- do cadastro de centros de distribuição. O cliente sem prefixo recebe o padrão CLI com seis dígitos,
-- os valores no formato brasileiro têm o separador decimal corrigido antes da tipagem, a UF passa a
-- maiúsculas, a região é derivada da UF e a cidade de destino é a do cadastro do cliente.

---------- pedidos ----------
CREATE OR REFRESH MATERIALIZED VIEW pedidos (
  CONSTRAINT data_pedido_valida     EXPECT (data_pedido IS NOT NULL)                                              ON VIOLATION FAIL UPDATE,
  CONSTRAINT data_prometida_valida  EXPECT (data_prometida IS NOT NULL)                                           ON VIOLATION FAIL UPDATE,
  CONSTRAINT status_conhecido       EXPECT (status IN ('entregue', 'cancelado', 'devolvido', 'em_transporte',
                                                       'separado', 'aguardando_separacao'))                      ON VIOLATION FAIL UPDATE,
  CONSTRAINT transportadora_conhecida EXPECT (transportadora IN ('propria', 'transrapido', 'viasul'))             ON VIOLATION FAIL UPDATE,
  CONSTRAINT cd_conhecido           EXPECT (cd_id IN ('CD01', 'CD02', 'CD03', 'CD04', 'CD05'))                    ON VIOLATION FAIL UPDATE,
  CONSTRAINT valor_positivo         EXPECT (valor_produtos > 0)                                                   ON VIOLATION FAIL UPDATE
)
COMMENT 'Um pedido por linha, na versão mais recente do ERP, com status, transportadora, CD, cliente e região padronizados'
AS WITH tipado AS (
  SELECT *,
         coalesce(try_to_timestamp(data_pedido, 'yyyy-MM-dd HH:mm:ss'),
                  try_to_timestamp(data_pedido, 'dd/MM/yyyy HH:mm'),
                  try_to_timestamp(data_pedido, "yyyy-MM-dd'T'HH:mm:ss"),
                  try_to_timestamp(data_pedido, 'dd-MM-yyyy HH:mm:ss'))         AS data_pedido_ts,
         coalesce(try_to_timestamp(atualizado_em, 'yyyy-MM-dd HH:mm:ss'),
                  try_to_timestamp(atualizado_em, 'dd/MM/yyyy HH:mm'),
                  try_to_timestamp(atualizado_em, "yyyy-MM-dd'T'HH:mm:ss"),
                  try_to_timestamp(atualizado_em, 'dd-MM-yyyy HH:mm:ss'))       AS atualizado_em_ts
  FROM lakehouse_novarota.bronze.pedidos
),
ultimo AS (
  SELECT *,
         row_number() OVER (PARTITION BY pedido_id ORDER BY atualizado_em_ts DESC) AS ordem
  FROM tipado
)
SELECT
  u.pedido_id,
  CASE WHEN u.cliente_id LIKE 'CLI%' THEN u.cliente_id ELSE 'CLI' || lpad(u.cliente_id, 6, '0') END   AS cliente_id,
  CASE WHEN upper(u.cd_origem) LIKE 'CD%' THEN upper(replace(u.cd_origem, '-', '')) ELSE cd.cd_id END AS cd_id,
  u.data_pedido_ts                                                                                   AS data_pedido,
  coalesce(try_to_date(u.data_prometida, 'yyyy-MM-dd'), try_to_date(u.data_prometida, 'dd/MM/yyyy')) AS data_prometida,
  CASE
    WHEN upper(trim(u.status)) LIKE 'ENTREGUE%'    THEN 'entregue'
    WHEN upper(trim(u.status)) LIKE 'CANCELADO%'   THEN 'cancelado'
    WHEN upper(trim(u.status)) LIKE 'DEVOLVIDO%'   THEN 'devolvido'
    WHEN upper(trim(u.status)) LIKE 'EM%TRANS%'    THEN 'em_transporte'
    WHEN upper(trim(u.status)) LIKE 'AGUARDANDO%'  THEN 'aguardando_separacao'
    WHEN upper(trim(u.status)) LIKE 'SEPARADO%'    THEN 'separado'
  END                                                                                                AS status,
  u.status                                                                                           AS status_como_veio,
  CASE
    WHEN replace(upper(u.transportadora), ' ', '') LIKE '%PR_PRIA%'   THEN 'propria'
    WHEN replace(upper(u.transportadora), ' ', '') LIKE 'TRANSR_PIDO%' THEN 'transrapido'
    WHEN replace(upper(u.transportadora), ' ', '') LIKE 'VIASUL%'     THEN 'viasul'
  END                                                                                                AS transportadora,
  u.modalidade,
  CAST(u.qtd_itens AS INT)                                                                           AS qtd_itens,
  CAST(u.peso_kg AS DECIMAL(10, 2))                                                                  AS peso_kg,
  CAST(CASE WHEN u.valor_produtos LIKE '%,%'
            THEN replace(replace(u.valor_produtos, '.', ''), ',', '.')
            ELSE u.valor_produtos END AS DECIMAL(12, 2))                                             AS valor_produtos,
  CAST(CASE WHEN u.valor_frete LIKE '%,%'
            THEN replace(replace(u.valor_frete, '.', ''), ',', '.')
            ELSE u.valor_frete END AS DECIMAL(12, 2))                                                AS valor_frete,
  u.motivo_cancelamento,
  coalesce(cli.cidade, u.cidade_destino)                                                             AS cidade_destino,
  upper(u.uf_destino)                                                                                AS uf,
  CASE
    WHEN upper(u.uf_destino) IN ('SP', 'RJ', 'MG', 'ES')                               THEN 'Sudeste'
    WHEN upper(u.uf_destino) IN ('PR', 'SC', 'RS')                                     THEN 'Sul'
    WHEN upper(u.uf_destino) IN ('GO', 'DF', 'MS', 'MT')                               THEN 'Centro-Oeste'
    WHEN upper(u.uf_destino) IN ('BA', 'PE', 'CE', 'RN', 'PB', 'AL', 'MA', 'PI', 'SE') THEN 'Nordeste'
    WHEN upper(u.uf_destino) IN ('PA', 'AM', 'RO', 'AC', 'AP', 'RR', 'TO')             THEN 'Norte'
  END                                                                                                AS regiao,
  regexp_replace(u.cep_destino, '[^0-9]', '')                                                        AS cep_destino,
  u.atualizado_em_ts                                                                                 AS atualizado_em,
  u.arquivo
FROM ultimo u
LEFT JOIN centros_distribuicao cd
  ON cd.nome = 'CD ' || u.cd_origem
LEFT JOIN clientes cli
  ON cli.cliente_id = CASE WHEN u.cliente_id LIKE 'CLI%' THEN u.cliente_id ELSE 'CLI' || lpad(u.cliente_id, 6, '0') END
WHERE u.ordem = 1;
