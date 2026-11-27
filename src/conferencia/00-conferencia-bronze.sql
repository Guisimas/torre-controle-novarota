-- Conferência da bronze
-- Antes da silver, as 13 tabelas carregadas pela ingestão são comparadas com a contagem esperada da
-- geração dos dados (seed 42). O resultado apresenta uma linha por tabela, com as linhas esperadas e
-- as obtidas. Havendo qualquer divergência, a tarefa é interrompida com raise_error(), indicando a
-- tabela afetada e o ponto de verificação: a saída da tarefa ingestao_data_lake, na célula "Listar e
-- contabilizar os arquivos do bucket", que mostra se o arquivo de origem chegou ao bucket. A tabela
-- clientes possui 19.996 linhas porque o intervalo do Excel é lido até a linha 20000; as linhas
-- vazias são removidas na silver.

---------- conferencia ----------
CREATE OR REPLACE TEMPORARY VIEW conferencia_bronze AS
WITH esperado (tabela, esperado) AS (
  VALUES ('tracking_eventos', 228138), ('pedidos', 72905), ('viasul_ocorrencias', 60710),
         ('transrapido_ocorrencias', 36004), ('clientes', 19996), ('sac_tickets', 3911),
         ('lancamentos_financeiros', 2395), ('rotas', 1949), ('veiculos', 37), ('motoristas', 33),
         ('comprovantes_pdf', 30), ('centros_distribuicao', 5), ('contratos_pdf', 2)
),
obtido AS (
  SELECT 'tracking_eventos' AS tabela, COUNT(*) AS obtido FROM lakehouse_novarota.bronze.tracking_eventos
  UNION ALL SELECT 'pedidos', COUNT(*) FROM lakehouse_novarota.bronze.pedidos
  UNION ALL SELECT 'viasul_ocorrencias', COUNT(*) FROM lakehouse_novarota.bronze.viasul_ocorrencias
  UNION ALL SELECT 'transrapido_ocorrencias', COUNT(*) FROM lakehouse_novarota.bronze.transrapido_ocorrencias
  UNION ALL SELECT 'clientes', COUNT(*) FROM lakehouse_novarota.bronze.clientes
  UNION ALL SELECT 'sac_tickets', COUNT(*) FROM lakehouse_novarota.bronze.sac_tickets
  UNION ALL SELECT 'lancamentos_financeiros', COUNT(*) FROM lakehouse_novarota.bronze.lancamentos_financeiros
  UNION ALL SELECT 'rotas', COUNT(*) FROM lakehouse_novarota.bronze.rotas
  UNION ALL SELECT 'veiculos', COUNT(*) FROM lakehouse_novarota.bronze.veiculos
  UNION ALL SELECT 'motoristas', COUNT(*) FROM lakehouse_novarota.bronze.motoristas
  UNION ALL SELECT 'comprovantes_pdf', COUNT(*) FROM lakehouse_novarota.bronze.comprovantes_pdf
  UNION ALL SELECT 'centros_distribuicao', COUNT(*) FROM lakehouse_novarota.bronze.centros_distribuicao
  UNION ALL SELECT 'contratos_pdf', COUNT(*) FROM lakehouse_novarota.bronze.contratos_pdf
)
SELECT e.tabela, e.esperado, coalesce(o.obtido, 0) AS obtido, e.esperado = coalesce(o.obtido, 0) AS confere
FROM esperado e
LEFT JOIN obtido o USING (tabela);

---------- resultado ----------
SELECT tabela, esperado, obtido, confere
FROM conferencia_bronze
ORDER BY esperado DESC;

---------- divergencias ----------
SELECT CASE
         WHEN count_if(NOT confere) > 0 THEN raise_error(concat(
           'Bronze divergente: ',
           array_join(collect_list(CASE WHEN NOT confere
             THEN concat(tabela, ' (esperado ', esperado, ', obtido ', obtido, ')') END), '; '),
           '. Verifique a saída da tarefa ingestao_data_lake, célula "Listar e contabilizar os arquivos',
           ' do bucket": o arquivo chegou no bucket?'))
         ELSE 'bronze conferida: 13 tabelas com a contagem esperada'
       END AS conferencia
FROM conferencia_bronze;
