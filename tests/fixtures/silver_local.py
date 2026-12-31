"""Executa os arquivos de ``src/silver`` no Spark local, para os testes.

O Spark OSS não tem materialized view nem expectations; este executor lê os mesmos arquivos SQL
do pipeline e reproduz a semântica de cada construção:

- ``MATERIALIZED VIEW`` e ``TEMPORARY VIEW`` viram views temporárias com o nome curto;
- ``lakehouse_novarota.bronze.<tabela>`` vira a view ``bronze_<tabela>``, com as linhas do teste;
- ``CONSTRAINT ... EXPECT (...) ON VIOLATION FAIL UPDATE`` é avaliada linha a linha, e uma
  violação interrompe a atualização (``FalhaPipeline``), como no Databricks. A expectativa sem
  ``FAIL UPDATE`` só registra, então não interrompe.
"""

from __future__ import annotations

import json
import re
from pathlib import Path

from pyspark.sql import DataFrame, SparkSession

from fixtures.bronze import ESQUEMAS

SILVER = Path(__file__).resolve().parents[2] / "src" / "silver"

_CRIACAO = re.compile(r"^CREATE (?:OR REFRESH MATERIALIZED|TEMPORARY) VIEW\s+(\w+)")


class FalhaPipeline(RuntimeError):
    """Uma expectativa com ``FAIL UPDATE`` reprovou: a atualização parou."""


def dividir(sql: str) -> list[str]:
    """Comandos de um arquivo, sem os comentários de linha."""
    comandos, atual, aspas, i = [], [], None, 0
    while i < len(sql):
        c = sql[i]
        if aspas is None and sql.startswith("--", i):
            fim = sql.find("\n", i)
            i = len(sql) if fim == -1 else fim
            continue
        if aspas is None and c in "'\"":
            aspas = c
        elif c == aspas:
            aspas = None
        if c == ";" and aspas is None:
            comandos.append("".join(atual))
            atual = []
        else:
            atual.append(c)
        i += 1
    comandos.append("".join(atual))
    return [c.strip() for c in comandos if c.strip()]


def _fecha(texto: str, inicio: int) -> int:
    """Índice do parêntese que fecha o aberto em ``inicio``."""
    nivel, aspas = 0, False
    for i in range(inicio, len(texto)):
        c = texto[i]
        if c == "'":
            aspas = not aspas
        elif not aspas and c == "(":
            nivel += 1
        elif not aspas and c == ")":
            nivel -= 1
            if nivel == 0:
                return i
    raise ValueError(f"Parêntese sem fechamento em: {texto[inicio : inicio + 80]}")


def expectativas_que_param(cabecalho: str) -> list[tuple[str, str]]:
    """``CONSTRAINT nome EXPECT (expr) ON VIOLATION FAIL UPDATE`` → [(nome, expr)]."""
    saida = []
    for m in re.finditer(r"CONSTRAINT\s+(\w+)\s+EXPECT\s*\(", cabecalho):
        abre = m.end() - 1
        fecha = _fecha(cabecalho, abre)
        if re.match(r"\s*ON VIOLATION FAIL UPDATE", cabecalho[fecha + 1 :]):
            saida.append((m.group(1), cabecalho[abre + 1 : fecha]))
    return saida


def _criar_bronze(spark: SparkSession, tabela: str, linhas: list[dict]) -> None:
    # O JSON é lido na JVM; o createDataFrame abriria um processo Python por tabela, lento no Windows.
    spark.sql(
        "SELECT inline(from_json(:linhas, :esquema))",
        args={"linhas": json.dumps(linhas), "esquema": f"array<struct<{ESQUEMAS[tabela]}>>"},
    ).createOrReplaceTempView(f"bronze_{tabela}")


def _conferir(df: DataFrame, nome: str, regras: list[tuple[str, str]]) -> None:
    if not regras:
        return
    contas = [f"count_if(NOT coalesce(({expressao}), false)) AS {regra}" for regra, expressao in regras]
    violacoes = {regra: n for regra, n in df.selectExpr(*contas).first().asDict().items() if n}
    if violacoes:
        raise FalhaPipeline(f"{nome}: expectativas violadas (linhas): {violacoes}")


def executar(spark: SparkSession, bronze: dict[str, list[dict]], *arquivos: str) -> dict[str, DataFrame]:
    """Roda os arquivos na ordem dada; as tabelas da bronze não informadas ficam vazias."""
    codigos = [(SILVER / f"{arquivo}.sql").read_text(encoding="utf-8") for arquivo in arquivos]
    lidas = set(re.findall(r"lakehouse_novarota\.bronze\.(\w+)", "\n".join(codigos)))
    assert set(bronze) <= lidas, "tabela da bronze que nenhum dos arquivos lê"
    for tabela in lidas:
        _criar_bronze(spark, tabela, bronze.get(tabela, []))

    tabelas = {}
    for codigo in codigos:
        for comando in dividir(codigo):
            criacao = _CRIACAO.match(comando)
            if not criacao:
                raise ValueError(f"Comando não suportado no executor local: {comando[:80]}")
            nome = criacao.group(1)
            corte = re.search(r"\bAS\s+(?=SELECT\b|WITH\b)", comando)
            consulta = re.sub(r"lakehouse_novarota\.bronze\.(\w+)", r"bronze_\1", comando[corte.end() :])
            df = spark.sql(consulta).cache()
            _conferir(df, nome, expectativas_que_param(comando[: corte.start()]))
            df.createOrReplaceTempView(nome)
            tabelas[nome] = df
    return tabelas


def por_chave(df: DataFrame, chave: str) -> dict:
    """Linhas indexadas pela chave, que precisa ser única.

    Os timestamps saem como texto no fuso da sessão: o ``collect()`` os converteria para o fuso do
    processo Python, que no CI é UTC.
    """
    colunas = [f"CAST({c} AS STRING) AS {c}" if t == "timestamp" else c for c, t in df.dtypes]
    linhas = df.selectExpr(*colunas).collect()
    saida = {linha[chave]: linha for linha in linhas}
    assert len(saida) == len(linhas), f"{chave} repetido"
    return saida
