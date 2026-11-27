-- Atendimento ao cliente
-- Os tickets do SAC têm a estrutura do cliente achatada e a data de abertura tipada. Quando o ticket
-- não informa o pedido, o número é procurado no texto da mensagem, onde pode aparecer com ou sem o
-- prefixo PED, e a flag pedido_veio_do_texto registra essa origem. A mensagem é mantida como foi
-- escrita, pois a classificação do assunto com IA pertence à camada gold. Alguns tickets não citam
-- pedido algum; essa ausência é registrada pela expectativa, sem interromper o pipeline.

---------- sac_tickets ----------
CREATE OR REFRESH MATERIALIZED VIEW sac_tickets (
  CONSTRAINT canal_conhecido EXPECT (canal IN ('app', 'chat', 'telefone', 'email', 'reclame_aqui')) ON VIOLATION FAIL UPDATE,
  CONSTRAINT cita_o_pedido   EXPECT (pedido_id IS NOT NULL)
)
COMMENT 'Tickets do SAC com cliente, canal, pedido citado e a mensagem como o cliente escreveu'
AS SELECT
  protocolo,
  to_timestamp(aberto_em)                                                                               AS aberto_em,
  canal,
  status,
  cliente.id                                                                                            AS cliente_id,
  cliente.nome                                                                                          AS cliente_nome,
  coalesce(nullif(trim(pedido_id), ''),
           'PED' || lpad(nullif(regexp_extract(mensagem, '(PED)?([0-9]{7})', 2), ''), 7, '0'))          AS pedido_id,
  nullif(trim(pedido_id), '') IS NULL
    AND nullif(regexp_extract(mensagem, '(PED)?([0-9]{7})', 2), '') IS NOT NULL                         AS pedido_veio_do_texto,
  mensagem,
  origem,
  arquivo
FROM lakehouse_novarota.bronze.sac_tickets;
