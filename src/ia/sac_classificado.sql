-- Classificação dos chamados do SAC
-- O texto livre dos chamados do SAC é convertido em colunas de análise: a categoria do problema, o
-- método que a definiu e, nos chamados lidos pela IA, o pedido de reembolso e a urgência. São três
-- métodos. A regra vale quando o GPS já comprovou a baixa suspeita do pedido e o cliente afirma que o
-- pedido consta como entregue: a categoria é não recebido. A IA, com ai_classify e ai_extract na
-- versão 2.0, é aplicada somente aos chamados abertos a partir de 17/10/2026, os últimos quinze dias,
-- em respeito à cota de IA do Free Edition. Os demais chamados são classificados por palavras-chave,
-- avaliadas numa ordem fixa em que a primeira correspondência prevalece. A tabela é acumulativa: a
-- cada execução, o MERGE insere apenas os chamados que ainda não foram classificados, de modo que a
-- IA nunca é refeita sobre o mesmo chamado. Ao final, duas consultas de leitura apresentam a
-- distribuição por método e categoria e a concentração dos chamados de não recebido por motorista
-- que registrou a baixa.

---------- sac_classificado ----------
CREATE TABLE IF NOT EXISTS lakehouse_novarota.gold.sac_classificado (
  protocolo                 STRING    COMMENT 'Protocolo do chamado no SAC',
  pedido_id                 STRING    COMMENT 'Pedido citado no chamado, do campo próprio ou do texto',
  aberto_em                 TIMESTAMP COMMENT 'Abertura do chamado, no horário de Brasília',
  canal                     STRING    COMMENT 'Canal de abertura: app, chat, telefone, email ou reclame_aqui',
  categoria                 STRING    COMMENT 'Assunto do chamado: nao_recebido, atraso, cancelamento, avaria, endereco, cobranca, elogio ou outros',
  metodo                    STRING    COMMENT 'Como a categoria foi definida: regra, ia ou palavra_chave',
  pede_reembolso            BOOLEAN   COMMENT 'O cliente pede reembolso; preenchido só nos chamados lidos pela IA',
  urgencia                  STRING    COMMENT 'Urgência do chamado (baixa, media ou alta); preenchida só nos chamados lidos pela IA',
  pedido_com_baixa_suspeita BOOLEAN   COMMENT 'O pedido do chamado teve a baixa registrada a mais de 1 km do endereço do cliente',
  texto                     STRING    COMMENT 'Mensagem do cliente, como veio',
  _classificado_em          TIMESTAMP COMMENT 'Momento em que o chamado foi classificado'
)
COMMENT 'Um chamado do SAC por linha, com a categoria definida por regra, por IA ou por palavra-chave; a tabela acumula e a IA não é refeita';

---------- sac_pendentes ----------
CREATE OR REPLACE TEMPORARY VIEW sac_pendentes AS
SELECT
  t.protocolo,
  t.pedido_id,
  t.aberto_em,
  t.canal,
  t.mensagem,
  coalesce(e.baixa_suspeita, false) AS pedido_com_baixa_suspeita,
  CASE WHEN coalesce(e.baixa_suspeita, false) AND lower(t.mensagem) LIKE '%entregue%' THEN 'regra'
       WHEN t.aberto_em >= DATE'2026-10-17'                                           THEN 'ia'
       ELSE 'palavra_chave' END          AS metodo
FROM lakehouse_novarota.silver.sac_tickets t
LEFT ANTI JOIN lakehouse_novarota.gold.sac_classificado c ON c.protocolo = t.protocolo
LEFT JOIN lakehouse_novarota.silver.entregas e            ON e.pedido_id = t.pedido_id;

