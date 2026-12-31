"""Contrato dos arquivos do pipeline, do job e dos testes de qualidade.

Confere, sem Spark, o que o Databricks só descobriria no deploy: o estilo dos arquivos, as
tabelas publicadas, a ordem das tarefas do job e as construções proibidas no projeto.
"""

from __future__ import annotations

import re
from pathlib import Path

import pytest

RAIZ = Path(__file__).resolve().parents[2]
ARQUIVOS_SQL = sorted(p for camada in ("silver", "gold") for p in (RAIZ / "src" / camada).glob("*.sql"))
_CRIACAO = re.compile(r"^CREATE (?:OR REFRESH MATERIALIZED|TEMPORARY) VIEW\s+(\S+)")

por_arquivo = pytest.mark.parametrize("arquivo", ARQUIVOS_SQL, ids=lambda p: f"{p.parent.name}/{p.name}")


def _codigo(arquivo: Path) -> str:
    linhas = arquivo.read_text(encoding="utf-8").splitlines()
    return "\n".join(x for x in linhas if not x.lstrip().startswith("--"))


def _publicadas(camada: str) -> set[str]:
    codigo = "\n".join(_codigo(a) for a in ARQUIVOS_SQL if a.parent.name == camada)
    nomes = re.findall(r"^CREATE OR REFRESH MATERIALIZED VIEW\s+(\S+)", codigo, re.M)
    return {n.rsplit(".", 1)[-1] for n in nomes}


@por_arquivo
def test_estilo_do_projeto(arquivo):
    """Título e parágrafo no topo; cada CREATE precedido de ``---------- nome ----------``."""
    linhas = arquivo.read_text(encoding="utf-8").splitlines()
    assert linhas[0].startswith("-- ") and linhas[1].startswith("-- "), "título + parágrafo"
    for i, linha in enumerate(linhas):
        if _CRIACAO.match(linha):
            anteriores = [x for x in linhas[:i] if x.strip()]
            assert re.fullmatch(r"-{10} \S+ -{10}", anteriores[-1]), f"{arquivo.name}:{i + 1} sem cabeçalho"


@por_arquivo
def test_toda_tabela_tem_comment(arquivo):
    for bloco in re.split(r";\s*(?:\n|$)", _codigo(arquivo)):
        if "CREATE OR REFRESH MATERIALIZED VIEW" in bloco:
            assert re.search(r"^COMMENT '", bloco, re.M), bloco[:120]


@por_arquivo
def test_construcoes_proibidas(arquivo):
    codigo = _codigo(arquivo).lower()
    assert "create or replace table" not in codigo, "não existe dentro do pipeline"
    assert not re.search(r"\bcurrent_(date|timestamp)\b", codigo), "o hoje do projeto é 2026-11-01"


def test_tabelas_publicadas():
    assert _publicadas("silver") == {
        "centros_distribuicao",
        "clientes",
        "entregas",
        "eventos_entrega",
        "lancamentos_custo",
        "motoristas",
        "pedidos",
        "rota_paradas",
        "rotas",
        "sac_tickets",
        "veiculos",
    }
    assert _publicadas("gold") == {
        "fato_custo_mes",
        "fato_unidade_semana",
        "motorista_semana",
        "unidade_situacao_atual",
    }


def test_pipeline_yml_no_fuso_de_brasilia_e_com_as_duas_camadas():
    texto = (RAIZ / "resources" / "novarota_medalhao.pipeline.yml").read_text(encoding="utf-8")
    for camada in ("silver", "gold"):
        assert f"include: ../src/{camada}/**" in texto
    assert "spark.sql.session.timeZone: America/Sao_Paulo" in texto
    assert "serverless: true" in texto


def test_ordem_das_tarefas_do_job():
    texto = (RAIZ / "resources" / "novarota.job.yml").read_text(encoding="utf-8")
    blocos = re.split(r"^ {8}- task_key: ", texto, flags=re.M)[1:]
    dependencias = {
        bloco.split("\n", 1)[0].strip(): set(re.findall(r"^ {12}- task_key: (\w+)", bloco, re.M)) for bloco in blocos
    }
    paralelas = {"testes_de_qualidade", "sac_com_ia", "contratos_com_ia", "score_atraso"}
    assert dependencias == {
        "ingestao_data_lake": set(),
        "conferencia_bronze": {"ingestao_data_lake"},
        "medalhao": {"conferencia_bronze"},
        **{tarefa: {"medalhao"} for tarefa in paralelas},
        "metricas_governadas": paralelas,
    }


def test_testes_de_qualidade_interrompem_com_raise_error():
    texto = (RAIZ / "src" / "testes" / "testes.sql").read_text(encoding="utf-8")
    assert "raise_error(" in texto
    assert [int(n) for n in re.findall(r"^SELECT (\d+)(?: AS numero)?,", texto, re.M)] == list(range(1, 12))
