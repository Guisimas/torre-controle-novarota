"""Gera o Genie Agent "NovaRota · Diretoria" da Torre de Controle da NovaRota.

O agente é escrito como código: as tabelas, as perguntas de exemplo, as instruções de texto e os
exemplos de SQL ficam neste arquivo, e a saída é resources/torre.geniespace.json, o serialized_space
na versão 2, publicado pelo recurso genie_torre do bundle (resources/genie.genie_space.yml).

Os ids são hexadecimais de 32 caracteres derivados de uma chave estável (md5), de modo que gerar
de novo não muda os ids. Os arrays com id saem ordenados por id, e as fontes, por identifier.

Uso:
  python scripts/gerar_genie.py
"""

import hashlib
import json
import pathlib

RAIZ = pathlib.Path(__file__).resolve().parent.parent
SAIDA = RAIZ / "resources" / "torre.geniespace.json"

G = "lakehouse_novarota.gold"
S = "lakehouse_novarota.silver"

TABELAS = {
    f"{G}.fato_unidade_semana": "Uma linha por unidade de entrega e semana (segunda-feira): entregas, no prazo, "
                                "pct_no_prazo, tentativas, devolvidos, baixas suspeitas e farol_da_semana.",
    f"{G}.fato_custo_mes": "Uma linha por unidade e mês de competência: custos de entrega por categoria, "
                           "custo_total (sem aluguel), entregas e custo_por_entrega. Novembro só tem a fatura "
                           "da última semana de outubro das parceiras.",
    f"{G}.unidade_situacao_atual": "A fotografia de hoje (01/11/2026) das 7 unidades: SLA do período e das "
                                   "últimas 4 semanas, tendência, custo, baixas suspeitas e situação. "
                                   "Use para ranking.",
    f"{G}.motorista_semana": "Uma linha por motorista e semana com rota: rotas, paradas, capacidade_paradas, "
                             "pct_ocupacao, entregas, pct_no_prazo, baixas_suspeitas, tickets_sac e sla_sob_suspeita.",
    f"{G}.sac_classificado": "Um chamado do SAC por linha, com a categoria (nao_recebido, atraso, cancelamento, "
                             "avaria, endereco, cobranca, elogio, outros) e pedido_com_baixa_suspeita.",
    f"{G}.multa_parceira_mes": "Uma linha por parceira e mês: SLA contratual contra a meta, multa por atraso, "
                               "desconto por SLA, fatura bruta e líquida.",
    f"{G}.score_atraso_pedido": "Uma linha por pedido em trânsito e data_referencia, com prob_atraso (0 a 1) do "
                                "modelo, faixa_risco (alto, medio, baixo) e principais_fatores.",
    f"{S}.entregas":"Uma linha por pedido entregue, devolvido ou em trânsito, com transportadora, cd_id, uf, "
                     "regiao, motorista_id, entregue_em, data_prometida, no_prazo, dias_de_atraso, "
                     "horas_ate_entrega e baixa_suspeita.",
    f"{S}.pedidos": "Um pedido por linha (71.757), com status (entregue, cancelado, devolvido, em_transporte, "
                    "separado, aguardando_separacao) e motivo_cancelamento.",
}

METRIC_VIEWS = {
    f"{G}.mv_entregas": "Métricas de entregas por unidade, semana e mês: use MEASURE(pct_no_prazo), "
                        "MEASURE(entregas) etc. para séries no tempo.",
    f"{G}.mv_custos": "Métricas de custo por unidade e mês: MEASURE(custo_por_entrega), MEASURE(custo_total).",
    f"{G}.mv_unidades": "Totais de hoje: MEASURE(unidades_em_risco), MEASURE(unidades_criticas), "
                        "MEASURE(unidades_sla_sob_suspeita), MEASURE(pct_no_prazo) por unidade.",
}

PERGUNTAS_DO_DIRETOR = [
    "Quais unidades estão estourando o SLA agora, e desde quando?",
    "Por que o CD01 está atrasando?",
    "Quanto custa entregar em cada unidade, e as parceiras estão cumprindo o contrato?",
    "Tem motorista dando baixa sem entregar?",
]

