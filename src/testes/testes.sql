-- Testes de qualidade da silver e da gold
-- Depois do medalhão, onze verificações confirmam que a limpeza e a consolidação preservaram os
-- dados: a unicidade dos pedidos, a integridade entre eventos e pedidos, a coerência entre a
-- transportadora do ERP e a origem dos eventos, a perda exclusiva dos reenvios do tracking, a
-- unicidade dos clientes e o formato do CPF, a preservação do custo total, a prova dos nove do SLA,
-- a conservação das entregas na gold, a fotografia das sete unidades com o custo por entrega do
-- gabarito, o fechamento do custo mensal e a concentração das baixas suspeitas em dois motoristas.
-- O resultado apresenta uma linha por teste, com o valor esperado, o obtido e o ponto de
-- verificação. Havendo qualquer falha, a tarefa é interrompida com raise_error(), indicando os
-- testes que falharam e onde olhar.

---------- testes ----------
CREATE OR REPLACE TEMPORARY VIEW testes AS
SELECT 1 AS numero, 'pedidos únicos na silver' AS teste, '71757 pedidos, nenhum repetido' AS esperado,
       concat(count(*), ' pedidos, ', count(*) - count(DISTINCT pedido_id), ' repetidos') AS obtido,
       count(*) = 71757 AND count(*) = count(DISTINCT pedido_id) AS passou,
       'src/silver/02-pedidos.sql: deduplicação por atualizado_em' AS onde_olhar
FROM lakehouse_novarota.silver.pedidos

UNION ALL
SELECT 2, 'todo evento tem pedido no ERP', '0 eventos órfãos',
       concat(count(*), ' eventos órfãos'),
       count(*) = 0,
       'src/silver/03-entregas.sql: padronização do pedido_id de cada fonte'
FROM lakehouse_novarota.silver.eventos_entrega e
LEFT ANTI JOIN lakehouse_novarota.silver.pedidos p ON p.pedido_id = e.pedido_id

UNION ALL
SELECT 3, 'uma transportadora por pedido, a do ERP', '0 eventos de outra transportadora',
       concat(count(*), ' eventos incoerentes'),
       count(*) = 0,
       'src/silver/02-pedidos.sql: de-para da transportadora; src/silver/03-entregas.sql: pedido_id das parceiras'
FROM lakehouse_novarota.silver.eventos_entrega e
JOIN lakehouse_novarota.silver.pedidos p ON p.pedido_id = e.pedido_id
WHERE (p.transportadora = 'transrapido' AND e.origem = 'viasul')
   OR (p.transportadora = 'viasul'      AND e.origem = 'transrapido')
   OR (p.transportadora = 'propria'     AND e.origem IN ('transrapido', 'viasul'))

UNION ALL
SELECT 4, 'o tracking só perdeu os reenvios', concat(b.distintos, ' eventos'),
       concat(s.tracking, ' eventos'),
       s.tracking = b.distintos AND b.distintos = 227017,
       'src/silver/03-entregas.sql: deduplicação por event_id em eventos_tracking'
FROM (SELECT count(*) AS tracking FROM lakehouse_novarota.silver.eventos_entrega WHERE origem = 'tracking') s
CROSS JOIN (SELECT count(DISTINCT event_id) AS distintos FROM lakehouse_novarota.bronze.tracking_eventos) b

UNION ALL
SELECT 5, 'uma linha por cliente e CPF com 11 dígitos', '15000 clientes, 0 CPFs inválidos',
       concat(count(*), ' clientes, ', count_if(length(cpf) <> 11 OR cpf RLIKE '[^0-9]'), ' CPFs inválidos'),
       count(*) = 15000 AND count(DISTINCT cliente_id) = count(*) AND count_if(length(cpf) <> 11 OR cpf RLIKE '[^0-9]') = 0,
       'src/silver/01-cadastros.sql: linhas vazias, duplicados e notação científica do CPF'
FROM lakehouse_novarota.silver.clientes

UNION ALL
SELECT 6, 'a limpeza não mudou o custo total', CAST(b.total AS STRING), CAST(s.total AS STRING),
       b.total = s.total,
       'src/silver/05-custos.sql: conversão do valor no formato brasileiro'
