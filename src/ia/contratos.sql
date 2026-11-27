-- Contratos das parceiras e multa contratual
-- Os contratos em PDF da TransRápido e da Via Sul são lidos com ai_parse_document na versão 2.0. Do
-- texto das cláusulas, ai_extract obtém com tipos definidos o número do contrato, a vigência, a meta
-- de SLA, a regra de multa por atraso, o teto da multa, o desconto mensal por SLA e a cobrança de
-- devoluções. Da tabela do Anexo I, que o parser devolve em HTML, são lidos o preço por entrega e o
-- prazo em dias de cada UF, com a vírgula decimal convertida antes da tipagem. As duas tabelas são
-- acumulativas: o MERGE insere apenas os arquivos ainda não lidos, e a leitura do Anexo I é conferida
-- contra os valores conhecidos do contrato, interrompendo a tarefa se divergir. A multa mensal, que é
-- cálculo e não IA, é refeita a cada execução: o prazo contratual conta da coleta no CD, o vencimento
-- em domingo passa para a segunda-feira, a multa de cada entrega atrasada segue a regra do contrato e
-- o desconto incide sobre a fatura bruta do mês quando o percentual no prazo fica abaixo da meta. A
-- junção com a fatura é completa porque a fatura da última semana de outubro tem competência em
-- novembro, mês sem entregas. Os totais do período são conferidos com tolerância de um real.

---------- contrato_parceira ----------
CREATE TABLE IF NOT EXISTS lakehouse_novarota.gold.contrato_parceira (
  transportadora          STRING        COMMENT 'Parceira do contrato: transrapido ou viasul, pelo nome do arquivo',
  arquivo                 STRING        COMMENT 'Arquivo PDF do contrato',
  numero_contrato         STRING        COMMENT 'Número do contrato',
  vigencia_inicio         DATE          COMMENT 'Início da vigência',
  vigencia_fim            DATE          COMMENT 'Fim da vigência',
  meta_sla_pct            DECIMAL(5,2)  COMMENT 'Percentual mínimo de entregas no prazo por mês',
  multa_tipo              STRING        COMMENT 'Base da multa por atraso: percentual_do_frete ou valor_fixo',
  multa_por_dia           DECIMAL(8,2)  COMMENT 'Multa por dia de atraso, em % do frete ou em reais, conforme multa_tipo',
  multa_teto              DECIMAL(8,2)  COMMENT 'Teto da multa por entrega, em % do frete ou em reais, conforme multa_teto_tipo',
  multa_teto_tipo         STRING        COMMENT 'Base do teto da multa: percentual_do_frete ou valor_fixo',
  desconto_sla_mensal_pct DECIMAL(5,2)  COMMENT 'Desconto sobre a fatura do mês quando o SLA fica abaixo da meta; zero se não houver',
  cobra_devolucao         BOOLEAN       COMMENT 'A devolução ao remetente é faturada pela parceira',
  _extraido_em            TIMESTAMP     COMMENT 'Momento em que o contrato foi lido pela IA'
)
COMMENT 'Um contrato de parceira por linha, com as regras de SLA e de multa lidas do PDF pela IA; a tabela acumula';

---------- contrato_preco_uf ----------
CREATE TABLE IF NOT EXISTS lakehouse_novarota.gold.contrato_preco_uf (
  transportadora    STRING       COMMENT 'Parceira do contrato: transrapido ou viasul',
  uf                STRING       COMMENT 'UF de destino',
  preco_por_entrega DECIMAL(8,2) COMMENT 'Valor pago por entrega na UF, em reais',
  prazo_dias        INT          COMMENT 'Prazo de entrega em dias corridos após a coleta',
  arquivo           STRING       COMMENT 'Arquivo PDF do contrato',
  _extraido_em      TIMESTAMP    COMMENT 'Momento em que a tabela do Anexo I foi lida'
)
COMMENT 'Preço e prazo por UF de cada parceira, lidos da tabela do Anexo I do contrato em PDF; a tabela acumula';

---------- contratos_pendentes ----------
CREATE OR REPLACE TEMPORARY VIEW contratos_pendentes AS
SELECT
  c.arquivo,
  CASE WHEN lower(c.arquivo) LIKE '%transr%'                                  THEN 'transrapido'
       WHEN lower(c.arquivo) LIKE '%viasul%' OR lower(c.arquivo) LIKE '%via_sul%' THEN 'viasul' END AS transportadora,
  ai_parse_document(c.content, map('version', '2.0'))                                            AS documento
FROM lakehouse_novarota.bronze.contratos_pdf c
WHERE NOT EXISTS (SELECT 1 FROM lakehouse_novarota.gold.contrato_parceira p WHERE p.arquivo = c.arquivo)
   OR NOT EXISTS (SELECT 1 FROM lakehouse_novarota.gold.contrato_preco_uf u WHERE u.arquivo = c.arquivo);