INSTRUCOES = [
    "Quem pergunta é o diretor de operações e a diretoria da NovaRota Marketplace. Responda em português, "
    "direto, com os números e a unidade de medida.",
    "HOJE é 2026-11-01, o dia da extração. Nunca use current_date(). O período vai de 01/08 a 31/10/2026. "
    "'Últimas 4 semanas' = semana >= DATE'2026-10-05'. 'Último mês' = outubro de 2026. "
    "'Próxima semana' e 'próximo mês' = a partir de 02/11/2026.",
    "São 7 unidades de entrega: CD01 a CD05 são a frota própria de cada CD, e transrapido (TransRápido) e "
    "viasul (Via Sul) são as parceiras inteiras, de todos os CDs. Numa entrega, a unidade é o cd_id quando "
    "transportadora = 'propria', senão é a transportadora. Regra de corte do farol: % no prazo < 95 = "
    "atenção, < 90 = crítico.",
    "Fórmulas: % no prazo = SUM(entregas_no_prazo) * 100 / SUM(entregas) e custo por entrega = "
    "SUM(custo_total) / SUM(entregas). NUNCA faça média de pct_no_prazo nem de custo_por_entrega de linhas. "
    "Percentuais vão de 0 a 100. Arredonde todo número decimal com 2 casas (ROUND(x, 2)): percentuais, "
    "reais e horas.",
    "Qual fonte usar: mv_unidades para os totais de hoje (quantas unidades em risco, críticas, sob "
    "suspeita). mv_entregas e mv_custos para séries no tempo e recortes por semana ou mês (sempre com "
    "MEASURE()). unidade_situacao_atual para ranking de unidades. O SLA do período inteiro de uma unidade "
    "é o pct_no_prazo da unidade_situacao_atual (ou MEASURE(pct_no_prazo) da mv_entregas sem filtro de semana). "
    "Quando a pergunta não cita unidade, transportadora nem região, o número é o GERAL, numa linha só: "
    "SELECT ROUND(MEASURE(pct_no_prazo), 2) FROM lakehouse_novarota.gold.mv_unidades (91,76% no período), "
    "nunca uma linha por unidade.",
    "SLA por mês ('mês a mês', 'em agosto', 'em outubro'): o mês é o da entrega, não o da semana. Calcule "
    "na silver.entregas com status_entrega = 'entregue', agrupando por trunc(to_date(entregue_em), 'MM') e "
    "ROUND(count_if(no_prazo) * 100.0 / count(*), 2), só os meses com entrega (agosto, setembro e outubro). "
    "A dimensão mes da mv_entregas agrupa semanas e não serve para o SLA mensal.",
    "Por região (Sudeste, Sul, Centro-Oeste, Nordeste, Norte): use silver.entregas.regiao com "
    "status_entrega = 'entregue' e ROUND(count_if(no_prazo) * 100.0 / count(*), 2). Frota própria × "
    "parceiras: silver.entregas com transportadora = 'propria' contra transportadora IN ('transrapido', "
    "'viasul'), somando as duas parceiras juntas.",
    "SLA do cliente × SLA contratual: o SLA do cliente usa a data_prometida do ERP (no_prazo). O contratual "
    "conta da coleta + o prazo por UF do contrato, com metas de 92% (TransRápido) e 95% (Via Sul), e fica em "
    "multa_parceira_mes (pct_no_prazo_contratual, meta_sla_pct, multa_por_atraso, desconto_sla). Quando a "
    "pergunta disser só 'SLA', é o do cliente. 'Cumpriu a meta' = pct_no_prazo_contratual >= meta_sla_pct.",
    "🔍 SLA sob suspeita: unidade ou motorista com o SLA bom porque tem baixa sem entrega (baixa_suspeita = "
    "GPS da baixa a mais de 1 km do endereço do cliente). Responda com motorista_semana (sla_sob_suspeita, "
    "baixas_suspeitas) e confirme com sac_classificado (categoria = 'nao_recebido', "
    "pedido_com_baixa_suspeita). Cite os motoristas pelo motorista_id, com o cd_id.",
    "'Por que a unidade X atrasou' responde com: a % no prazo semana a semana (mv_entregas, mostrando "
    "quando caiu), o pico de volume do Dia das Crianças (03 a 11/10/2026), as categorias do "
    "sac_classificado dos últimos 30 dias (aberto_em >= DATE'2026-10-02', sem elogio e outros) e, para CD "
    "de frota própria, a ocupação dos motoristas no motorista_semana (SUM(paradas) * 100 / "
    "SUM(capacidade_paradas)).",
    "Custo: o aluguel do CD não é custo de entrega (já está fora de custo_total). A fatura das parceiras da "
    "última semana de outubro tem competência 01/11, por isso novembro aparece no fato_custo_mes. Multa e "
    "desconto ficam em multa_parceira_mes. O custo da parceira é a fatura bruta, sem multa.",
    "'Tempo de entrega' = AVG(horas_ate_entrega) da silver.entregas com status_entrega = 'entregue', "
    "nunca média de médias semanais. Mostre em horas e em dias (horas / 24).",
    "Cancelamento = silver.pedidos com status = 'cancelado', sobre todos os pedidos (count(*) de "
    "silver.pedidos). O motivo está em motivo_cancelamento, com os valores 'Pagamento não aprovado', "
    "'Desistência do cliente', 'Produto sem estoque', 'Atraso na entrega' e 'Suspeita de fraude'.",
    "'O que vai dar errado na próxima semana / no próximo mês' junta: as entregas atrasadas em aberto hoje "
    "(silver.entregas, status_entrega = 'em_transito' AND data_prometida < DATE'2026-11-01'), as unidades "
    "com tendencia = 'piorando' e a Black Friday (27/11/2026), um pico de volume como o do Dia das Crianças, "
    "que derrubou o SLA de ~95% para ~85% em outubro. As unidades sem folga de motorista (ocupação alta no "
    "motorista_semana nas últimas 4 semanas) são as que mais vão sofrer. Acrescente as unidades com situacao = "
    "'ok' que têm mais pedidos em faixa_risco alto ou medio no score_atraso_pedido (data_referencia mais "
    "recente), com os principais_fatores. 'Próximo mês' é novembro de 2026: "
    "não peça esclarecimento. Sempre cite a Black Friday de 27/11/2026 e termine com uma lista curta do que "
    "fazer agora, unidade por unidade (por exemplo: reforçar motoristas no CD mais ocupado, cobrar a parceira "
    "abaixo da meta, auditar os motoristas com baixa suspeita, tratar as entregas atrasadas em aberto).",
    "'Chance de atrasar', 'risco de atraso' e 'quais pedidos vão atrasar' usam o score_atraso_pedido na "
    "data_referencia mais recente (data_referencia = (SELECT max(data_referencia) FROM "
    "lakehouse_novarota.gold.score_atraso_pedido)), com prob_atraso, faixa_risco e principais_fatores. A "
    "probabilidade é uma estimativa do modelo, não uma certeza: diga isso na resposta. Pedidos com "
    "data_prometida anterior a 2026-11-01 já estão atrasados (prob_atraso = 1). Mostre a probabilidade em "
    "percentual (prob_atraso * 100, com 2 casas).",
    "'Quais unidades' e 'quais motoristas' devolvem cada um uma vez (agrupe). Quando a pergunta pede "
    "'qual' no singular (o pior, o maior), devolva só a linha que responde (ORDER BY ... LIMIT 1). Quando "
    "pede um número só (quantas, qual o percentual, qual o custo), devolva uma linha.",
    "Motivos de reclamação do SAC ('principais motivos', 'do que os clientes reclamam') usam "
    "sac_classificado.categoria, sem elogio e outros, ligada à silver.entregas pelo pedido_id para ter a "
    "região. Devolva SÓ a coluna motivo e uma coluna de contagem por região (Sudeste, Sul, `Centro-Oeste`, "
    "Nordeste, Norte), uma linha por motivo. NÃO acrescente total, percentual, sem_pedido nem outra coluna "
    "numérica: cada coluna numérica vira uma série do gráfico e o deixa confuso. A unidade que mais concentra "
    "cada motivo vai no texto da resposta, não no resultado.",
]