FROM (SELECT sum(CAST(CASE WHEN valor LIKE '%,%'
                           THEN replace(replace(replace(replace(valor, 'R$', ''), ' ', ''), '.', ''), ',', '.')
                           ELSE valor END AS DECIMAL(12, 2))) AS total
      FROM lakehouse_novarota.bronze.lancamentos_financeiros
      WHERE id_lancamento IS NOT NULL AND id_lancamento <> '') b
CROSS JOIN (SELECT sum(valor) AS total FROM lakehouse_novarota.silver.lancamentos_custo) s

UNION ALL
SELECT 7, 'prova dos nove: SLA geral', '91.76',
       CAST(round(count_if(no_prazo) * 100.0 / count(*), 2) AS STRING),
       round(count_if(no_prazo) * 100.0 / count(*), 2) = 91.76,
       'regras de limpeza da silver: datas do ERP, status e eventos de entrega'
FROM lakehouse_novarota.silver.entregas
WHERE status_entrega = 'entregue'

UNION ALL
SELECT 8, 'a gold não perdeu entrega', '67049 na silver e na gold',
       concat(s.entregas, ' na silver, ', g.entregas, ' na gold'),
       s.entregas = 67049 AND g.entregas = s.entregas,
       'src/gold/01-fato-unidade-semana.sql: grade de semanas e expressão da unidade'
FROM (SELECT count(*) AS entregas FROM lakehouse_novarota.silver.entregas WHERE status_entrega = 'entregue') s
CROSS JOIN (SELECT sum(entregas) AS entregas FROM lakehouse_novarota.gold.fato_unidade_semana) g

UNION ALL
SELECT 9, 'fotografia das 7 unidades e custo por entrega do CD01', '7 unidades, CD01 = 11.11',
       concat(count(*), ' unidades, CD01 = ', max(CASE WHEN unidade = 'CD01' THEN custo_por_entrega END)),
       count(*) = 7 AND max(CASE WHEN unidade = 'CD01' THEN custo_por_entrega END) = 11.11,
       'src/gold/02-fato-custo-mes.sql e src/gold/03-situacao-e-motoristas.sql: custo total e entregas do período'
FROM lakehouse_novarota.gold.unidade_situacao_atual

UNION ALL
SELECT 10, 'o custo mensal fecha com a silver', CAST(s.total AS STRING), CAST(g.total AS STRING),
       g.total = s.total,
       'src/gold/02-fato-custo-mes.sql: unidade das parceiras e grade de meses'
FROM (SELECT sum(valor) AS total FROM lakehouse_novarota.silver.lancamentos_custo) s
CROSS JOIN (SELECT sum(custo_total + aluguel_cd) AS total FROM lakehouse_novarota.gold.fato_custo_mes) g

UNION ALL
SELECT 11, 'baixa falsa concentrada em 2 motoristas', 'MOT-0003, MOT-0030',
       coalesce(array_join(array_sort(collect_list(motorista_id)), ', '), 'nenhum'),
       array_sort(collect_list(motorista_id)) = array('MOT-0003', 'MOT-0030'),
       'src/silver/03-entregas.sql: GPS da baixa, haversine e lat/lon do cliente'
FROM (SELECT motorista_id
      FROM lakehouse_novarota.silver.entregas
      WHERE baixa_suspeita
      GROUP BY motorista_id
      HAVING count(*) >= 10);

---------- resultado ----------
SELECT numero, teste, esperado, obtido, passou, onde_olhar
FROM testes
ORDER BY numero;

---------- falhas ----------
SELECT CASE
         WHEN count_if(NOT passou) > 0 THEN raise_error(concat(
           'Testes de qualidade com falha: ',
           array_join(collect_list(CASE WHEN NOT passou
             THEN concat(numero, ' ', teste, ' (esperado ', esperado, ', obtido ', obtido, '; veja ', onde_olhar, ')') END), ' | ')))
         ELSE 'testes de qualidade: 11 de 11 passaram'
       END AS testes_de_qualidade
FROM testes;
