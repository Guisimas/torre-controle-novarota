"""Regras de limpeza e de negócio de ``03-entregas.sql``: três fontes, SLA e baixa suspeita."""

from __future__ import annotations

import pytest

pytest.importorskip("pyspark")

from fixtures import bronze as b
from fixtures.silver_local import FalhaPipeline, por_chave

pytestmark = pytest.mark.spark


def _rodar(silver, pedidos=None, **eventos) -> dict:
    return silver(
        "01-cadastros",
        "02-pedidos",
        "03-entregas",
        centros_distribuicao=b.centros(),
        clientes=[b.cliente()],
        pedidos=pedidos or [b.pedido()],
        **eventos,
    )


def _entregas(silver, casos: list[dict]) -> list:
    """Um pedido por caso, cada um com um único evento de tracking."""
    pedidos = [b.pedido(pedido_id=f"PED{i:07d}") for i in range(len(casos))]
    eventos = [
        b.evento(event_id=str(i), order_id=p["pedido_id"], **caso)
        for i, (p, caso) in enumerate(zip(pedidos, casos, strict=True))
    ]
    saida = por_chave(_rodar(silver, pedidos, tracking_eventos=eventos)["entregas"], "pedido_id")
    return [saida[p["pedido_id"]] for p in pedidos]


# ------------------------------------------------------------------ tracking
def test_tracking_descarta_evento_reenviado(silver):
    eventos = [
        b.evento(arquivo_modificado_em="2026-08-05 00:00:00"),
        b.evento(arquivo_modificado_em="2026-08-06 00:00:00"),
        b.evento(event_id="evt-0", event_type="SAIU_PARA_ENTREGA", ts="2026-08-05T11:00:00Z"),
    ]
    assert _rodar(silver, tracking_eventos=eventos)["eventos_entrega"].count() == 2


def test_tracking_em_utc_ou_epoch_vira_horario_de_brasilia(silver):
    eventos = [
        b.evento(event_id="iso", event_type="SAIU_PARA_ENTREGA", ts="2026-08-05T15:00:00Z"),
        b.evento(event_id="epoch", ts="1785942000000"),
    ]
    saida = por_chave(_rodar(silver, tracking_eventos=eventos)["eventos_entrega"], "tipo_evento")
    assert saida["saiu_para_entrega"].ocorrido_em == "2026-08-05 12:00:00"
    assert saida["entregue"].ocorrido_em == "2026-08-05 12:00:00"


def test_tracking_concilia_as_duas_versoes_do_schema(silver):
    v1 = b.evento(event_id="v1", event_type="TENTATIVA_SEM_SUCESSO", reason="cliente_ausente", lat=-1.0, lon=-2.0)
    v2 = b.evento(
        event_id="v2",
        event_type="DEVOLVIDO_AO_CD",
        ts="2026-10-02T15:00:00Z",
        failure_reason="AREA_DE_RISCO",
        lat=None,
        lon=None,
        geo={"lat": -3.0, "lon": -4.0, "accuracy_m": 5.0},
    )
    saida = por_chave(_rodar(silver, tracking_eventos=[v1, v2])["eventos_entrega"], "tipo_evento")
    antes, depois = saida["tentativa_sem_sucesso"], saida["devolvido"]
    assert (antes.lat, antes.lon, antes.motivo_falha) == (-1.0, -2.0, "CLIENTE_AUSENTE")
    assert (depois.lat, depois.lon, depois.motivo_falha) == (-3.0, -4.0, "AREA_DE_RISCO")


def test_vocabulario_do_tracking(silver):
    de_para = {
        "PEDIDO_SEPARADO": "separado",
        "PEDIDO_EXPEDIDO": "expedido",
        "COLETADO_TRANSPORTADORA": "coletado",
        "SAIU_PARA_ENTREGA": "saiu_para_entrega",
        "ENTREGA_REALIZADA": "entregue",
        "TENTATIVA_SEM_SUCESSO": "tentativa_sem_sucesso",
        "DEVOLVIDO_AO_CD": "devolvido",
    }
    eventos = [b.evento(event_id=tipo, event_type=tipo) for tipo in de_para]
    saida = por_chave(_rodar(silver, tracking_eventos=eventos)["eventos_entrega"], "evento_como_veio")
    assert {tipo: linha.tipo_evento for tipo, linha in saida.items()} == de_para