EXEMPLOS_SQL = [
    (PERGUNTAS_DO_DIRETOR[0], f"""
WITH ultima_ok AS (
  SELECT unidade, max(CASE WHEN farol_da_semana = 'ok' THEN semana END) AS ultima_semana_ok
  FROM {G}.fato_unidade_semana
  GROUP BY unidade
),
desde AS (
  SELECT f.unidade, min(f.semana) AS fora_do_sla_desde
  FROM {G}.fato_unidade_semana f
  JOIN ultima_ok u ON u.unidade = f.unidade
  WHERE f.farol_da_semana <> 'ok' AND f.semana > coalesce(u.ultima_semana_ok, DATE'1900-01-01')
  GROUP BY f.unidade
)
SELECT s.unidade, s.nome, s.situacao, s.pct_no_prazo_ultimas_4_semanas, s.pct_no_prazo, s.tendencia,
       d.fora_do_sla_desde
FROM {G}.unidade_situacao_atual s
LEFT JOIN desde d ON d.unidade = s.unidade
WHERE s.situacao IN ('atenção', 'crítico')
ORDER BY s.pct_no_prazo_ultimas_4_semanas"""),
    (PERGUNTAS_DO_DIRETOR[1], f"""
SELECT semana,
       ROUND(MEASURE(pct_no_prazo), 2) AS pct_no_prazo,
       MEASURE(entregas) AS entregas,
       MEASURE(baixas_suspeitas) AS baixas_suspeitas,
       farol_da_semana
FROM {G}.mv_entregas
WHERE unidade = 'CD01'
GROUP BY semana, farol_da_semana
ORDER BY semana"""),
    (PERGUNTAS_DO_DIRETOR[2], f"""
WITH custo AS (
  SELECT unidade, ROUND(MEASURE(custo_por_entrega), 2) AS custo_por_entrega,
         MEASURE(custo_total) AS custo_total, MEASURE(entregas) AS entregas
  FROM {G}.mv_custos
  GROUP BY unidade
),
contrato AS (
  SELECT transportadora AS unidade,
         ROUND(SUM(entregas_no_prazo_contratual) * 100.0 / SUM(entregas), 2) AS pct_no_prazo_contratual,
         max(meta_sla_pct) AS meta_sla_pct,
         count_if(pct_no_prazo_contratual < meta_sla_pct) AS meses_abaixo_da_meta,
         SUM(multa_por_atraso) AS multa_por_atraso,
         SUM(desconto_sla) AS desconto_sla
  FROM {G}.multa_parceira_mes
  GROUP BY transportadora
)
SELECT c.unidade, c.custo_por_entrega, c.custo_total, c.entregas,
       k.pct_no_prazo_contratual, k.meta_sla_pct, k.meses_abaixo_da_meta, k.multa_por_atraso, k.desconto_sla
FROM custo c
LEFT JOIN contrato k ON k.unidade = c.unidade
ORDER BY c.custo_por_entrega DESC"""),
    (PERGUNTAS_DO_DIRETOR[3], f"""
WITH motoristas AS (
  SELECT motorista_id, cd_id, nome,
         SUM(baixas_suspeitas) AS baixas_suspeitas,
         count_if(sla_sob_suspeita) AS semanas_sla_sob_suspeita,
         ROUND(SUM(entregas_no_prazo) * 100.0 / SUM(entregas), 2) AS pct_no_prazo
  FROM {G}.motorista_semana
  GROUP BY motorista_id, cd_id, nome
  HAVING SUM(baixas_suspeitas) > 0
),
sac AS (
  SELECT e.motorista_id, count(*) AS chamados_nao_recebido
  FROM {G}.sac_classificado t
  JOIN {S}.entregas e ON e.pedido_id = t.pedido_id
  WHERE t.categoria = 'nao_recebido' AND t.pedido_com_baixa_suspeita
  GROUP BY e.motorista_id
)
SELECT m.motorista_id, m.cd_id, m.nome, m.baixas_suspeitas, m.semanas_sla_sob_suspeita, m.pct_no_prazo,
       coalesce(s.chamados_nao_recebido, 0) AS chamados_nao_recebido
FROM motoristas m
LEFT JOIN sac s ON s.motorista_id = m.motorista_id
ORDER BY m.baixas_suspeitas DESC"""),
    ("Qual a chance dos pedidos do CD01 atrasarem?", f"""
WITH score AS (
  SELECT *
  FROM {G}.score_atraso_pedido
  WHERE unidade = 'CD01'
    AND data_referencia = (SELECT max(data_referencia) FROM {G}.score_atraso_pedido)
),
fatores AS (
  SELECT fator, count(*) AS pedidos
  FROM score LATERAL VIEW explode(principais_fatores) f AS fator
  GROUP BY fator
)
SELECT count(*)                                AS pedidos_em_transito,
       ROUND(AVG(prob_atraso) * 100, 2)        AS chance_media_de_atraso_pct,
       count_if(faixa_risco = 'alto')          AS alto,
       count_if(faixa_risco = 'medio')         AS medio,
       count_if(faixa_risco = 'baixo')         AS baixo,
       count_if(data_prometida < DATE'2026-11-01') AS ja_atrasados,
       (SELECT array_join(slice(array_sort(collect_list(named_struct('n', -pedidos, 'f', fator))).f, 1, 3), ', ')
        FROM fatores)                          AS fatores_mais_frequentes
FROM score"""),
    ("Quais são os principais motivos de reclamação no SAC em outubro, e em quais unidades e regiões eles "
     "se concentram?", f"""
SELECT t.categoria                              AS motivo,
       count_if(e.regiao = 'Sudeste')           AS Sudeste,
       count_if(e.regiao = 'Sul')               AS Sul,
       count_if(e.regiao = 'Centro-Oeste')      AS `Centro-Oeste`,
       count_if(e.regiao = 'Nordeste')          AS Nordeste,
       count_if(e.regiao = 'Norte')             AS Norte
FROM {G}.sac_classificado t
JOIN {S}.entregas e ON e.pedido_id = t.pedido_id
WHERE t.aberto_em >= DATE'2026-10-01' AND t.aberto_em < DATE'2026-11-01'
  AND t.categoria NOT IN ('elogio', 'outros')
GROUP BY t.categoria
ORDER BY count(*) DESC"""),
]


