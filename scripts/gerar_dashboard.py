"""Gera o dashboard AI/BI da Torre de Controle da NovaRota.

O dashboard é escrito como código: as consultas ficam no dicionário DATASETS e os widgets são
montados por funções pequenas, no formato da skill databricks-aibi-dashboards (GRID_V1, grade de
12 colunas). A saída é resources/dashboard-torre.lvdash.json.

As consultas da gold usam o nome puro da tabela; o catálogo e o schema vêm do recurso do bundle
(dataset_catalog e dataset_schema). A silver.entregas vai com o nome completo. Toda razão é SUM/SUM,
e o "hoje" é DATE'2026-11-01'.

Uso:
  python scripts/gerar_dashboard.py
  python scripts/gerar_dashboard.py --conferir caminho/consultas.sql
    (grava também as consultas com lakehouse_novarota.gold. prefixado, para o scripts/run_sql.py)
"""

import argparse
import json
import pathlib
import re

RAIZ = pathlib.Path(__file__).resolve().parent.parent
SAIDA = RAIZ / "resources" / "dashboard-torre.lvdash.json"

TABELAS_GOLD = [
    "fato_unidade_semana", "fato_custo_mes", "unidade_situacao_atual",
    "motorista_semana", "sac_classificado", "multa_parceira_mes",
]

VERDE, PETROLEO = "#00B37E", "#0E5E6F"
FUNDO, CARTAO, TEXTO, TEXTO_2 = "#0F1714", "#18241F", "#E6F2EC", "#93A89F"
CRITICO, ATENCAO, OK = "#F25C54", "#F4B942", "#4FD1C5"
CORES_CUSTO = ["#00B37E", "#0E5E6F", "#4FD1C5", "#F4B942", "#93A89F", "#7FD8B5"]
FAROL = [
    {"value": "crítico", "color": CRITICO},
    {"value": "atenção", "color": ATENCAO},
    {"value": "ok", "color": OK},
]

UNIDADE = "CASE WHEN transportadora = 'propria' THEN cd_id ELSE transportadora END"