---------- clausulas_extraidas ----------
CREATE OR REPLACE TEMPORARY VIEW clausulas_extraidas AS
WITH clausulas AS (
  SELECT
    arquivo,
    transportadora,
    concat_ws('\n', transform(filter(CAST(documento:document:elements AS ARRAY<VARIANT>),
                                     e -> e:type::STRING <> 'table'),
                              e -> e:content::STRING)) AS texto
  FROM contratos_pendentes
  WHERE NOT EXISTS (SELECT 1 FROM lakehouse_novarota.gold.contrato_parceira p WHERE p.arquivo = contratos_pendentes.arquivo)
)
SELECT
  arquivo,
  transportadora,
  ai_extract(texto,
    '{"numero_contrato": {"type": "string", "description": "número do contrato, como CT-2026-0000"},
      "vigencia_inicio": {"type": "string", "description": "data de início da vigência, no formato dd/MM/yyyy"},
      "vigencia_fim": {"type": "string", "description": "data de fim da vigência, no formato dd/MM/yyyy"},
      "meta_sla_pct": {"type": "number", "description": "percentual mínimo de entregas no prazo por mês, só o número (ex.: 92)"},
      "multa_tipo": {"type": "enum", "labels": ["percentual_do_frete", "valor_fixo"], "description": "se a multa por dia de atraso é um percentual do frete ou um valor fixo em reais"},
      "multa_por_dia": {"type": "number", "description": "multa por dia de atraso: o percentual (ex.: 10) se for percentual do frete, ou o valor em reais (ex.: 2.5) se for valor fixo"},
      "multa_teto": {"type": "number", "description": "limite da multa por entrega: o percentual (ex.: 50) ou o valor em reais (ex.: 10)"},
      "multa_teto_tipo": {"type": "enum", "labels": ["percentual_do_frete", "valor_fixo"], "description": "se o limite da multa é um percentual do frete ou um valor em reais"},
      "desconto_sla_mensal_pct": {"type": "number", "description": "percentual de desconto sobre a fatura do mês quando o percentual no prazo fica abaixo da meta; 0 se o contrato não prevê"},
      "cobra_devolucao": {"type": "boolean", "description": "verdadeiro se as mercadorias devolvidas ao remetente são faturadas"}}',
    map('version', '2.0')) AS extracao
FROM clausulas;

---------- merge_contrato_parceira ----------
MERGE INTO lakehouse_novarota.gold.contrato_parceira t
USING (
  SELECT
    transportadora,
    arquivo,
    extracao:response:numero_contrato::STRING AS numero_contrato,
    coalesce(try_to_date(extracao:response:vigencia_inicio::STRING, 'dd/MM/yyyy'),
             try_to_date(extracao:response:vigencia_inicio::STRING, 'yyyy-MM-dd'))                       AS vigencia_inicio,
    coalesce(try_to_date(extracao:response:vigencia_fim::STRING, 'dd/MM/yyyy'),
             try_to_date(extracao:response:vigencia_fim::STRING, 'yyyy-MM-dd'))                          AS vigencia_fim,
    CAST(replace(regexp_replace(extracao:response:meta_sla_pct::STRING, '[^0-9,.]', ''), ',', '.') AS DECIMAL(5,2))            AS meta_sla_pct,
    extracao:response:multa_tipo::STRING                                                                AS multa_tipo,
    CAST(replace(regexp_replace(extracao:response:multa_por_dia::STRING, '[^0-9,.]', ''), ',', '.') AS DECIMAL(8,2))           AS multa_por_dia,
    CAST(replace(regexp_replace(extracao:response:multa_teto::STRING, '[^0-9,.]', ''), ',', '.') AS DECIMAL(8,2))              AS multa_teto,
    extracao:response:multa_teto_tipo::STRING                                                           AS multa_teto_tipo,
    coalesce(CAST(nullif(replace(regexp_replace(extracao:response:desconto_sla_mensal_pct::STRING, '[^0-9,.]', ''), ',', '.'), '') AS DECIMAL(5,2)), 0) AS desconto_sla_mensal_pct,
    extracao:response:cobra_devolucao::BOOLEAN                                                          AS cobra_devolucao
  FROM clausulas_extraidas
) s
ON t.arquivo = s.arquivo
WHEN NOT MATCHED THEN INSERT (
  transportadora, arquivo, numero_contrato, vigencia_inicio, vigencia_fim, meta_sla_pct, multa_tipo,
  multa_por_dia, multa_teto, multa_teto_tipo, desconto_sla_mensal_pct, cobra_devolucao, _extraido_em
) VALUES (
  s.transportadora, s.arquivo, s.numero_contrato, s.vigencia_inicio, s.vigencia_fim, s.meta_sla_pct, s.multa_tipo,
  s.multa_por_dia, s.multa_teto, s.multa_teto_tipo, s.desconto_sla_mensal_pct, s.cobra_devolucao, current_timestamp()
);

