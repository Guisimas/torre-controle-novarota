"""Regras de limpeza de ``01-cadastros.sql`` e ``02-pedidos.sql``."""

from __future__ import annotations

from datetime import date
from decimal import Decimal

import pytest

pytest.importorskip("pyspark")

from fixtures import bronze as b
from fixtures.silver_local import FalhaPipeline, por_chave

pytestmark = pytest.mark.spark


def _variantes(linha, coluna: str, valores: list, chave: str, formato: str) -> list[dict]:
    """Uma linha por valor, com a chave numerada a partir de 1."""
    return [linha(**{chave: formato.format(i), coluna: v}) for i, v in enumerate(valores, 1)]


# ------------------------------------------------------------------ clientes
def _clientes(silver, coluna: str, valores: list) -> list:
    linhas = _variantes(b.cliente, coluna, valores, "cliente_id", "CLI{:06d}")
    saida = por_chave(silver("01-cadastros", clientes=linhas)["clientes"], "cliente_id")
    return [saida[linha["cliente_id"]][coluna] for linha in linhas]


def test_clientes_descarta_vazias_total_e_duplicados(silver):
    linhas = [
        b.cliente(email="ANA@EXEMPLO.COM"),
        b.cliente(email="ana@exemplo.com"),
        dict.fromkeys(b.cliente()),
        dict.fromkeys(b.cliente()) | {"cliente_id": "Total de registros: 15163"},
    ]
    saida = por_chave(silver("01-cadastros", clientes=linhas)["clientes"], "cliente_id")
    assert list(saida) == ["CLI000123"]
    assert saida["CLI000123"].email == "ana@exemplo.com"


def test_cpf_so_com_digitos_e_zeros_a_esquerda(silver):
    valores = ["012.345.678-90", "123456789-01", "1234567890", "4.96E10"]
    assert _clientes(silver, "cpf", valores) == ["01234567890", "12345678901", "01234567890", "49600000000"]


def test_telefone_sem_mascara_nem_codigo_do_pais(silver):
    # o DDD 55 (RS) tem 11 dígitos e não pode ser confundido com o código do país
    valores = ["11987654321", "(11) 98765-4321", "+55 11 987654321", "(55) 98765-4321"]
    assert _clientes(silver, "telefone", valores) == ["11987654321"] * 3 + ["55987654321"]


def test_nome_so_muda_quando_esta_em_caixa_alta(silver):
    assert _clientes(silver, "nome", ["ANA SOUZA", "Ana de Souza"]) == ["Ana Souza", "Ana de Souza"]


def test_data_de_cadastro_nos_dois_formatos(silver):
    assert _clientes(silver, "data_cadastro", ["2025-08-10 00:00:00", "10/08/2025"]) == [date(2025, 8, 10)] * 2


def test_aceite_de_marketing_vira_booleano(silver):
    valores = ["Sim", "S", "TRUE", "Não", "N", "FALSE"]
    assert _clientes(silver, "aceita_marketing", valores) == [True] * 3 + [False] * 3


def test_uf_maiuscula_e_latitude_ausente_continua_nula(silver):
    assert _clientes(silver, "uf", ["sp", "SP"]) == ["SP", "SP"]
    assert _clientes(silver, "latitude", ["-22.9", None]) == [-22.9, None]


# ------------------------------------------------------------------ motoristas
def test_motorista_temporario_e_flag_e_nao_sai_da_tabela(silver):
    linhas = [
        b.motorista(),
        b.motorista(id="MOT-0030", vinculo="AGREGADO", ativo=False, data_desligamento="2026-10-20"),
    ]
    saida = por_chave(silver("01-cadastros", motoristas=linhas)["motoristas"], "motorista_id")
    assert (saida["MOT-0007"].vinculo, saida["MOT-0007"].temporario) == ("clt", False)
    assert (saida["MOT-0030"].vinculo, saida["MOT-0030"].temporario) == ("agregado", True)
    assert saida["MOT-0007"].cpf == "01234567890"
    assert saida["MOT-0007"].data_admissao == date(2024, 3, 15)


def test_placa_normalizada_nos_dois_padroes(silver):
    linhas = [{"placa": "ABC-1234"}, {"placa": "abc1d23"}]
    saida = por_chave(silver("01-cadastros", veiculos=linhas)["veiculos"], "placa")
    assert [saida[x["placa"]].placa_normalizada for x in linhas] == ["ABC1234", "ABC1D23"]


# ------------------------------------------------------------------ pedidos
def _tabela_pedidos(silver, linhas: list[dict]) -> dict:
    tabelas = silver(
        "01-cadastros", "02-pedidos", centros_distribuicao=b.centros(), clientes=[b.cliente()], pedidos=linhas
    )
    return por_chave(tabelas["pedidos"], "pedido_id")