DATASETS = {
    # ---------- operação ----------
    "kpis_operacao": ("KPIs da operação", """
WITH semanas AS (
  SELECT sum(entregas) AS entregas,
         sum(entregas_no_prazo) AS no_prazo,
         sum(CASE WHEN semana >= DATE'2026-10-05' THEN entregas END) AS entregas_4s,
         sum(CASE WHEN semana >= DATE'2026-10-05' THEN entregas_no_prazo END) AS no_prazo_4s,
         sum(baixas_suspeitas) AS baixas_suspeitas
  FROM fato_unidade_semana
),
custo AS (SELECT sum(custo_total) AS custo_total FROM fato_custo_mes),
farol AS (
  SELECT count_if(situacao = 'crítico') AS unidades_criticas,
         count_if(situacao = 'atenção') AS unidades_em_atencao
  FROM unidade_situacao_atual
)
SELECT s.entregas,
       s.no_prazo / s.entregas AS pct_no_prazo,
       s.no_prazo_4s / s.entregas_4s AS pct_no_prazo_4_semanas,
       c.custo_total / s.entregas AS custo_por_entrega,
       f.unidades_criticas,
       f.unidades_em_atencao,
       s.baixas_suspeitas
FROM semanas s CROSS JOIN custo c CROSS JOIN farol f
"""),
    "sla_4_semanas_unidade": ("% no prazo das últimas 4 semanas por unidade", """
SELECT unidade, pct_no_prazo_ultimas_4_semanas / 100 AS pct_no_prazo_4_semanas, situacao
FROM unidade_situacao_atual
ORDER BY pct_no_prazo_ultimas_4_semanas
"""),
    "sla_semanal_tipo": ("% no prazo semanal por tipo de unidade", """
SELECT semana, tipo_unidade,
       sum(entregas_no_prazo) / sum(entregas) AS pct_no_prazo
FROM fato_unidade_semana
WHERE semana >= DATE'2026-08-03'
GROUP BY semana, tipo_unidade
ORDER BY semana, tipo_unidade
"""),
    "sla_x_custo_unidade": ("% no prazo × custo por entrega", """
SELECT unidade, pct_no_prazo / 100 AS pct_no_prazo, custo_por_entrega, entregas, situacao
FROM unidade_situacao_atual
"""),
    "situacao_unidades": ("Situação atual das unidades", """
SELECT unidade, tipo_unidade, entregas,
       pct_no_prazo / 100 AS pct_no_prazo,
       pct_no_prazo_ultimas_4_semanas / 100 AS pct_no_prazo_4_semanas,
       tendencia, custo_por_entrega, baixas_suspeitas, situacao
FROM unidade_situacao_atual
ORDER BY pct_no_prazo_ultimas_4_semanas
"""),
    "atrasadas_em_aberto": ("Entregas atrasadas em aberto hoje", f"""
SELECT pedido_id,
       {UNIDADE} AS unidade,
       uf,
       data_prometida,
       datediff(DATE'2026-11-01', data_prometida) AS dias_de_atraso
FROM lakehouse_novarota.silver.entregas
WHERE status_entrega = 'em_transito'
  AND data_prometida < DATE'2026-11-01'
ORDER BY dias_de_atraso DESC, pedido_id
"""),
    # ---------- motoristas ----------
    "top_motoristas_alerta": ("Top 15 motoristas por baixas suspeitas e tickets", """
SELECT motorista_id || ' · ' || nome AS motorista,
       sum(baixas_suspeitas) AS baixas_suspeitas,
       sum(tickets_sac) AS tickets_sac,
       sum(baixas_suspeitas) + sum(tickets_sac) AS alertas
FROM motorista_semana
GROUP BY motorista_id, nome
ORDER BY alertas DESC
LIMIT 15
"""),
    "desempenho_motoristas": ("Desempenho por motorista no período", """
SELECT motorista_id, nome, cd_id, vinculo, temporario,
       sum(rotas) AS rotas,
       sum(entregas) AS entregas,
       sum(entregas_no_prazo) / sum(entregas) AS pct_no_prazo,
       sum(tentativas_sem_sucesso) / (sum(entregas) + sum(tentativas_sem_sucesso)) AS pct_insucesso,
       sum(baixas_suspeitas) AS baixas_suspeitas,
       sum(tickets_sac) AS tickets_sac,
       bool_or(sla_sob_suspeita) AS sla_sob_suspeita
FROM motorista_semana
GROUP BY motorista_id, nome, cd_id, vinculo, temporario
ORDER BY pct_no_prazo ASC NULLS LAST, baixas_suspeitas DESC
"""),
    "sac_categoria_unidade": ("Chamados do SAC por categoria e unidade (30 dias)", """
SELECT CASE WHEN e.transportadora = 'propria' THEN e.cd_id ELSE e.transportadora END AS unidade,
       s.categoria,
       count(*) AS chamados
FROM sac_classificado s
JOIN lakehouse_novarota.silver.entregas e ON e.pedido_id = s.pedido_id
WHERE s.aberto_em >= DATE'2026-11-01' - INTERVAL 30 DAYS
  AND s.categoria NOT IN ('elogio', 'outros')
GROUP BY 1, 2
"""),
    # ---------- parceiras e custo ----------
    "kpis_parceiras": ("KPIs das parceiras", """
SELECT sum(fatura_bruta) AS fatura_bruta,
       sum(multa_por_atraso) AS multa_por_atraso,
       sum(desconto_sla) AS desconto_sla,
       sum(fatura_liquida) AS fatura_liquida
FROM multa_parceira_mes
"""),
    "sla_contratual_mes": ("% no prazo contratual por mês", """
SELECT mes,
       CASE transportadora WHEN 'transrapido' THEN 'TransRápido' ELSE 'Via Sul' END AS transportadora,
       entregas_no_prazo_contratual / entregas AS pct_no_prazo_contratual,
       meta_sla_pct / 100 AS meta
FROM multa_parceira_mes
WHERE entregas > 0
ORDER BY mes, transportadora
"""),
    "custo_categoria_unidade": ("Custo por categoria e unidade", """
SELECT unidade, categoria, sum(valor) AS custo
FROM (
  SELECT unidade,
         stack(6,
           'combustível',   custo_combustivel,
           'agregado',      custo_agregado,
           'pedágio',       custo_pedagio,
           'folha',         custo_folha,
           'manutenção',    custo_manutencao,
           'transportadora', custo_transportadora) AS (categoria, valor)
  FROM fato_custo_mes
)
GROUP BY unidade, categoria
"""),
    "multa_parceira": ("Multa contratual por parceira e mês", """
SELECT CASE transportadora WHEN 'transrapido' THEN 'TransRápido' ELSE 'Via Sul' END AS transportadora,
       mes, entregas,
       pct_no_prazo_contratual / 100 AS pct_no_prazo_contratual,
       meta_sla_pct / 100 AS meta,
       multa_por_atraso, desconto_sla, fatura_bruta, fatura_liquida
FROM multa_parceira_mes
ORDER BY transportadora, mes
"""),
}