def novo_id(chave: str) -> str:
    return hashlib.md5(chave.encode("utf-8")).hexdigest()


def por_id(itens: list[dict]) -> list[dict]:
    return sorted(itens, key=lambda x: x["id"])


def espaco() -> dict:
    return {
        "version": 2,
        "config": {
            "sample_questions": por_id([{"id": novo_id(f"pergunta:{p}"), "question": [p]}
                                        for p in PERGUNTAS_DO_DIRETOR]),
        },
        "data_sources": {
            "tables": [{"identifier": t, "description": [d]} for t, d in sorted(TABELAS.items())],
            "metric_views": [{"identifier": t, "description": [d]} for t, d in sorted(METRIC_VIEWS.items())],
        },
        "instructions": {
            "text_instructions": [{"id": novo_id("instrucoes"), "content": [i + "\n" for i in INSTRUCOES]}],
            "example_question_sqls": por_id([{"id": novo_id(f"exemplo:{p}"), "question": [p],
                                              "sql": [s.strip() + "\n"]} for p, s in EXEMPLOS_SQL]),
        },
    }


def main() -> None:
    e = espaco()
    ids = ([q["id"] for q in e["config"]["sample_questions"]]
           + [i["id"] for i in e["instructions"]["text_instructions"]]
           + [x["id"] for x in e["instructions"]["example_question_sqls"]])
    assert len(ids) == len(set(ids)), "ids repetidos"
    SAIDA.write_text(json.dumps(e, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"genie gravado em {SAIDA.relative_to(RAIZ)} ({len(TABELAS)} tabelas, {len(METRIC_VIEWS)} metric views, "
          f"{len(PERGUNTAS_DO_DIRETOR)} perguntas, {len(EXEMPLOS_SQL)} exemplos de SQL)")


if __name__ == "__main__":
    main()