---------- merge_contrato_preco_uf ----------
MERGE INTO lakehouse_novarota.gold.contrato_preco_uf t
USING (
  WITH tabelas AS (
    SELECT arquivo, transportadora, el:content::STRING AS html
    FROM (
      SELECT arquivo, transportadora, explode(CAST(documento:document:elements AS ARRAY<VARIANT>)) AS el
      FROM contratos_pendentes
      WHERE NOT EXISTS (SELECT 1 FROM lakehouse_novarota.gold.contrato_preco_uf u WHERE u.arquivo = contratos_pendentes.arquivo)
    )
    WHERE el:type::STRING = 'table'
  ),
  linhas AS (
    SELECT arquivo, transportadora, explode(regexp_extract_all(html, '<tr>(.*?)</tr>', 1)) AS linha
    FROM tabelas
  ),
  celulas AS (
    SELECT arquivo, transportadora, regexp_extract_all(linha, '<td[^>]*>(.*?)</td>', 1) AS celula
    FROM linhas
    WHERE linha NOT LIKE '%<th%'
  )
  SELECT
    transportadora,
    upper(trim(celula[0]))                                                                         AS uf,
    CAST(replace(replace(replace(trim(celula[1]), 'R$', ''), '.', ''), ',', '.') AS DECIMAL(8,2))  AS preco_por_entrega,
    CAST(regexp_extract(celula[2], '([0-9]+)', 1) AS INT)                                          AS prazo_dias,
    arquivo
  FROM celulas
  WHERE size(celula) >= 3
) s
ON t.arquivo = s.arquivo AND t.uf = s.uf
WHEN NOT MATCHED THEN INSERT (transportadora, uf, preco_por_entrega, prazo_dias, arquivo, _extraido_em)
VALUES (s.transportadora, s.uf, s.preco_por_entrega, s.prazo_dias, s.arquivo, current_timestamp());

---------- conferencia_anexo_i ----------
SELECT CASE
         WHEN count(*) <> 19
           OR count_if(transportadora = 'transrapido') <> 10
           OR count_if(transportadora = 'viasul') <> 9
           OR count_if(uf = 'BA' AND preco_por_entrega = 17.90 AND prazo_dias = 2) <> 1
           OR count_if(uf = 'AM' AND preco_por_entrega = 34.90 AND prazo_dias = 7) <> 1
           OR count_if(uf = 'RJ' AND preco_por_entrega = 14.90 AND prazo_dias = 1) <> 1
           OR count_if(uf = 'MT' AND preco_por_entrega = 21.50 AND prazo_dias = 3) <> 1
         THEN raise_error(concat('Leitura do Anexo I divergente: ', count(*), ' linhas (esperado 19: 10 TransRápido e 9 Via Sul;',
                                 ' BA 17,90 em 2 dias, AM 34,90 em 7, RJ 14,90 em 1, MT 21,50 em 3).',
                                 ' A leitura do PDF errou e a multa sairia errada: verifique o elemento table do ai_parse_document.'))
         ELSE 'Anexo I conferido: 19 UFs com preço e prazo'
       END AS conferencia_anexo_i
FROM lakehouse_novarota.gold.contrato_preco_uf;