# ---------- formatos ----------
PCT = {"type": "number-percent", "decimalPlaces": {"type": "exact", "places": 2}}
PCT_EIXO = {"type": "number-percent", "decimalPlaces": {"type": "max", "places": 0}}
BRL = {"type": "number-currency", "currencyCode": "BRL", "decimalPlaces": {"type": "exact", "places": 2}}
BRL_COMPACTO = {"type": "number-currency", "currencyCode": "BRL", "abbreviation": "compact",
                "decimalPlaces": {"type": "max", "places": 1}}
INTEIRO = {"type": "number", "decimalPlaces": {"type": "exact", "places": 0}}


def linha_ref(valor, rotulo, cor):
    return {"type": "horizontal-line",
            "encodings": {"y": {"dataValue": str(valor), "dataType": "DOUBLE"},
                          "label": {"value": rotulo}, "color": {"value": cor}}}


def campos(nomes):
    return [{"name": n, "expression": f"`{n}`"} for n in nomes]


def consulta(dataset, nomes):
    return [{"name": "main_query",
             "query": {"datasetName": dataset, "fields": campos(nomes), "disaggregated": True}}]


def quadro(titulo, descricao=None):
    q = {"showTitle": True, "title": titulo}
    if descricao:
        q.update({"showDescription": True, "description": descricao})
    return q


def posicao(x, y, w, h):
    return {"x": x, "y": y, "width": w, "height": h}


def texto(nome, pergunta, subtitulo, pos):
    return {"widget": {"name": nome,
                       "multilineTextboxSpec": {"lines": [f"## {pergunta}\n", "\n", subtitulo]}},
            "position": pos}


def contador(nome, dataset, campo, titulo, formato, pos, descricao=None):
    valor = {"fieldName": campo, "displayName": titulo}
    if formato:
        valor["format"] = formato
    return {"widget": {"name": nome, "queries": consulta(dataset, [campo]),
                       "spec": {"version": 2, "widgetType": "counter",
                                "encodings": {"value": valor},
                                "frame": quadro(titulo, descricao)}},
            "position": pos}


def grafico(nome, dataset, tipo, nomes, encodings, titulo, pos, descricao=None,
            anotacoes=None, mark=None, versao=3):
    spec = {"version": versao, "widgetType": tipo, "encodings": encodings,
            "frame": quadro(titulo, descricao)}
    if anotacoes:
        spec["annotations"] = anotacoes
    if mark:
        spec["mark"] = mark
    return {"widget": {"name": nome, "queries": consulta(dataset, nomes), "spec": spec},
            "position": pos}


