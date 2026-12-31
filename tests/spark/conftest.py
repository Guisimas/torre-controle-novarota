from __future__ import annotations

import os
import sys

import pytest


@pytest.fixture(scope="session")
def spark(tmp_path_factory):
    from pyspark.sql import SparkSession

    # Os jars vêm do pacote pyspark; um SPARK_HOME de outra versão do Spark quebra a sessão.
    os.environ.pop("SPARK_HOME", None)
    s = (
        SparkSession.builder.master("local[2]")
        .appName("novarota-testes")
        .config("spark.sql.warehouse.dir", str(tmp_path_factory.mktemp("warehouse")))
        .config("spark.sql.shuffle.partitions", "1")
        .config("spark.sql.ansi.enabled", "true")
        .config("spark.sql.session.timeZone", "America/Sao_Paulo")  # o mesmo do pipeline
        .config("spark.ui.enabled", "false")
        .config("spark.ui.showConsoleProgress", "false")
        .getOrCreate()
    )
    yield s
    s.stop()


@pytest.fixture
def silver(spark):
    """``silver("01-cadastros", clientes=[...])`` → tabelas da silver, por nome."""
    from fixtures.silver_local import executar

    yield lambda *arquivos, **bronze: executar(spark, bronze, *arquivos)
    spark.catalog.clearCache()


os.environ.setdefault("PYSPARK_PYTHON", sys.executable)