def _pedidos(silver, coluna: str, valores: list, saida: str | None = None) -> list:
    linhas = _variantes(b.pedido, coluna, valores, "pedido_id", "PED{:07d}")
    tabela = _tabela_pedidos(silver, linhas)
    return [tabela[linha["pedido_id"]][saida or coluna] for linha in linhas]


def test_fica_so_a_versao_mais_recente_do_pedido(silver):
    # como texto, 31/07 seria maior que 05/08: a ordem precisa ser a da data convertida
    antigo = b.pedido(status="EM TRANSITO", atualizado_em="31/07/2026 23:00")
    novo = b.pedido(status="ENTREGUE", atualizado_em="05/08/2026 08:00")
    tabela = _tabela_pedidos(silver, [antigo, novo, novo])
    assert tabela["PED1000001"].status == "entregue"


def test_datas_do_pedido_nos_quatro_formatos(silver):
    valores = ["2026-08-03 10:20:00", "03/08/2026 10:20", "2026-08-03T10:20:00", "03-08-2026 10:20:00"]
    assert _pedidos(silver, "data_pedido", valores) == ["2026-08-03 10:20:00"] * 4


def test_data_prometida_nos_dois_formatos(silver):
    assert _pedidos(silver, "data_prometida", ["2026-08-05", "05/08/2026"]) == [date(2026, 8, 5)] * 2


def test_status_no_vocabulario_do_projeto(silver):
    de_para = {
        "ENTREGUE": "entregue",
        "entregue ": "entregue",
        "CANCELADO PELO CLIENTE": "cancelado",
        "DEVOLVIDO AO CD": "devolvido",
        "EM TRANSITO": "em_transporte",
        "Em transporte": "em_transporte",
        "Separado": "separado",
        "Aguardando separação": "aguardando_separacao",
    }
    assert _pedidos(silver, "status", list(de_para)) == list(de_para.values())
    assert _pedidos(silver, "status", list(de_para), "status_como_veio") == list(de_para)


def test_transportadora_nas_nove_grafias(silver):
    de_para = {
        "propria": ["PROPRIA", "FROTA PROPRIA", "Frota Própria"],
        "transrapido": ["TRANSRAPIDO", "TransRápido", "TRANSRAPIDO LOG"],
        "viasul": ["VIA SUL", "Via Sul Express", "VIASUL"],
    }
    grafias = [g for lista in de_para.values() for g in lista]
    esperado = [nome for nome, lista in de_para.items() for _ in lista]
    assert _pedidos(silver, "transportadora", grafias) == esperado


def test_cd_de_origem_por_codigo_ou_nome(silver):
    valores = ["CD01", "cd-01", "Cajamar", "Gravataí"]
    assert _pedidos(silver, "cd_origem", valores, "cd_id") == ["CD01", "CD01", "CD01", "CD04"]


def test_cliente_sem_prefixo_e_cidade_do_cadastro(silver):
    assert _pedidos(silver, "cliente_id", ["CLI000123", "123"]) == ["CLI000123"] * 2
    assert _pedidos(silver, "cliente_id", ["123", "CLI000999"], "cidade_destino") == ["Campinas", "CAMPINAS"]


def test_valor_no_formato_brasileiro(silver):
    valores = ["1.234,56", "1234.56", "89,90"]
    assert _pedidos(silver, "valor_produtos", valores) == [Decimal("1234.56"), Decimal("1234.56"), Decimal("89.90")]


def test_cep_so_com_digitos(silver):
    assert _pedidos(silver, "cep_destino", ["13010-000", "13010000"]) == ["13010000"] * 2


def test_regiao_derivada_da_uf(silver):
    regioes = {
        "Sudeste": "SP RJ MG ES",
        "Sul": "PR SC RS",
        "Centro-Oeste": "GO DF MS MT",
        "Nordeste": "BA PE CE RN PB AL MA PI",
        "Norte": "PA AM RO",
    }
    ufs = [uf.lower() for lista in regioes.values() for uf in lista.split()]
    esperado = [regiao for regiao, lista in regioes.items() for _ in lista.split()]
    assert _pedidos(silver, "uf_destino", ufs, "regiao") == esperado
    assert _pedidos(silver, "uf_destino", ufs, "uf") == [uf.upper() for uf in ufs]


@pytest.mark.parametrize(
    ("coluna", "valor", "regra"),
    [
        ("status", "EXTRAVIADO", "status_conhecido"),
        ("transportadora", "Correios", "transportadora_conhecida"),
        ("cd_origem", "Manaus", "cd_conhecido"),
        ("data_pedido", "2026/08/03", "data_pedido_valida"),
        ("data_prometida", "ago/2026", "data_prometida_valida"),
        ("valor_produtos", "0", "valor_positivo"),
    ],
)
def test_valor_desconhecido_para_o_pipeline(silver, coluna, valor, regra):
    with pytest.raises(FalhaPipeline, match=regra):
        _tabela_pedidos(silver, [b.pedido(**{coluna: valor})])