def tabela(nome, dataset, colunas, titulo, pos, descricao=None):
    cols = []
    for c in colunas:
        col = {"fieldName": c[0], "displayName": c[1]}
        if len(c) > 2 and c[2]:
            col["format"] = c[2]
        cols.append(col)
    return {"widget": {"name": nome, "queries": consulta(dataset, [c[0] for c in colunas]),
                       "spec": {"version": 2, "widgetType": "table",
                                "encodings": {"columns": cols},
                                "frame": quadro(titulo, descricao)}},
            "position": pos}


def pagina_operacao():
    p = "Onde o SLA está estourando agora?"
    w = [texto("titulo_operacao", p,
               "Período de 01/08 a 31/10/2026, hoje = 01/11/2026. Farol: abaixo de 95% é atenção e "
               "abaixo de 90% é crítico.", posicao(0, 0, 12, 2))]
    k = "kpis_operacao"
    w += [
        contador("kpi_entregas", k, "entregas", "Entregas no período", INTEIRO, posicao(0, 2, 3, 3)),
        contador("kpi_pct_periodo", k, "pct_no_prazo", "% no prazo do período", PCT, posicao(3, 2, 3, 3)),
        contador("kpi_pct_4_semanas", k, "pct_no_prazo_4_semanas", "% no prazo · últimas 4 semanas", PCT,
                 posicao(6, 2, 3, 3), "Semanas a partir de 05/10"),
        contador("kpi_custo_entrega", k, "custo_por_entrega", "Custo por entrega", BRL, posicao(9, 2, 3, 3),
                 "Custo total sem aluguel ÷ entregas"),
        contador("kpi_criticas", k, "unidades_criticas", "Unidades críticas", INTEIRO, posicao(0, 5, 4, 3),
                 "Das 7, pelas últimas 4 semanas"),
        contador("kpi_atencao", k, "unidades_em_atencao", "Unidades em atenção", INTEIRO, posicao(4, 5, 4, 3),
                 "Das 7, pelas últimas 4 semanas"),
        contador("kpi_baixas", k, "baixas_suspeitas", "Baixas suspeitas", INTEIRO, posicao(8, 5, 4, 3),
                 "GPS da baixa a mais de 1 km do cliente"),
    ]
    w.append(grafico(
        "sla_4_semanas_unidade", "sla_4_semanas_unidade", "bar",
        ["unidade", "pct_no_prazo_4_semanas", "situacao"],
        {"x": {"fieldName": "unidade", "scale": {"type": "categorical"}, "displayName": "Unidade"},
         "y": {"fieldName": "pct_no_prazo_4_semanas", "scale": {"type": "quantitative"},
               "displayName": "% no prazo", "format": PCT_EIXO},
         "color": {"fieldName": "situacao", "scale": {"type": "categorical", "mappings": FAROL},
                   "displayName": "Situação"}},
        "% no prazo das últimas 4 semanas por unidade", posicao(0, 8, 6, 7),
        "Regra de corte: 95% atenção, 90% crítico",
        [linha_ref(0.95, "95% · atenção", ATENCAO), linha_ref(0.90, "90% · crítico", CRITICO)]))
    w.append(grafico(
        "sla_semanal_tipo", "sla_semanal_tipo", "line",
        ["semana", "tipo_unidade", "pct_no_prazo"],
        {"x": {"fieldName": "semana", "scale": {"type": "temporal"}, "displayName": "Semana"},
         "y": {"fieldName": "pct_no_prazo", "scale": {"type": "quantitative"},
               "displayName": "% no prazo", "format": PCT_EIXO},
         "color": {"fieldName": "tipo_unidade", "displayName": "Tipo de unidade",
                   "scale": {"type": "categorical", "mappings": [
                       {"value": "frota_propria", "color": VERDE},
                       {"value": "parceira", "color": PETROLEO}]}}},
        "% no prazo semanal", posicao(6, 8, 6, 7),
        "Frota própria × parceiras; a queda de outubro é o pico do Dia das Crianças",
        [linha_ref(0.95, "95%", ATENCAO), linha_ref(0.90, "90%", CRITICO),
         {"type": "vertical-line",
          "encodings": {"x": {"dataValue": "2026-10-12", "dataType": "DATE"},
                        "label": {"value": "Dia das Crianças"}, "color": {"value": TEXTO_2}}}]))
    w.append(grafico(
        "sla_x_custo_unidade", "sla_x_custo_unidade", "scatter",
        ["unidade", "pct_no_prazo", "custo_por_entrega", "entregas", "situacao"],
        {"x": {"fieldName": "custo_por_entrega", "scale": {"type": "quantitative"},
               "displayName": "Custo por entrega", "format": BRL},
         "y": {"fieldName": "pct_no_prazo", "scale": {"type": "quantitative"},
               "displayName": "% no prazo", "format": PCT_EIXO},
         "size": {"fieldName": "entregas", "scale": {"type": "quantitative"}, "displayName": "Entregas"},
         "color": {"fieldName": "situacao", "scale": {"type": "categorical", "mappings": FAROL},
                   "displayName": "Situação"},
         "extra": [{"fieldName": "unidade", "displayName": "Unidade"}]},
        "% no prazo × custo por entrega", posicao(0, 15, 5, 8),
        "Um ponto por unidade; o tamanho é o volume de entregas"))
    w.append(tabela(
        "situacao_unidades", "situacao_unidades",
        [("unidade", "Unidade"), ("tipo_unidade", "Tipo"), ("entregas", "Entregas", INTEIRO),
         ("pct_no_prazo", "% no prazo", PCT), ("pct_no_prazo_4_semanas", "% últimas 4 semanas", PCT),
         ("tendencia", "Tendência"), ("custo_por_entrega", "Custo por entrega", BRL),
         ("baixas_suspeitas", "Baixas suspeitas", INTEIRO), ("situacao", "Situação")],
        "Situação atual das unidades", posicao(5, 15, 7, 8)))
    w.append(tabela(
        "atrasadas_em_aberto", "atrasadas_em_aberto",
        [("pedido_id", "Pedido"), ("unidade", "Unidade"), ("uf", "UF"),
         ("data_prometida", "Data prometida"), ("dias_de_atraso", "Dias de atraso até hoje", INTEIRO)],
        "Entregas atrasadas em aberto hoje", posicao(0, 23, 12, 7),
        "Em trânsito com a data prometida antes de 01/11/2026"))
    return {"name": "operacao", "displayName": "Operação", "pageType": "PAGE_TYPE_CANVAS",
            "layoutVersion": "GRID_V1", "layout": w}