# ------------------------------------------------------------------ parceiras
def test_transrapido_pedido_data_codigo_e_motivo(silver):
    esperado = {
        "01": ("recebido_na_base", None),
        "02": ("em_transferencia", None),
        "03": ("saiu_para_entrega", None),
        "04": ("entregue", None),
        "05": ("tentativa_sem_sucesso", "CLIENTE_AUSENTE"),
        "06": ("tentativa_sem_sucesso", "ENDERECO_NAO_LOCALIZADO"),
        "07": ("tentativa_sem_sucesso", "AREA_DE_RISCO"),
        "08": ("tentativa_sem_sucesso", "RECUSADO_PELO_CLIENTE"),
        "09": ("devolvido", None),
    }
    ocorrencias = [
        {"NR_PEDIDO_CLIENTE": "0001000001", "COD_OCORRENCIA": cod, "DT_OCORRENCIA": "05/08/2026 14:30"}
        for cod in esperado
    ]
    saida = por_chave(_rodar(silver, transrapido_ocorrencias=ocorrencias)["eventos_entrega"], "evento_como_veio")
    assert {cod: (linha.tipo_evento, linha.motivo_falha) for cod, linha in saida.items()} == esperado
    assert {linha.pedido_id for linha in saida.values()} == {"PED1000001"}
    assert {linha.ocorrido_em for linha in saida.values()} == {"2026-08-05 14:30:00"}


def test_viasul_pedido_data_status_e_motivo(silver):
    de_para = {
        "PICKED_UP": "recebido_na_base",
        "IN_TRANSIT": "em_transferencia",
        "OUT_FOR_DELIVERY": "saiu_para_entrega",
        "DELIVERED": "entregue",
        "FAILED_ATTEMPT": "tentativa_sem_sucesso",
        "RETURNED": "devolvido",
    }
    ocorrencias = [
        {
            "order_ref": "PED-1000001",
            "status": status,
            "event_timestamp": "2026-08-05T14:30:00-03:00",
            "failure_reason": "cliente_ausente" if status == "FAILED_ATTEMPT" else None,
        }
        for status in de_para
    ]
    saida = por_chave(_rodar(silver, viasul_ocorrencias=ocorrencias)["eventos_entrega"], "evento_como_veio")
    assert {status: linha.tipo_evento for status, linha in saida.items()} == de_para
    assert saida["FAILED_ATTEMPT"].motivo_falha == "CLIENTE_AUSENTE"
    assert {linha.pedido_id for linha in saida.values()} == {"PED1000001"}
    assert {linha.ocorrido_em for linha in saida.values()} == {"2026-08-05 14:30:00"}


# ------------------------------------------------------------------ SLA do cliente
def test_sla_compara_o_dia_local_com_a_data_prometida(silver):
    casos = {
        "2026-08-04T15:00:00Z": (True, 0),
        # 23h30 do dia prometido em Brasília já é o dia seguinte em UTC
        "2026-08-06T02:30:00Z": (True, 0),
        "2026-08-06T03:30:00Z": (False, 1),
        "2026-08-08T15:00:00Z": (False, 3),
    }
    entregas = _entregas(silver, [{"ts": ts} for ts in casos])
    assert [(e.no_prazo, e.dias_de_atraso) for e in entregas] == list(casos.values())


def test_so_entregue_entra_no_sla(silver):
    entregas = _entregas(silver, [{"event_type": "DEVOLVIDO_AO_CD"}, {"event_type": "SAIU_PARA_ENTREGA"}])
    assert [e.status_entrega for e in entregas] == ["devolvido", "em_transito"]
    assert {(e.no_prazo, e.dias_de_atraso) for e in entregas} == {(None, None)}


# ------------------------------------------------------------------ baixa suspeita
def test_baixa_suspeita_acima_de_um_quilometro(silver):
    # 0,005 grau de latitude são 556 m; 0,01 grau, 1.112 m
    entregas = _entregas(silver, [{"lat": lat} for lat in (-22.9, -22.905, -22.91, None)])
    assert [e.distancia_baixa_km for e in entregas] == [0.0, 0.556, 1.112, None]
    assert [e.baixa_suspeita for e in entregas] == [False, False, True, False]


# ------------------------------------------------------------------ expectativas
@pytest.mark.parametrize(
    ("mudanca", "regra"),
    [
        ({"event_type": "PEDIDO_PERDIDO"}, "evento_conhecido"),
        ({"order_id": "1000001"}, "pedido_padronizado"),
        ({"order_id": "PED9999999"}, "achou_o_pedido"),
    ],
)
def test_evento_invalido_para_o_pipeline(silver, mudanca, regra):
    with pytest.raises(FalhaPipeline, match=regra):
        _rodar(silver, tracking_eventos=[b.evento(**mudanca)])
