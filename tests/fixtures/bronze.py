"""Linhas de exemplo da bronze, com os mesmos tipos que o ``read_files`` entrega.

Cada função devolve uma linha válida; o teste altera só a coluna cuja sujeira quer provar.
"""

from __future__ import annotations

ESQUEMAS = {
    "centros_distribuicao": """
        _codigo string, nome string, gerente string,
        endereco struct<cidade: string, uf: string>,
        coordenadas struct<_lat: string, _lon: string>,
        operacao struct<horario_corte: string, capacidade_pedidos_dia: int, docas: int, funciona_domingo: string>,
        ufs_atendidas struct<uf: array<string>>, arquivo string""",
    "clientes": """
        cliente_id string, nome string, cpf string, email string, telefone string, endereco string,
        cidade string, uf string, cep string, latitude string, longitude string, data_cadastro string,
        segmento string, aceita_marketing string, arquivo string""",
    "motoristas": """
        id string, nome string, cpf string, vinculo string, cd_base string, ativo boolean,
        data_admissao string, data_desligamento string, cnh struct<categoria: string, validade: string>,
        veiculo_atual struct<placa: string, tipo: string>, arquivo string""",
    "veiculos": """
        placa string, tipo string, ano int, proprietario string, cd_base string,
        especificacao struct<capacidade_kg: int, capacidade_paradas: int, combustivel: string,
                             consumo_medio_km_l: double>,
        arquivo string""",
    "pedidos": """
        pedido_id string, cliente_id string, cd_origem string, data_pedido string, data_prometida string,
        status string, transportadora string, modalidade string, qtd_itens string, peso_kg string,
        valor_produtos string, valor_frete string, motivo_cancelamento string, cidade_destino string,
        uf_destino string, cep_destino string, atualizado_em string, arquivo string""",
    "tracking_eventos": """
        event_id string, order_id string, event_type string, ts string, route_id string, driver_id string,
        lat double, lon double, reason string, geo struct<lat: double, lon: double, accuracy_m: double>,
        failure_reason string, battery_pct int, arquivo string, arquivo_modificado_em timestamp""",
    "transrapido_ocorrencias": """
        NR_PEDIDO_CLIENTE string, COD_OCORRENCIA string, DESC_OCORRENCIA string, DT_OCORRENCIA string,
        arquivo string""",
    "viasul_ocorrencias": """
        order_ref string, status string, event_timestamp string, failure_reason string, arquivo string""",
    "rotas": """
        _id string, _data date, cd string, motorista string, veiculo struct<_placa: string>,
        saida_prevista string, km_planejado string,
        paradas struct<_total: string, parada: array<struct<_seq: string, _pedido: string>>>,
        arquivo string""",
    "lancamentos_financeiros": """
        id_lancamento string, data_competencia string, centro_custo string, rota_id string,
        fornecedor string, categoria string, descricao string, valor string, arquivo string""",
    "sac_tickets": """
        protocolo string, aberto_em string, canal string, status string,
        cliente struct<id: string, nome: string>, pedido_id string, mensagem string, origem string,
        arquivo string""",
}

CDS = {
    "CD01": "CD Cajamar",
    "CD02": "CD Contagem",
    "CD03": "CD Recife",
    "CD04": "CD Gravataí",
    "CD05": "CD Aparecida de Goiânia",
}


def centros() -> list[dict]:
    return [
        {
            "_codigo": codigo,
            "nome": nome,
            "endereco": {"cidade": nome.removeprefix("CD "), "uf": "SP"},
            "coordenadas": {"_lat": "-23.35", "_lon": "-46.87"},
        }
        for codigo, nome in CDS.items()
    ]


def cliente(**mudancas) -> dict:
    return {
        "cliente_id": "CLI000123",
        "nome": "Ana Souza",
        "cpf": "01234567890",
        "email": "ana@exemplo.com",
        "telefone": "11987654321",
        "cidade": "Campinas",
        "uf": "SP",
        "cep": "13010-000",
        "latitude": "-22.9",
        "longitude": "-47.06",
        "data_cadastro": "2025-08-10 00:00:00",
        "aceita_marketing": "Sim",
    } | mudancas


def motorista(**mudancas) -> dict:
    return {
        "id": "MOT-0007",
        "nome": "Bruno Lima",
        "cpf": "012.345.678-90",
        "vinculo": "CLT",
        "cd_base": "CD01",
        "ativo": True,
        "data_admissao": "15/03/2024",
        "cnh": {"categoria": "D", "validade": "2028-01-31"},
        "veiculo_atual": {"placa": "ABC-1234", "tipo": "van"},
    } | mudancas


def pedido(**mudancas) -> dict:
    return {
        "pedido_id": "PED1000001",
        "cliente_id": "CLI000123",
        "cd_origem": "CD01",
        "data_pedido": "2026-08-03 10:00:00",
        "data_prometida": "2026-08-05",
        "status": "ENTREGUE",
        "transportadora": "PROPRIA",
        "qtd_itens": "2",
        "peso_kg": "1.50",
        "valor_produtos": "100.00",
        "valor_frete": "10.00",
        "cidade_destino": "CAMPINAS",
        "uf_destino": "SP",
        "cep_destino": "13010-000",
        "atualizado_em": "2026-08-05 18:00:00",
    } | mudancas


def evento(**mudancas) -> dict:
    return {
        "event_id": "evt-1",
        "order_id": "PED1000001",
        "event_type": "ENTREGA_REALIZADA",
        "ts": "2026-08-05T15:00:00Z",
        "route_id": "R1",
        "driver_id": "MOT-0007",
        "lat": -22.9,
        "lon": -47.06,
    } | mudancas


def rota(**mudancas) -> dict:
    return {
        "_id": "R1",
        "cd": "CD01",
        "motorista": "MOT-0007",
        "veiculo": {"_placa": "ABC-1234"},
        "km_planejado": "87.50",
        "paradas": {"_total": "1", "parada": [{"_seq": "1", "_pedido": "PED1000001"}]},
    } | mudancas


def lancamento(**mudancas) -> dict:
    return {
        "id_lancamento": "L1",
        "data_competencia": "2026-08-01",
        "centro_custo": "CD01",
        "fornecedor": "Posto Sol",
        "categoria": "Combustível",
        "valor": "1234.56",
    } | mudancas


def ticket(**mudancas) -> dict:
    return {
        "protocolo": "S1",
        "aberto_em": "2026-08-06 09:30:00",
        "canal": "chat",
        "status": "aberto",
        "cliente": {"id": "CLI000123", "nome": "Ana Souza"},
        "pedido_id": "PED1000001",
        "mensagem": "cade meu pedido",
    } | mudancas