def pagina_motoristas():
    p = "Quem está entregando mal, e quem está dando baixa sem entregar?"
    w = [texto("titulo_motoristas", p,
               "Baixa suspeita: o GPS da baixa ficou a mais de 1 km do endereço do cliente. 🔍 SLA sob "
               "suspeita: SLA de 95% ou mais numa semana com baixa suspeita, ou seja, o motorista parece "
               "ótimo no SLA porque dá baixa sem entregar.", posicao(0, 0, 12, 2))]
    w.append(grafico(
        "top_motoristas_alerta", "top_motoristas_alerta", "bar",
        ["motorista", "baixas_suspeitas", "tickets_sac"],
        {"x": {"scale": {"type": "quantitative"}, "fields": [
                {"fieldName": "baixas_suspeitas", "displayName": "Baixas suspeitas"},
                {"fieldName": "tickets_sac", "displayName": "Tickets do SAC"}]},
         "y": {"fieldName": "motorista", "scale": {"type": "categorical"}, "displayName": "Motorista"},
         "color": {"scale": {"type": "categorical", "mappings": [
             {"value": "Baixas suspeitas", "color": CRITICO},
             {"value": "Tickets do SAC", "color": ATENCAO}]}}},
        "Top 15 motoristas · baixas suspeitas + tickets do SAC", posicao(0, 2, 6, 9),
        "No período inteiro"))
    w.append(grafico(
        "sac_categoria_unidade", "sac_categoria_unidade", "bar",
        ["unidade", "categoria", "chamados"],
        {"x": {"fieldName": "unidade", "scale": {"type": "categorical"}, "displayName": "Unidade"},
         "y": {"fieldName": "chamados", "scale": {"type": "quantitative"}, "displayName": "Chamados"},
         "color": {"fieldName": "categoria", "scale": {"type": "categorical", "mappings": [
             {"value": "nao_recebido", "color": CRITICO},
             {"value": "atraso", "color": ATENCAO},
             {"value": "avaria", "color": PETROLEO},
             {"value": "endereco", "color": OK},
             {"value": "cancelamento", "color": TEXTO_2},
             {"value": "cobranca", "color": "#7FD8B5"}]}, "displayName": "Categoria"}},
        "Chamados do SAC por categoria e unidade", posicao(6, 2, 6, 9),
        "Últimos 30 dias, sem elogio e outros"))
    w.append(tabela(
        "desempenho_motoristas", "desempenho_motoristas",
        [("motorista_id", "Motorista"), ("nome", "Nome"), ("cd_id", "CD"), ("vinculo", "Vínculo"),
         ("temporario", "Temporário"), ("rotas", "Rotas", INTEIRO), ("entregas", "Entregas", INTEIRO),
         ("pct_no_prazo", "% no prazo", PCT), ("pct_insucesso", "% insucesso", PCT),
         ("baixas_suspeitas", "Baixas suspeitas", INTEIRO), ("tickets_sac", "Tickets SAC", INTEIRO),
         ("sla_sob_suspeita", "🔍 SLA sob suspeita")],
        "Desempenho por motorista no período", posicao(0, 11, 12, 10),
        "Do pior para o melhor % no prazo"))
    return {"name": "motoristas", "displayName": "Motoristas", "pageType": "PAGE_TYPE_CANVAS",
            "layoutVersion": "GRID_V1", "layout": w}


