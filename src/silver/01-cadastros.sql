-- Cadastros: quem é quem
-- Os cadastros formam os de-para da integração entre os sistemas. Os centros de distribuição do WMS
-- chegam em XML e são apenas achatados, com o código do CD como chave e as coordenadas tipadas. Os
-- clientes do CRM são lidos de um intervalo do Excel que inclui linhas vazias e a linha de total,
-- descartadas pelo filtro do prefixo CLI; os clientes duplicados são reduzidos a um registro,
-- preferindo o e-mail em minúsculas. O CPF passa a conter somente dígitos, com os zeros à esquerda
-- restaurados, inclusive quando o valor foi gravado em notação científica; o telefone perde a máscara
-- e o código do país, a data de cadastro é lida nos dois formatos de origem e o aceite de marketing
-- torna-se booleano. Os motoristas e os veículos do FleetOne têm as estruturas achatadas, o vínculo
-- padronizado e a placa normalizada; a flag temporario identifica os agregados contratados para o
-- pico de outubro, que estão desligados mas aparecem nas rotas do período.

---------- centros_distribuicao ----------
CREATE OR REFRESH MATERIALIZED VIEW centros_distribuicao (
  CONSTRAINT cd_conhecido EXPECT (cd_id IN ('CD01', 'CD02', 'CD03', 'CD04', 'CD05')) ON VIOLATION FAIL UPDATE
)
COMMENT 'Os cinco centros de distribuição da NovaRota, com localização, horário de corte, capacidade e UFs atendidas'
AS SELECT
  _codigo                              AS cd_id,
  nome,
  gerente,
  endereco.cidade                      AS cidade,
  endereco.uf                          AS uf,
  CAST(coordenadas._lat AS DOUBLE)     AS latitude,
  CAST(coordenadas._lon AS DOUBLE)     AS longitude,
  operacao.horario_corte               AS horario_corte,
  operacao.capacidade_pedidos_dia      AS capacidade_pedidos_dia,
  operacao.docas                       AS docas,
  operacao.funciona_domingo            AS funciona_domingo,
  ufs_atendidas.uf                     AS ufs_atendidas,
  arquivo
FROM lakehouse_novarota.bronze.centros_distribuicao;

---------- clientes ----------
CREATE OR REFRESH MATERIALIZED VIEW clientes (
  CONSTRAINT cpf_com_11_digitos EXPECT (length(cpf) = 11) ON VIOLATION FAIL UPDATE
)
COMMENT 'Um cliente por linha, sem duplicados, com CPF, telefone e endereço padronizados e a localização do endereço'
AS WITH unicos AS (
  SELECT *,
         row_number() OVER (PARTITION BY cliente_id ORDER BY (email = lower(email)) DESC, email) AS ordem
  FROM lakehouse_novarota.bronze.clientes
  WHERE cliente_id LIKE 'CLI%'
),
digitos AS (
  SELECT *,
         regexp_replace(
           CASE WHEN cpf RLIKE '[Ee]' THEN CAST(CAST(CAST(cpf AS DOUBLE) AS DECIMAL(11, 0)) AS STRING) ELSE cpf END,
           '[^0-9]', '')                                   AS cpf_digitos,
         regexp_replace(telefone, '[^0-9]', '')            AS telefone_digitos
  FROM unicos
  WHERE ordem = 1
)
SELECT
  cliente_id,
  CASE WHEN nome = upper(nome) THEN initcap(nome) ELSE nome END                       AS nome,
  lpad(cpf_digitos, 11, '0')                                                           AS cpf,
  email,
  CASE WHEN length(telefone_digitos) = 13 AND telefone_digitos LIKE '55%'
       THEN substr(telefone_digitos, 3) ELSE telefone_digitos END                      AS telefone,
  endereco,
  cidade,
  upper(uf)                                                                            AS uf,
  regexp_replace(cep, '[^0-9]', '')                                                    AS cep,
  CAST(latitude AS DOUBLE)                                                             AS latitude,
  CAST(longitude AS DOUBLE)                                                            AS longitude,
  coalesce(try_to_date(substr(data_cadastro, 1, 10), 'yyyy-MM-dd'),
           try_to_date(data_cadastro, 'dd/MM/yyyy'))                                   AS data_cadastro,
  segmento,
  upper(aceita_marketing) IN ('SIM', 'S', 'TRUE')                                      AS aceita_marketing,
  arquivo
FROM digitos;

---------- motoristas ----------
CREATE OR REFRESH MATERIALIZED VIEW motoristas (
  CONSTRAINT motorista_padronizado EXPECT (motorista_id RLIKE '^MOT-[0-9]{4}$') ON VIOLATION FAIL UPDATE
)
COMMENT 'Motoristas da frota própria, CLT e agregados, com CNH, veículo atual e a marca dos temporários do pico de outubro'
AS SELECT
  id                                                                    AS motorista_id,
  nome,
  lpad(regexp_replace(cpf, '[^0-9]', ''), 11, '0')                      AS cpf,
  lower(vinculo)                                                        AS vinculo,
  cd_base                                                               AS cd_id,
  ativo,
  to_date(data_admissao, 'dd/MM/yyyy')                                  AS data_admissao,
  to_date(nullif(trim(data_desligamento), ''))                          AS data_desligamento,
  nullif(trim(data_desligamento), '') IS NOT NULL                       AS temporario,
  cnh.categoria                                                         AS cnh_categoria,
  to_date(cnh.validade)                                                 AS cnh_validade,
  veiculo_atual.placa                                                   AS placa,
  upper(replace(veiculo_atual.placa, '-', ''))                          AS placa_normalizada,
  veiculo_atual.tipo                                                    AS tipo_veiculo,
  arquivo
FROM lakehouse_novarota.bronze.motoristas;

---------- veiculos ----------
CREATE OR REFRESH MATERIALIZED VIEW veiculos
COMMENT 'Veículos da frota própria, com capacidade, combustível e consumo médio'
AS SELECT
  placa,
  upper(replace(placa, '-', ''))              AS placa_normalizada,
  tipo,
  ano,
  proprietario,
  cd_base                                     AS cd_id,
  especificacao.capacidade_kg                 AS capacidade_kg,
  especificacao.capacidade_paradas            AS capacidade_paradas,
  especificacao.combustivel                   AS combustivel,
  especificacao.consumo_medio_km_l            AS consumo_medio_km_l,
  arquivo
FROM lakehouse_novarota.bronze.veiculos;
