-- Custos da operação
-- Os lançamentos do financeiro trazem linhas de total mensal sem conteúdo, que são descartadas. O
-- valor, registrado ora no formato brasileiro com símbolo de moeda, ora com ponto decimal, é
-- convertido para decimal após a remoção do símbolo e dos separadores de milhar. A data de
-- competência é lida nos dois formatos de origem e o centro de custo, informado por código ou pelo
-- nome do CD, é convertido para o código do WMS. A categoria, escrita de dezesseis maneiras, é
-- reduzida a sete, mantendo-se o valor original em categoria_como_veio. O aluguel dos galpões
-- permanece na tabela, marcado como custo que não é de entrega, e o frete pago às transportadoras é
-- atribuído à parceira pelo nome do fornecedor.

---------- lancamentos_custo ----------
CREATE OR REFRESH MATERIALIZED VIEW lancamentos_custo (
  CONSTRAINT valor_positivo      EXPECT (valor > 0)                                                           ON VIOLATION FAIL UPDATE,
  CONSTRAINT cd_conhecido        EXPECT (cd_id IN ('CD01', 'CD02', 'CD03', 'CD04', 'CD05'))                   ON VIOLATION FAIL UPDATE,
  CONSTRAINT categoria_conhecida EXPECT (categoria IN ('combustivel', 'pedagio', 'frete_agregado', 'folha_motoristas',
                                                       'manutencao_frota', 'frete_transportadora', 'aluguel_cd')) ON VIOLATION FAIL UPDATE
)
COMMENT 'Lançamentos de custo da operação por CD e categoria, com a marca do que é custo de entrega'
AS WITH base AS (
  SELECT *,
         translate(upper(trim(categoria)), 'ÁÀÂÃÉÊÍÓÔÕÚÇ', 'AAAAEEIOOOUC') AS categoria_limpa
  FROM lakehouse_novarota.bronze.lancamentos_financeiros
  WHERE id_lancamento IS NOT NULL AND id_lancamento <> ''
),
classificado AS (
  SELECT *,
         CASE
           WHEN categoria_limpa LIKE 'COMBUST%'                                  THEN 'combustivel'
           WHEN categoria_limpa LIKE 'PED_GIO%'                                  THEN 'pedagio'
           WHEN categoria_limpa LIKE '%AGREGADO%'                                THEN 'frete_agregado'
           WHEN categoria_limpa LIKE 'FOLHA%'                                    THEN 'folha_motoristas'
           WHEN categoria_limpa LIKE 'MANUTEN%'                                  THEN 'manutencao_frota'
           WHEN categoria_limpa LIKE 'FRETE%TRANSPORTADORA%'
             OR categoria_limpa LIKE 'FRETE%TERCEIROS%'                          THEN 'frete_transportadora'
           WHEN categoria_limpa LIKE 'ALUGUEL%'                                  THEN 'aluguel_cd'
         END AS categoria_padrao
  FROM base
)
SELECT
  l.id_lancamento,
  coalesce(try_to_date(l.data_competencia, 'yyyy-MM-dd'), try_to_date(l.data_competencia, 'dd/MM/yyyy'))  AS data_competencia,
  CASE WHEN upper(l.centro_custo) RLIKE '^CD[0-9]+$' THEN upper(l.centro_custo) ELSE cd.cd_id END         AS cd_id,
  l.centro_custo                                                                                          AS centro_custo_como_veio,
  l.rota_id,
  l.fornecedor,
  l.categoria_padrao                                                                                      AS categoria,
  l.categoria                                                                                             AS categoria_como_veio,
  l.categoria_padrao <> 'aluguel_cd'                                                                      AS custo_de_entrega,
  CASE WHEN l.categoria_padrao = 'frete_transportadora' THEN
    CASE WHEN upper(l.fornecedor) LIKE 'TRANSR%'  THEN 'transrapido'
         WHEN upper(l.fornecedor) LIKE 'VIA SUL%' THEN 'viasul' END
  END                                                                                                     AS transportadora,
  l.descricao,
  CAST(CASE WHEN l.valor LIKE '%,%'
            THEN replace(replace(replace(replace(l.valor, 'R$', ''), ' ', ''), '.', ''), ',', '.')
            ELSE l.valor END AS DECIMAL(12, 2))                                                           AS valor,
  l.arquivo
FROM classificado l
LEFT JOIN centros_distribuicao cd
  ON cd.nome = l.centro_custo;