def pagina_parceiras():
    p = "Quanto custa entregar, e as parceiras cumprem o contrato?"
    w = [texto("titulo_parceiras", p,
               "SLA contratual: da coleta ao prazo por UF do contrato em PDF. Metas: TransRápido 92% e "
               "Via Sul 95%.", posicao(0, 0, 12, 2))]
    k = "kpis_parceiras"
    w += [
        contador("kpi_fatura_bruta", k, "fatura_bruta", "Fatura bruta das parceiras", BRL, posicao(0, 2, 3, 3)),
        contador("kpi_multa", k, "multa_por_atraso", "Multa por atraso", BRL, posicao(3, 2, 3, 3)),
        contador("kpi_desconto", k, "desconto_sla", "Desconto de SLA", BRL, posicao(6, 2, 3, 3)),
        contador("kpi_fatura_liquida", k, "fatura_liquida", "Fatura líquida", BRL, posicao(9, 2, 3, 3)),
    ]
    w.append(grafico(
        "sla_contratual_mes", "sla_contratual_mes", "bar",
        ["mes", "transportadora", "pct_no_prazo_contratual"],
        {"x": {"fieldName": "mes", "scale": {"type": "temporal"}, "displayName": "Mês"},
         "y": {"fieldName": "pct_no_prazo_contratual", "scale": {"type": "quantitative"},
               "displayName": "% no prazo contratual", "format": PCT_EIXO},
         "color": {"fieldName": "transportadora", "displayName": "Parceira",
                   "scale": {"type": "categorical", "mappings": [
                       {"value": "TransRápido", "color": PETROLEO},
                       {"value": "Via Sul", "color": OK}]}}},
        "% no prazo contratual por mês", posicao(0, 5, 6, 8),
        "Meta TransRápido 92% · meta Via Sul 95%",
        [linha_ref(0.92, "meta TransRápido 92%", PETROLEO), linha_ref(0.95, "meta Via Sul 95%", OK)],
        mark={"layout": "group"}))
    w.append(grafico(
        "custo_categoria_unidade", "custo_categoria_unidade", "bar",
        ["unidade", "categoria", "custo"],
        {"x": {"fieldName": "unidade", "scale": {"type": "categorical"}, "displayName": "Unidade"},
         "y": {"fieldName": "custo", "scale": {"type": "quantitative"}, "displayName": "Custo",
               "format": BRL_COMPACTO},
         "color": {"fieldName": "categoria", "displayName": "Categoria",
                   "scale": {"type": "categorical", "mappings": [
                       {"value": c, "color": h} for c, h in zip(
                           ["combustível", "agregado", "pedágio", "folha", "manutenção", "transportadora"],
                           CORES_CUSTO, strict=True)]}}},
        "Custo por categoria e unidade", posicao(6, 5, 6, 8),
        "Agosto a novembro, sem o aluguel do CD"))
    w.append(tabela(
        "multa_parceira", "multa_parceira",
        [("transportadora", "Parceira"), ("mes", "Mês"), ("entregas", "Entregas", INTEIRO),
         ("pct_no_prazo_contratual", "% contratual", PCT), ("meta", "Meta", PCT),
         ("multa_por_atraso", "Multa", BRL), ("desconto_sla", "Desconto", BRL),
         ("fatura_bruta", "Fatura bruta", BRL), ("fatura_liquida", "Fatura líquida", BRL)],
        "Multa contratual por parceira e mês", posicao(0, 13, 12, 7),
        "Novembro tem só a fatura da última semana de outubro (competência 01/11)"))
    return {"name": "parceiras_custo", "displayName": "Parceiras e custo", "pageType": "PAGE_TYPE_CANVAS",
            "layoutVersion": "GRID_V1", "layout": w}