---------- sac_lidos_pela_ia ----------
CREATE OR REPLACE TEMPORARY VIEW sac_lidos_pela_ia AS
SELECT
  *,
  ai_classify(mensagem,
              '["nao_recebido", "atraso", "cancelamento", "avaria", "endereco", "cobranca", "elogio"]',
              map('version', '2.0'))                                                            AS classificacao,
  ai_extract(mensagem,
             '{"pede_reembolso": {"type": "boolean", "description": "o cliente pede reembolso, estorno ou devolução do dinheiro"},
               "urgencia": {"type": "enum", "labels": ["baixa", "media", "alta"], "description": "urgência do atendimento"}}',
             map('version', '2.0'))                                                             AS extracao
FROM sac_pendentes
WHERE metodo = 'ia';

---------- sac_novos ----------
CREATE OR REPLACE TEMPORARY VIEW sac_novos AS
SELECT
  protocolo, pedido_id, aberto_em, canal,
  classificacao:response[0]::STRING        AS categoria,
  metodo,
  extracao:response:pede_reembolso::BOOLEAN AS pede_reembolso,
  extracao:response:urgencia::STRING        AS urgencia,
  pedido_com_baixa_suspeita,
  mensagem                                  AS texto
FROM sac_lidos_pela_ia

UNION ALL

SELECT
  protocolo, pedido_id, aberto_em, canal,
  CASE
    WHEN metodo = 'regra' THEN 'nao_recebido'
    WHEN lower(mensagem) RLIKE 'n(ã|a)o recebi|consta como entregue|ningu(é|e)m tocou|aparece como entregue|n(ã|a)o est(á|a) comigo|marcaram como entregue' THEN 'nao_recebido'
    WHEN lower(mensagem) RLIKE 'cancelar|cancela por|solicito o cancelamento'                   THEN 'cancelamento'
    WHEN lower(mensagem) RLIKE 'cobrad|frete duas|valor do frete|estorno'                        THEN 'cobranca'
    WHEN lower(mensagem) RLIKE 'quebrad|danificad|amassad|faltando|rasgad'                       THEN 'avaria'
    WHEN lower(mensagem) RLIKE 'endere|pr(é|e)dio errado'                                        THEN 'endereco'
    WHEN lower(mensagem) RLIKE 'parab(é|e)ns|educado|recomendo|obrigad|super r(á|a)pida|antes do prazo' THEN 'elogio'
    WHEN lower(mensagem) RLIKE 'atras|prazo|previs(ã|a)o|parado h|data prometida'               THEN 'atraso'
    ELSE 'outros'
  END                                       AS categoria,
  metodo,
  CAST(NULL AS BOOLEAN)                     AS pede_reembolso,
  CAST(NULL AS STRING)                      AS urgencia,
  pedido_com_baixa_suspeita,
  mensagem                                  AS texto
FROM sac_pendentes
WHERE metodo <> 'ia';

---------- merge ----------
MERGE INTO lakehouse_novarota.gold.sac_classificado t
USING sac_novos s
ON t.protocolo = s.protocolo
WHEN NOT MATCHED THEN INSERT (
  protocolo, pedido_id, aberto_em, canal, categoria, metodo, pede_reembolso, urgencia,
  pedido_com_baixa_suspeita, texto, _classificado_em
) VALUES (
  s.protocolo, s.pedido_id, s.aberto_em, s.canal, s.categoria, s.metodo, s.pede_reembolso, s.urgencia,
  s.pedido_com_baixa_suspeita, s.texto, current_timestamp()
);

---------- por_metodo_e_categoria ----------
SELECT metodo, categoria, count(*) AS tickets
FROM lakehouse_novarota.gold.sac_classificado
GROUP BY metodo, categoria
ORDER BY metodo, tickets DESC;

---------- nao_recebido_por_motorista ----------
SELECT e.motorista_id, count(*) AS tickets_nao_recebido, count_if(e.baixa_suspeita) AS com_baixa_suspeita
FROM lakehouse_novarota.gold.sac_classificado s
JOIN lakehouse_novarota.silver.entregas e ON e.pedido_id = s.pedido_id
WHERE s.categoria = 'nao_recebido' AND e.motorista_id IS NOT NULL
GROUP BY e.motorista_id
ORDER BY tickets_nao_recebido DESC
LIMIT 10;
