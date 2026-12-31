"""Regras de limpeza de ``04-rotas.sql``, ``05-custos.sql`` e ``06-sac.sql``."""

from __future__ import annotations

from datetime import date
from decimal import Decimal

import pytest

pytest.importorskip("pyspark")

from fixtures import bronze as b
from fixtures.silver_local import FalhaPipeline, por_chave

pytestmark = pytest.mark.spark


# ------------------------------------------------------------------ rotas
def test_motorista_placa_e_km_da_rota(silver):
    linhas = [
        b.rota(_id="R1"),
        b.rota(_id="R2", motorista="7", km_planejado="87,50", veiculo={"_placa": "ABC1234"}),
        b.rota(_id="R3", motorista="mot_0007"),
    ]
    saida = por_chave(silver("04-rotas", rotas=linhas)["rotas"], "rota_id")
    assert {r.motorista_id for r in saida.values()} == {"MOT-0007"}
    assert {r.placa_normalizada for r in saida.values()} == {"ABC1234"}
    assert {r.km_planejado for r in saida.values()} == {Decimal("87.50")}
    assert saida["R3"].motorista_como_veio == "mot_0007"


def test_uma_linha_por_parada(silver):
    paradas = {"_total": "2", "parada": [{"_seq": "1", "_pedido": "PED1"}, {"_seq": "2", "_pedido": "PED2"}]}
    saida = por_chave(silver("04-rotas", rotas=[b.rota(paradas=paradas)])["rota_paradas"], "seq")
    assert {seq: (p.rota_id, p.pedido_id) for seq, p in saida.items()} == {1: ("R1", "PED1"), 2: ("R1", "PED2")}


def test_km_zerado_para_o_pipeline(silver):
    with pytest.raises(FalhaPipeline, match="km_positivo"):
        silver("04-rotas", rotas=[b.rota(km_planejado="0")])


# ------------------------------------------------------------------ custos
def _custos(silver, linhas: list[dict]) -> dict:
    tabelas = silver("01-cadastros", "05-custos", centros_distribuicao=b.centros(), lancamentos_financeiros=linhas)
    return por_chave(tabelas["lancamentos_custo"], "id_lancamento")


def test_linha_de_total_do_mes_e_descartada(silver):
    vazio = dict.fromkeys(b.lancamento())
    linhas = [b.lancamento(), vazio | {"descricao": "TOTAL 08/2026"}, vazio | {"id_lancamento": ""}]
    assert list(_custos(silver, linhas)) == ["L1"]


def test_valor_data_e_centro_de_custo(silver):
    linhas = [
        b.lancamento(),
        b.lancamento(id_lancamento="L2", valor="R$ 1.234,56", data_competencia="01/08/2026", centro_custo="CD Cajamar"),
    ]
    for linha in _custos(silver, linhas).values():
        assert (linha.valor, linha.data_competencia, linha.cd_id) == (Decimal("1234.56"), date(2026, 8, 1), "CD01")


def test_categoria_nas_dezesseis_grafias(silver):
    de_para = {
        "combustivel": ["Combustível", "COMBUSTIVEL", "combustivel"],
        "pedagio": ["Pedágio", "PEDAGIO"],
        "frete_agregado": ["Frete Agregado", "FRETE AGREGADO", "Pagamento Agregado"],
        "folha_motoristas": ["Folha Motoristas", "FOLHA - MOTORISTAS"],
        "manutencao_frota": ["Manutenção Frota", "MANUTENCAO"],
        "frete_transportadora": ["Frete Transportadora", "FRETE TERCEIROS"],
        "aluguel_cd": ["Aluguel CD", "ALUGUEL"],
    }
    esperado = {grafia: nome for nome, lista in de_para.items() for grafia in lista}
    assert len(esperado) == 16
    saida = _custos(silver, [b.lancamento(id_lancamento=g, categoria=g) for g in esperado])
    assert {g: linha.categoria for g, linha in saida.items()} == esperado
    assert {g for g, linha in saida.items() if not linha.custo_de_entrega} == {"Aluguel CD", "ALUGUEL"}


def test_frete_de_terceiros_vai_para_a_parceira(silver):
    linhas = [
        b.lancamento(id_lancamento="T", categoria="FRETE TERCEIROS", fornecedor="TransRápido Log"),
        b.lancamento(id_lancamento="V", categoria="Frete Transportadora", fornecedor="Via Sul Express"),
        b.lancamento(id_lancamento="P"),
    ]
    saida = _custos(silver, linhas)
    assert {k: linha.transportadora for k, linha in saida.items()} == {"T": "transrapido", "V": "viasul", "P": None}


def test_categoria_desconhecida_para_o_pipeline(silver):
    with pytest.raises(FalhaPipeline, match="categoria_conhecida"):
        _custos(silver, [b.lancamento(categoria="Brindes")])


# ------------------------------------------------------------------ SAC
def test_pedido_do_ticket_vem_da_coluna_ou_do_texto(silver):
    casos = {
        "coluna": ("PED1000001", "o pedido 1023456 nao chegou", "PED1000001", False),
        "numero": (None, "cade o pedido 1023456", "PED1023456", True),
        "prefixo": ("", "PED1023456 atrasado", "PED1023456", True),
        # sem pedido algum: a expectativa cita_o_pedido só registra, não para o pipeline
        "nenhum": (None, "quero falar com atendente", None, False),
    }
    linhas = [b.ticket(protocolo=k, pedido_id=v[0], mensagem=v[1]) for k, v in casos.items()]
    saida = por_chave(silver("06-sac", sac_tickets=linhas)["sac_tickets"], "protocolo")
    for protocolo, (_, mensagem, pedido_id, do_texto) in casos.items():
        linha = saida[protocolo]
        assert (linha.pedido_id, linha.pedido_veio_do_texto, linha.mensagem) == (pedido_id, do_texto, mensagem)
    assert saida["coluna"].aberto_em == "2026-08-06 09:30:00"


def test_canal_desconhecido_para_o_pipeline(silver):
    with pytest.raises(FalhaPipeline, match="canal_conhecido"):
        silver("06-sac", sac_tickets=[b.ticket(canal="fax")])
