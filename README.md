# 🚚 Torre de Controle Logística · NovaRota

![CI](https://github.com/Guisimas/torre-controle-novarota/actions/workflows/ci.yml/badge.svg)

**Dados de 10 sistemas de um marketplace, do arquivo bruto no data lake ao SLA confiável, ao custo por entrega e à baixa falsa, num job só.**

> **Stack:** Databricks Free Edition (serverless) · Unity Catalog · Lakeflow Spark Declarative
> Pipelines (SQL) · Metric Views · AI Functions (`ai_classify`, `ai_extract`, `ai_parse_document`) ·
> MLflow + scikit-learn · Genie · AI/BI Dashboards · Databricks Apps (AppKit, React) · Asset Bundles

>**Fonte:** bucket `DataLakeNovaRota` (Storage S3 do Supabase) com as exportações dos sistemas da
> NovaRota Marketplace, uma empresa fictícia. Os dados vão de 01/08 a 31/10/2026, com extração em
> 01/11/2026

---

## 🧭 O problema

A NovaRota é um marketplace com 5 centros de distribuição. As entregas são feitas por **frota
própria** (motoristas CLT e agregados) e por duas **transportadoras parceiras**: a TransRápido, no
Nordeste e no Norte, e a Via Sul, no Sul, no Sudeste e no Centro-Oeste. O diretor de operações
precisa saber *quais regiões, CDs, transportadoras e motoristas estão estourando o SLA, quanto isso
custa e onde agir primeiro*. Os dados existem, mas **não estão prontos para análise**:

- vêm de **10 sistemas diferentes** (ERP, CRM, SAC, FleetOne, WMS, RoteiriZ, tracking do app do
  motorista, duas transportadoras e o financeiro), cada um com o seu formato: CSV, JSON, XML,
  Excel e PDF;
- trazem **sujeira em toda parte**: pedidos duplicados, datas em 4 formatos, status escrito de 17
  jeitos, transportadora de 9, CPF em notação científica, valor no formato brasileiro, horário em
  UTC e em epoch;
- o **schema do tracking muda no meio do período** (01/10), e as parceiras mandam ocorrências com
  códigos e vocabulários próprios;
- o **custo de entrega vem misturado** com o aluguel dos galpões, e a folha não tem rota;
- o **SLA parece bom em alguns motoristas porque eles dão baixa sem entregar**: o GPS da baixa fica
  longe do endereço do cliente;
- as **regras de multa das parceiras** estão em contratos em PDF, e as reclamações do SAC estão em
  texto livre.

Este projeto resolve isso com um pipeline **medalhão em SQL**, IA aplicada ao que não é tabela, um
modelo de risco de atraso e três formas de consumo (dashboard, app e agente Genie), e responde a
quatro perguntas:

| # | Pergunta | Onde responde |
| --- | --- | --- |
| 1 | Quais unidades estão estourando o SLA agora, e desde quando? | `fato_unidade_semana` + `unidade_situacao_atual` |
| 2 | Por que o CD01 está atrasando? | `mv_entregas` + `motorista_semana` + `sac_classificado` |
| 3 | Quanto custa entregar em cada unidade, e as parceiras cumprem o contrato? | `fato_custo_mes` + `multa_parceira_mes` |
| 4 | Tem motorista dando baixa sem entregar? | `motorista_semana` (`sla_sob_suspeita`) + `sac_classificado` |

---

## 📖 Glossário de bolso

| Termo | O que é |
| --- | --- |
| **CD** | Centro de distribuição. São cinco: CD01 (Cajamar) a CD05 (Aparecida de Goiânia) |
| **Unidade de entrega** | A unidade de análise: CD01 a CD05 representam a frota própria de cada CD; `transrapido` e `viasul`, as parceiras inteiras |
| **SLA do cliente** | Entrega até a data prometida no ERP. É o SLA do farol |
| **SLA contratual** | Prazo por UF contado da coleta, previsto no contrato da parceira (metas de 92% e 95%) |
| **Farol** | % no prazo abaixo de 95% é **atenção**; abaixo de 90%, **crítico** |
| **Baixa suspeita** | GPS do evento "entregue" a mais de 1 km do endereço do cliente |
| **SLA sob suspeita** | Motorista ou unidade com SLA bom, mas com baixas suspeitas: parte das entregas "no prazo" pode não ter acontecido |
| **Medalhão** | Camadas Bronze (como veio), Silver (limpo e tipado) e Gold (modelo de análise) |
| **Metric view** | View do Unity Catalog que guarda a fórmula de cada KPI num lugar só |
| **Genie** | Agente que responde perguntas em português escrevendo SQL sobre as tabelas da Gold |
| **Score de atraso** | Probabilidade, dada pelo modelo, de um pedido em trânsito ser entregue depois da data prometida |

---

## 💼 Vantagens

| Sem a torre | Com a torre | Ganho |
| --- | --- | --- |
| Cada sistema num formato, juntado na mão | Um job baixa os 10 sistemas e carrega 13 tabelas na Bronze | Zero trabalho manual |
| Status, datas e códigos escritos de vários jeitos | Silver com um vocabulário único de eventos para tracking, TransRápido e Via Sul | Uma consulta cobre as três fontes |
| SLA calculado de formas diferentes em cada relatório | Metric views com SUM/SUM, usadas pelo dashboard, pelo app e pelo Genie | Um número só para cada KPI |
| Baixa falsa infla o SLA sem ninguém ver | GPS da baixa × endereço do cliente, com a flag SLA sob suspeita | A fraude aparece no farol |
| Multa da parceira lida no PDF, na mão | `ai_parse_document` + `ai_extract` leem o contrato e calculam a multa por mês | R$ 13,3 mil de multa e R$ 5,1 mil de desconto no período, mês a mês |
| Reclamação do SAC em texto livre | Classificação por regra, IA e palavra-chave, sem refazer o que já foi lido | O SAC vira categoria |
| Atraso descoberto depois que aconteceu | Modelo de risco nos pedidos em trânsito, registrado no Unity Catalog | Dá para agir antes |
| Cada pergunta nova do diretor vira um pedido para o analista, que monta a consulta e devolve dias depois | O diretor pergunta em português, na tela Perguntar do app ou no Genie, e recebe o número com o SQL que o gerou | Resposta na hora, sem fila, com a mesma fórmula do dashboard |

---

## 🏗️ Arquitetura

![Arquitetura da Torre de Controle NovaRota: fontes de dados → data lake → Bronze → Silver → Gold → dashboard, app e Genie, orquestrado pelo Lakeflow Jobs](docs/imagens/pipeline-dataflow.png)

O pipeline da imagem é lido da esquerda para a direita, em seis etapas, todas orquestradas pelo
**Lakeflow Jobs**:

1. **Fontes de dados.** Dez sistemas da NovaRota, agrupados em cinco famílias, exportam os seus
   arquivos, cada um no seu formato: **Gestão** (ERP em CSV, CRM em Excel e Finanças em CSV),
   **Logística** (FleetOne em JSON, WMS e RoteiriZ em XML), **Rastreamento** (tracking do app do
   motorista em JSON, uma pasta por dia), **Transportadoras** (TransRápido e Via Sul em CSV) e
   **SAC e documentos** (tickets em JSON, contratos e comprovantes em PDF).
2. **Camada de ingestão · Bucket S3.** Todos os arquivos chegam ao bucket S3
   `DataLakeNovaRota` (Storage do Supabase). O notebook `IngestaoNovaRota` (boto3) lista o bucket e
   baixa cada arquivo para o Volume `lakehouse_novarota.bronze.raw`, no mesmo caminho. As 4 chaves do
   S3 chegam como parâmetros do job.
3. **Bronze · Raw + Conferência.** O mesmo notebook carrega as **13 tabelas** da Bronze com
   `read_files`, tudo como texto e do jeito que veio. Em seguida, a **Conferência**
   (`src/conferencia/`) compara a contagem de cada tabela com a geração dos dados e para o job se
   algo faltar.
4. **Silver · Cleaned + Testes.** O pipeline `novarota_medalhao` limpa, tipa e padroniza a Bronze
   em **11 materialized views** com `EXPECT`. Os **Testes** (`src/testes/`) rodam 11 verificações de
   qualidade da Silver e da Gold.
5. **Gold · Enriched + Score de atraso.** O mesmo pipeline monta os **fatos** por unidade, custo e
   motorista. Ao lado, a **IA** classifica o SAC e lê os contratos em PDF (`src/ia/`), e as
   **métricas** governadas viram três metric views (`src/metricas/`). A partir da Silver, o **Score de
   atraso** (`src/ml/ScoreAtraso.ipynb`) treina um modelo, registra no Unity Catalog como
   `gold.modelo_atraso_pedido` e pontua os pedidos em trânsito.
6. **Consumo.** A Gold é lida pelas mesmas metric views em três saídas: o **Dashboard** AI/BI
   (Lakeview), o **App Torre** (Databricks App) e o **Genie**, que responde em
   linguagem natural e também aparece dentro do app, na tela Perguntar.

**Lakeflow Jobs · orquestração.** O job `novarota_torre` dispara as etapas 2 a 5, uma execução por vez:

```
ingestao_data_lake → conferencia_bronze → medalhao ─┬→ testes_de_qualidade ─┐
                                                    ├→ sac_com_ia ──────────┤
                                                    ├→ contratos_com_ia ────┼→ metricas_governadas
                                                    └→ score_atraso ────────┘
```

O job, o pipeline, o dashboard e o Genie são publicados pelo Asset Bundle `novarota`
(`databricks.yml` + `resources/`).

![Job novarota_torre com as 8 tarefas concluídas, na tela Runs do Lakeflow Jobs](docs/imagens/novarota_torre.png)

![Grafo do pipeline novarota_medalhao](docs/imagens/novarota_medalhao.svg)

### Silver

| Tabela | Linhas | O que resolve |
| --- | --- | --- |
| `eventos_entrega` | 323.731 | Tracking, TransRápido e Via Sul num vocabulário único de eventos, com a mudança de schema de 01/10 e os reenvios do tracking |
| `pedidos` | 71.757 | 1.148 linhas duplicadas, 4 formatos de data, 17 grafias de status, 9 de transportadora, valor no formato brasileiro |
| `entregas` | 68.975 | Uma linha por pedido entregue, devolvido ou em trânsito, com SLA do cliente, dias de atraso e baixa suspeita |
| `rota_paradas` | 44.521 | O array de paradas das rotas, uma linha por pedido |
| `clientes` | 15.000 | Linhas vazias do Excel, duplicados, CPF em notação científica, telefone e nome padronizados |
| `sac_tickets` | 3.911 | Pedido extraído do texto quando o campo vem vazio |
| `lancamentos_custo` | 2.392 | 16 grafias de categoria, `R$ 1.234,56`, CD por código ou nome, flag `custo_de_entrega` |
| `rotas` | 1.949 | Motorista em 3 formatos, placa Mercosul e antiga, km com vírgula decimal |
| `veiculos` / `motoristas` / `centros_distribuicao` | 37 / 33 / 5 | Estruturas achatadas e agregados temporários do pico |

### Gold

| Tabela | Grão | Quem constrói | Observações |
| --- | --- | --- | --- |
| `fato_unidade_semana` | unidade × semana | pipeline | 98 linhas (7 × 14 semanas): entregas, SLA, insucessos, baixas suspeitas e farol |
| `fato_custo_mes` | unidade × mês de competência | pipeline | 28 linhas: custo por categoria, sem aluguel; a fatura da última semana de outubro cai em novembro |
| `unidade_situacao_atual` | unidade | pipeline | A fotografia de HOJE: SLA do período e das últimas 4 semanas, tendência, custo e situação |
| `motorista_semana` | motorista × semana com rota | pipeline | Paradas, capacidade, ocupação, SLA, baixas suspeitas, SAC e `sla_sob_suspeita` |
| `sac_classificado` | chamado | `sac_com_ia` | Categoria por regra, IA ou palavra-chave; a tabela acumula e a IA não é refeita |
| `contrato_parceira` / `contrato_preco_uf` | contrato / UF | `contratos_com_ia` | Regras de SLA e multa e a tabela do Anexo I, lidas do PDF pela IA |
| `multa_parceira_mes` | parceira × mês | `contratos_com_ia` | SLA contratual × meta, multa por atraso, desconto por SLA e fatura líquida |
| `score_atraso_pedido` | pedido em trânsito × dia | `score_atraso` | Probabilidade de atraso, faixa de risco e principais fatores |
| `mv_entregas` / `mv_custos` / `mv_unidades` | metric views | `metricas_governadas` | As fórmulas dos KPIs, com sinônimos em português para o Genie |

---

## 📁 Estrutura

```
src/
  ingestao/     notebook IngestaoNovaRota: data lake (S3) → Volume → 13 tabelas da Bronze
  conferencia/  contagem das 13 tabelas da Bronze
  silver/       6 arquivos SQL do pipeline: cadastros, pedidos, entregas, rotas, custos, SAC
  gold/         3 arquivos SQL do pipeline: fato semanal, fato de custo, situação e motoristas
  testes/       11 testes de qualidade da Silver e da Gold
  ia/           classificação do SAC e leitura dos contratos em PDF (AI Functions)
  ml/           notebook ScoreAtraso: treino, registro no Unity Catalog e score
  metricas/     as 3 metric views
resources/      job, pipeline, dashboard e Genie (Asset Bundle)
scripts/        gerar_dashboard.py, gerar_genie.py, run_sql.py e genie.py
tests/          pytest: contrato dos SQL e regras de limpeza da Silver no Spark local
benchmarks/     20 perguntas do Genie com a resposta esperada e o SQL de referência
torre-novarota/ app Databricks (AppKit + React): Unidades em risco, Simulador e Perguntar
```

O dashboard e o Genie são **escritos como código**: `scripts/gerar_dashboard.py` gera
`resources/dashboard-torre.lvdash.json` e `scripts/gerar_genie.py` gera
`resources/torre.geniespace.json`. Os dois JSON nunca são editados à mão.

---

## 🚀 Como executar

### Pré-requisitos

- [Databricks CLI](https://docs.databricks.com/dev-tools/cli/install.html) e um workspace do Free
  Edition, com o catálogo `lakehouse_novarota`, os schemas `bronze`, `silver` e `gold` e o Volume
  `bronze.raw`;
- as 4 chaves do data lake (`S3_ENDPOINT`, `AWS_DEFAULT_REGION`, `AWS_ACCESS_KEY_ID`,
  `AWS_SECRET_ACCESS_KEY`), guardadas fora do Git em `.databricks/bundle/dev/variable-overrides.json`;
- Python 3.12, para os scripts, e Node.js 22+, para o app.

### Passo a passo

1. **Autentique no workspace**
   ```bash
   databricks auth login --host <url-do-workspace> --profile DEFAULT
   ```
2. **Valide e publique o bundle**
   ```bash
   databricks bundle validate --profile DEFAULT
   databricks bundle deploy --profile DEFAULT
   ```
3. **Rode o job completo** (depois ele roda sozinho toda segunda)
   ```bash
   databricks bundle run novarota_torre --profile DEFAULT
   ```
   Para rodar só uma parte, por exemplo depois de mudar a Gold:
   ```bash
   databricks bundle run novarota_torre --only medalhao,testes_de_qualidade,metricas_governadas --profile DEFAULT
   ```
4. **Gere de novo o dashboard e o Genie**, quando mudar uma consulta ou instrução
   ```bash
   python scripts/gerar_dashboard.py
   python scripts/gerar_genie.py
   databricks bundle deploy --profile DEFAULT
   ```
5. **Publique o app**
   ```bash
   cd torre-novarota
   npm install
   npm run typecheck && npm run lint
   databricks bundle deploy --profile DEFAULT
   databricks apps deploy torre-novarota --source-code-path <pasta files do bundle do app> --profile DEFAULT
   ```

> **Sobre o compute do Free Edition:** o serverless é limitado. Nunca dispare um run com outro ainda
> ativo (o erro é `RESOURCE_EXHAUSTED`). Se o pipeline falhar, leia o **primeiro** erro do evento.

> **No Windows:** rode o `scripts/genie.py` com `PYTHONUTF8=1`, para o título "NovaRota · Diretoria"
> não se perder na leitura da saída da CLI.

---

## ✅ Testes

| O que | Comando | Esperado |
| --- | --- | --- |
| Contagem da Bronze | tarefa `conferencia_bronze` | 13 tabelas com as linhas da geração |
| Expectativas do pipeline | `EXPECT ... ON VIOLATION FAIL UPDATE` nas materialized views | nenhuma violação |
| Qualidade da Silver e da Gold | tarefa `testes_de_qualidade` | 11 de 11 passando |
| Leitura do contrato (IA) | tarefa `contratos_com_ia` | 19 UFs no Anexo I e multa igual ao gabarito (tolerância de R$ 1) |
| Score de atraso | tarefa `score_atraso` | AUC do teste ≥ 0,65, 1.331 pedidos pontuados, os 50 vencidos em alto |
| Metric views | `python scripts/run_sql.py <consulta MEASURE()>` | 91,76% geral, CD01 86,55% e R$ 11,11, 7 unidades |
| Genie | `python scripts/genie.py benchmark "NovaRota · Diretoria" benchmarks/genie-benchmark-diretoria.json` | pelo menos 16/20 |
| App | `npm run typecheck && npm run lint` (em `torre-novarota/`) | sem erros |
| Contrato dos SQL e do job (sem Spark) | `uv run pytest -m "not spark"` | 31 passando |
| Regras de limpeza da Silver (Spark local) | `uv run pytest -m spark` | 47 passando: os mesmos SQL do pipeline, pelo executor `tests/fixtures/silver_local.py` |

O CI (`.github/workflows/ci.yml`) roda ruff e pytest a cada PR e a cada push na `main`, sem acessar
o Databricks. Para rodar localmente: `uv sync --extra spark` e Java 17; no Windows, o Spark também
precisa do `winutils.exe` (`HADOOP_HOME`).

---

## 🤖 IA e modelo

| Tarefa | Como funciona |
| --- | --- |
| **SAC** (`src/ia/sac_classificado.sql`) | Três métodos: **regra** (o GPS já provou a baixa suspeita e o cliente diz que não recebeu), **IA** (`ai_classify` + `ai_extract` só nos últimos 15 dias, pela cota do Free Edition) e **palavra-chave** para o resto. O MERGE só insere chamados novos, então a IA nunca é refeita |
| **Contratos** (`src/ia/contratos.sql`) | `ai_parse_document` lê os PDFs, `ai_extract` tira as regras de multa e a tabela do Anexo I vira preço e prazo por UF. A leitura é conferida contra valores conhecidos antes de calcular a multa |
| **Score de atraso** (`src/ml/ScoreAtraso.ipynb`) | Gradient boosting (scikit-learn) com o que se sabe na saída do CD: unidade, UF, prazo prometido, dia e hora do pedido, tempos de separação e saída e volume da unidade no dia. Validação temporal (treino até 14/10, teste depois), registro no Unity Catalog como `gold.modelo_atraso_pedido` com o alias `campeao` e principais fatores por pedido. Faixas: alto ≥ 0,25, médio ≥ 0,10 |

![Modelo modelo_atraso_pedido no Unity Catalog, com as versões e o alias campeao na versão 6](docs/imagens/modelo_modelo.png)

![Run do experimento novarota_score_atraso no MLflow, com as métricas e os parâmetros do modelo](docs/imagens/experimento_novarota.png)

---

## 📊 Dashboard, app e Genie

**Dashboard** "NovaRota · Torre de Controle" (`resources/dashboard-torre.lvdash.json`), publicado
pelo bundle:

| Página | O que mostra |
| --- | --- |
| **Operação** | Entregas, % no prazo do período e das últimas 4 semanas, custo por entrega, unidades críticas e em atenção, baixas suspeitas, SLA semanal por unidade, SLA × custo e entregas atrasadas em aberto |
| **Motoristas** | Top 15 motoristas por baixas suspeitas e tickets do SAC, chamados por categoria e unidade, desempenho por motorista com a coluna SLA sob suspeita |
| **Parceiras e custo** | Fatura bruta, multa por atraso, desconto de SLA e fatura líquida; SLA contratual por mês; custo por categoria e unidade |

🎬 **Dashboard, página Operação**

https://github.com/user-attachments/assets/3c56162f-5534-4464-88d8-6023ebf92643

🎬 **Dashboard, página Motoristas**

https://github.com/user-attachments/assets/54780db8-27da-40ef-bbc6-753819dd71ab

🎬 **Dashboard, página Parceiras e custo**

https://github.com/user-attachments/assets/5557d690-6449-427e-a05c-b3b875d9d17b

**App** `torre-novarota` (Databricks Apps, AppKit + React):

| Tela | O que mostra |
| --- | --- |
| **Unidades em risco** | KPIs do período, entregas atrasadas em aberto, pedidos com alto risco de atrasar (só os ainda no prazo, pelo score) e as 7 unidades da pior para a melhor, com o selo SLA sob suspeita |
| **Simulador de realocação** | Leva um motorista de frota própria com a rota ociosa (abaixo de 60% de ocupação nas últimas 4 semanas) para um CD em atenção ou crítico e mostra o resultado do primeiro mês |
| **Perguntar** | Chat com o agente Genie, com as 4 perguntas do diretor como sugestões clicáveis |

🎬 **App, tela Unidades em risco**

https://github.com/user-attachments/assets/9299ab0c-7dd4-44e3-86e1-4159e73ea2be

![Tela Simulador de realocação do app, levando o MOT-0025 do CD03 para o CD01](docs/imagens/torre_realocacao.png)

🎬 **App, tela Perguntar, com uma resposta do Genie**

https://github.com/user-attachments/assets/7f772b6e-ee5c-4252-b77f-c706ba18f8cf

**Genie** "NovaRota · Diretoria" (`resources/genie.genie_space.yml`): 9 tabelas, 3 metric views,
instruções de negócio (HOJE, regra do farol, SUM/SUM, SLA do cliente × contratual, SLA sob
suspeita, Black Friday) e um exemplo de SQL para cada pergunta do diretor.

🎬 **Genie respondendo "O que vai dar errado no próximo mês, e o que eu faço agora?"**

https://github.com/user-attachments/assets/7bc049c4-5b64-4b19-be00-477e43f5b9b7

---

## 📏 Métricas

Números **medidos pelo pipeline**, conferidos com o gabarito.

**SLA do cliente:**

| Métrica | Valor |
| --- | --- |
| Entregas no período | 67.049 |
| % no prazo geral | 91,76% |
| Frota própria / TransRápido / Via Sul | 90,72% / 85,39% / 97,39% |
| Pior região | Norte, 77,27% |
| Por mês | agosto 95,59%, setembro 95,92%, outubro 85,55% (pico do Dia das Crianças) |
| Pedidos cancelados | 2.719 (3,79%) |
| Motoristas com baixa suspeita | MOT-0003 (CD01) e MOT-0030 (CD05) |

**Por unidade, no período:**

| Unidade | Entregas | % no prazo | Custo por entrega |
| --- | --- | --- | --- |
| CD01 | 26.620 | 86,55% | R$ 11,11 |
| CD02 | 4.370 | 98,42% | R$ 19,42 |
| CD03 | 3.278 | 98,51% | R$ 19,07 |
| CD04 | 2.984 | 97,32% | R$ 19,95 |
| CD05 | 4.412 | 98,03% | R$ 22,70 |
| TransRápido | 8.316 | 85,39% | R$ 21,86 |
| Via Sul | 17.069 | 97,39% | R$ 15,33 |

**Contratos das parceiras:** a TransRápido deve R$ 9.224,95 de multa por atraso. A Via Sul deve
R$ 4.070,00 de multa e tem R$ 5.067,80 de desconto por SLA (setembro e outubro abaixo de 95%).

**Score de atraso:** AUC de 0,835 no teste, contra 0,701 da linha de base (a taxa de atraso de cada
unidade). Dos 1.331 pedidos em trânsito, 50 já passaram da data prometida e 13, ainda no prazo,
estão em risco alto, todos da TransRápido.

**Genie:** 20/20 no benchmark de 20 perguntas do gabarito.

**Execução do job completo** (run de 21/11/2026, 6,1 min):

| Tarefa | Tempo |
| --- | --- |
| ingestao_data_lake | 196 s |
| conferencia_bronze | 7 s |
| medalhao | 92 s |
| testes_de_qualidade | 9 s |
| sac_com_ia | 13 s |
| contratos_com_ia | 27 s |
| score_atraso | 68 s |
| metricas_governadas | 4 s |

**Volumes:**

| Camada | Tabela | Linhas |
| --- | --- | --- |
| Bronze | tracking_eventos / pedidos / viasul_ocorrencias / transrapido_ocorrencias | 228.138 / 72.905 / 60.710 / 36.004 |
| Bronze | clientes / sac_tickets / lancamentos_financeiros / rotas | 19.996 / 3.911 / 2.395 / 1.949 |
| Bronze | veiculos / motoristas / comprovantes_pdf / centros_distribuicao / contratos_pdf | 37 / 33 / 30 / 5 / 2 |
| Silver | 11 tabelas | de 5 (`centros_distribuicao`) a 323.731 (`eventos_entrega`) |
| Gold | `fato_unidade_semana` / `fato_custo_mes` / `unidade_situacao_atual` | 98 / 28 / 7 |
| Gold (IA) | `sac_classificado` / `contrato_parceira` / `contrato_preco_uf` | 3.911 / 2 / 19 |