def linhas_sql(sql):
    return [l + "\n" for l in sql.strip().splitlines()]


def dashboard():
    return {
        "datasets": [{"name": n, "displayName": d, "queryLines": linhas_sql(s)}
                     for n, (d, s) in DATASETS.items()],
        "pages": [pagina_operacao(), pagina_motoristas(), pagina_parceiras()],
        "uiSettings": {"theme": {
            "canvasBackgroundColor": {"light": "#F4F8F6", "dark": FUNDO},
            "widgetBackgroundColor": {"light": "#FFFFFF", "dark": CARTAO},
            "widgetBorderColor": {"light": "#FFFFFF", "dark": CARTAO},
            "fontColor": {"light": "#0F1714", "dark": TEXTO},
            "selectionColor": {"light": VERDE, "dark": VERDE},
            "visualizationColors": [VERDE, PETROLEO, OK, ATENCAO, TEXTO_2, "#7FD8B5", CRITICO],
            "widgetHeaderAlignment": "LEFT",
            "widgetCornerRadius": 10,
        }},
    }


def com_prefixo(sql):
    for t in TABELAS_GOLD:
        sql = re.sub(rf"(?<![.\w]){t}\b", f"lakehouse_novarota.gold.{t}", sql)
    return sql


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--conferir", help="grava as consultas com o nome completo da gold neste arquivo .sql")
    a = ap.parse_args()

    SAIDA.write_text(json.dumps(dashboard(), ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"dashboard gravado em {SAIDA.relative_to(RAIZ)} ({len(DATASETS)} datasets, 3 páginas)")

    if a.conferir:
        corpo = ";\n\n".join(com_prefixo(s.strip()) for _, s in DATASETS.values()) + ";\n"
        pathlib.Path(a.conferir).write_text(corpo, encoding="utf-8")
        print(f"consultas de conferência gravadas em {a.conferir}")


if __name__ == "__main__":
    main()