---------- multa_parceira_mes ----------
CREATE OR REPLACE TABLE lakehouse_novarota.gold.multa_parceira_mes
COMMENT 'Uma linha por parceira e mês: SLA contratual contra a meta, multa por atraso, desconto por SLA e fatura líquida'
AS WITH base AS (
  SELECT
    e.transportadora,
    trunc(to_date(e.entregue_em), 'MM')                    AS mes,
    to_date(e.entregue_em)                                 AS entregue_dia,
    date_add(to_date(e.saida_cd_em), p.prazo_dias)         AS vencimento_corrido,
    p.preco_por_entrega,
    c.multa_tipo,
    c.multa_por_dia,
    c.multa_teto,
    c.multa_teto_tipo
  FROM lakehouse_novarota.silver.entregas e
  JOIN lakehouse_novarota.gold.contrato_preco_uf p ON p.transportadora = e.transportadora AND p.uf = e.uf
  JOIN lakehouse_novarota.gold.contrato_parceira c ON c.transportadora = e.transportadora
  WHERE e.status_entrega = 'entregue'
    AND e.transportadora IN ('transrapido', 'viasul')
),
atraso AS (
  SELECT
    *,
    greatest(datediff(entregue_dia,
                      CASE WHEN dayofweek(vencimento_corrido) = 1 THEN date_add(vencimento_corrido, 1)
                           ELSE vencimento_corrido END), 0) AS dias_de_atraso_contratual
  FROM base
),
multa AS (
  SELECT
    *,
    CASE WHEN dias_de_atraso_contratual = 0 THEN 0
         WHEN multa_tipo = 'percentual_do_frete'
           THEN least(preco_por_entrega * multa_por_dia / 100 * dias_de_atraso_contratual,
                      CASE WHEN multa_teto_tipo = 'valor_fixo' THEN multa_teto
                           ELSE preco_por_entrega * multa_teto / 100 END)
         ELSE least(multa_por_dia * dias_de_atraso_contratual,
                    CASE WHEN multa_teto_tipo = 'percentual_do_frete' THEN preco_por_entrega * multa_teto / 100
                         ELSE multa_teto END)
    END AS multa_entrega
  FROM atraso
),
mensal AS (
  SELECT
    transportadora,
    mes,
    count(*)                              AS entregas,
    count_if(dias_de_atraso_contratual = 0) AS entregas_no_prazo_contratual,
    sum(multa_entrega)                    AS multa_por_atraso
  FROM multa
  GROUP BY transportadora, mes
),
fatura AS (
  SELECT unidade AS transportadora, mes, custo_transportadora AS fatura_bruta
  FROM lakehouse_novarota.gold.fato_custo_mes
  WHERE tipo_unidade = 'parceira'
),
juntos AS (
  SELECT
    coalesce(m.transportadora, f.transportadora) AS transportadora,
    coalesce(m.mes, f.mes)                       AS mes,
    coalesce(m.entregas, 0)                      AS entregas,
    coalesce(m.entregas_no_prazo_contratual, 0)  AS entregas_no_prazo_contratual,
    coalesce(m.multa_por_atraso, 0)              AS multa_por_atraso,
    coalesce(f.fatura_bruta, 0)                  AS fatura_bruta
  FROM mensal m
  FULL OUTER JOIN fatura f ON f.transportadora = m.transportadora AND f.mes = m.mes
),
sla AS (
  SELECT
    j.*,
    round(try_divide(j.entregas_no_prazo_contratual, j.entregas) * 100, 2) AS pct_no_prazo_contratual,
    c.meta_sla_pct,
    c.desconto_sla_mensal_pct
  FROM juntos j
  LEFT JOIN lakehouse_novarota.gold.contrato_parceira c ON c.transportadora = j.transportadora
)
SELECT
  transportadora,
  mes,
  entregas,
  entregas_no_prazo_contratual,
  pct_no_prazo_contratual,
  meta_sla_pct,
  CAST(round(multa_por_atraso, 2) AS DECIMAL(12,2))                                    AS multa_por_atraso,
  fatura_bruta,
  CAST(round(CASE WHEN pct_no_prazo_contratual < meta_sla_pct AND desconto_sla_mensal_pct > 0
                  THEN fatura_bruta * desconto_sla_mensal_pct / 100 ELSE 0 END, 2) AS DECIMAL(12,2)) AS desconto_sla,
  CAST(round(fatura_bruta - multa_por_atraso
             - CASE WHEN pct_no_prazo_contratual < meta_sla_pct AND desconto_sla_mensal_pct > 0
                    THEN fatura_bruta * desconto_sla_mensal_pct / 100 ELSE 0 END, 2) AS DECIMAL(12,2)) AS fatura_liquida
FROM sla;

---------- conferencia_multa ----------
SELECT CASE
         WHEN abs(sum(CASE WHEN transportadora = 'transrapido' THEN multa_por_atraso END) - 9224.95) > 1
           OR abs(sum(CASE WHEN transportadora = 'viasul' THEN multa_por_atraso END) - 4070.00) > 1
           OR abs(sum(CASE WHEN transportadora = 'viasul' THEN desconto_sla END) - 5067.80) > 1
         THEN raise_error(concat('Multa contratual divergente: TransRápido ',
                                 sum(CASE WHEN transportadora = 'transrapido' THEN multa_por_atraso END), ' (esperado 9224.95), Via Sul ',
                                 sum(CASE WHEN transportadora = 'viasul' THEN multa_por_atraso END), ' (esperado 4070.00), desconto Via Sul ',
                                 sum(CASE WHEN transportadora = 'viasul' THEN desconto_sla END), ' (esperado 5067.80).',
                                 ' Verifique as regras lidas em gold.contrato_parceira e o vencimento contratual.'))
         ELSE 'multa contratual conferida com o gabarito'
       END AS conferencia_multa
FROM lakehouse_novarota.gold.multa_parceira_mes;

---------- leitura ----------
SELECT transportadora, mes, pct_no_prazo_contratual, meta_sla_pct, multa_por_atraso, desconto_sla, fatura_bruta, fatura_liquida
FROM lakehouse_novarota.gold.multa_parceira_mes
ORDER BY transportadora, mes;
