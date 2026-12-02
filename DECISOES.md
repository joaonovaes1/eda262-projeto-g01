# Decisoes

Cada decisao traz o numero que a sustenta. Parte 1 (AV1) medida em 04/10/2026; Parte 2 (AV2) medida em 28/11 e 01/12/2026. Tudo no workgroup `eda262-g01-wg` (us-east-1), com os dados do `gerador/gerar.py` (semente 42).

**Unidades (padrao do documento):** volume lido sempre em **bytes**, como o Athena devolve em `DataScannedInBytes`; quando abreviado, 1 KB = 1.000 bytes e 1 MB = 1.000.000 bytes. Dinheiro de negocio em **R$**; custo de consulta em **US$**. Preco do Athena: US$ 5 por TB lido, com minimo cobrado de 10 MB (10.485.760 bytes) por consulta.

## Resumo dos numeros

| Medida | Valor |
|---|---|
| Documentos na raw (`documentos.csv`) | 86.874 linhas, 19.793.967 bytes |
| Canais de entrada | email 52.645 · portal 15.345 · whatsapp 15.260 · dda 3.624 |
| Documentos repetidos | 4.136 (82.738 codigos unicos) |
| Pagamentos na trusted | 50.720, com 50.720 `id_pagamento` distintos |
| Total a pagar (trusted = refined) | R$ 487.226.772,72 |
| Mesma soma direto na raw | R$ 818.488.379,62 (**R$ 331.261.606,90 a mais, +68,0%**) |
| Particoes (trusted e refined) | 153 semanas de vencimento |
| Pergunta de 1 semana na refined | **1.282 bytes** (meta: 102.400) |
| Mesma pergunta na raw | ~19.800.000 bytes |
| Carga da trusted (por ano de vencimento) | 59.401.210 bytes |
| Carga da refined (por ano) | ~190.000 bytes |
| Recursos Terraform (Parte 2) | 34 no lake + 5 no bootstrap |

---

# Parte 1

## 1. Grao da trusted: 1 linha = 1 pagamento

- **Contexto:** a pergunta soma valores a pagar. Na raw, 1 linha = 1 documento recebido, e o mesmo pagamento chega como boleto + nota (2 linhas), as vezes repetido por outro canal.
- **Alternativas:** grao de documento (somaria o mesmo valor 2 ou 3 vezes) / grao de pagamento.
- **Decisao:** `trusted_pagamentos` com 1 linha por pagamento. `qtd_documentos` guarda quantos documentos o compoem.
- **Numero:** 86.874 documentos viram 50.720 pagamentos. **Unicidade medida:** 50.720 linhas = 50.720 `id_pagamento` distintos (criterio 8 do `verifica.sh`). Somar na raw da R$ 818.488.379,62 em vez de R$ 487.226.772,72: R$ 38.155.363,42 vem dos 4.136 repetidos e R$ 293.106.243,48 de boleto e nota do mesmo pagamento somados duas vezes.

## 2. Chaves: identidade do pagamento e ligacao nota <-> boleto

- **Contexto:** boleto e nota nao trazem um identificador comum.
- **Alternativas:** numero do documento (nem todo boleto traz) / valor exato + CNPJ do fornecedor + CNPJ do pagador.
- **Decisao:** `id_pagamento` = linha digitavel do boleto; sem boleto, a chave da nota. Nota e boleto se ligam por **fornecedor + pagador + valor exato**; `row_number()` desempata valores iguais. Repetidos sao removidos pelo `codigo` (linha digitavel ou chave), que e o mesmo em qualquer canal; fica o primeiro recebimento.
- **Numero:** 31.881 pares boleto + nota conciliados; 7.763 boletos sem nota; 5.903 notas sem boleto e sem PIX.

## 3. 50.000 pagamentos gerados, 50.720 na trusted

- **Contexto:** o gerador e configurado para 50.000 pagamentos, mas a trusted tem 50.720.
- **Decisao:** as contas de consumo (arrecadacao: agua, luz, telefone) sao geradas a parte dos 50.000, uma por concessionaria, filial e mes.
- **Numero:** 3 concessionarias x 10 filiais x 24 meses = **720** pagamentos de arrecadacao. 50.000 + 720 = 50.720.

## 4. Formato: raw em CSV, trusted e refined em Parquet

- **Contexto:** o Athena cobra por byte lido. Na AV1 o Parquet foi antecipado porque e onde o custo aparece.
- **Alternativas:** CSV / Parquet (Snappy).
- **Decisao:** raw em CSV (espelha a fonte, tudo `string`); trusted e refined em Parquet. Colunar: o Athena le so as colunas da consulta.
- **Numero (AV1, sem particao):** a consulta na raw lia o arquivo inteiro, 19.045.090 bytes; a pergunta por categoria na trusted lia 333.513 bytes, **57x menos**. O arquivo encolhe 3,6x (CSV -> Parquet); o resto vem de ler so as colunas usadas.

## 5. Schema declarado no Terraform, sem Crawler

- **Alternativas:** Glue Crawler / `aws_glue_catalog_table`.
- **Decisao:** todas as tabelas declaradas em `parte-2/tabelas-*.tf`. O schema e o contrato do dominio; o gerador o cumpre.
- **Numero:** 5 tabelas no Terraform = 5 no Glue, 0 crawlers (criterio 3).

## 6. Raw separada por fonte

- **Decisao:** 3 tabelas raw, uma pasta cada: `documentos/`, `fornecedores/`, `pagadores/`. Tudo `string`; a tipagem acontece na trusted.
- **Numero:** 86.874 documentos, 300 fornecedores (6 categorias), 10 filiais de 2 empresas.

## 7. Sujeira tratada na trusted

| Sujeira (injetada pelo gerador) | Quantidade | Tratamento |
|---|---|---|
| Documento repetido por outro canal | 4.136 (R$ 38.155.363,42) | `GROUP BY codigo`, fica o primeiro recebimento |
| CNPJ com e sem mascara | 43.342 com mascara | `regexp_replace` para so digitos |
| Valor em formato BR (`1.234,56`) | todas as linhas | `replace` + `CAST` para `decimal(12,2)` |
| Vencimento absurdo (ano 2047) | 179 pagamentos | estado `precisa_conferencia` (vencimento > 1 ano apos o recebimento) |
| Boleto sem nota / nota sem boleto | 7.763 / 10.177 | estados `sem_nota` / `sem_boleto`; nota de fornecedor com PIX conta como conciliada (4.274) |

## 8. Categoria do fornecedor e empresa como dimensoes

- **Contexto:** so por filial, a pendencia parecia igual em toda parte; faltava onde ela se concentra.
- **Decisao:** `categoria` no cadastro de fornecedores; empresa = raiz do CNPJ (8 digitos). Ambas vao para a refined.
- **Numero (semana de 23/11/2026):** pendente vai de 0% (utilidades) e 11,6% (material) a **48,3%** (manutencao); por filial, de 9,1% (Serra Talhada) a **52,8%** (Paulista).

## 9. Um bucket por camada

- **Alternativas:** um bucket com prefixos / um bucket por camada.
- **Decisao:** `eda262-g01-lake-raw`, `-trusted`, `-refined`, `-athena-results`, criados com `for_each` no modulo `lake`. A Parte 2 acrescentou a refined so mudando a variavel `camadas`.
- **Numero:** 4 buckets, custo fixo zero. A permissao por camada (decisao 20) fica alinhada ao bucket.

## 10. Limite de bytes por consulta no workgroup

- **Decisao:** `bytes_scanned_cutoff_per_query` = 1 GiB (1.073.741.824 bytes), com `enforce_workgroup_configuration`.
- **Numero:** a maior consulta (carga da trusted, 59.401.210 bytes) usa 5,5% do limite. Uma consulta errada custa no maximo US$ 0,005.

## 11. Lock do state: DynamoDB, e nao `use_lockfile`

- **Alternativas:** tabela DynamoDB / `use_lockfile = true` (Terraform 1.10+, arquivo `.tflock` no proprio bucket).
- **Decisao:** DynamoDB (`eda262-g01-tflock`, `PAY_PER_REQUEST`), porque o guia pede "S3 + DynamoDB". O aviso de `dynamodb_table` obsoleto e esperado; `use_lockfile` e a alternativa que dispensaria a tabela.
- **Numero:** custo ~US$ 0 (uma escrita e uma remocao por `plan`/`apply`).

## 12. `force_destroy` em todo bucket com dados

- **Decisao:** `force_destroy = true` no bucket de state, nos 4 do lake e no workgroup.
- **Numero:** sem ele, o destroy falharia com 3 CSVs na raw, 153 particoes na trusted e na refined e os resultados no `athena-results`.

## 13. State do `bootstrap/` fica local

- **Alternativas:** migrar o state do bootstrap para o bucket que ele mesmo cria / manter local.
- **Decisao:** local.
- **Numero:** 5 recursos. No destroy, o bootstrap apagaria o bucket que guarda o proprio state; manter local evita o passo manual de migrar de volta. Recuperavel com `terraform import`.

## 14. Volume do gerador

- **Contexto:** abaixo de 10 MB toda consulta custa o minimo, e a comparacao CSV x Parquet nao apareceria em dinheiro.
- **Decisao:** 50.000 pagamentos (jan/2025 a dez/2026), CSV de 19.793.967 bytes.
- **Numero:** em dolar, a raw custa US$ 0,000099 por consulta; tudo o que le menos de 10 MB paga o minimo, US$ 0,000052. A economia de bytes (ate ~15.000x) so vira dinheiro com volume maior.

---

# Parte 2

## 15. Parte 2 como stack propria

- **Alternativas:** evoluir a `parte-1/` / nova `parte-2/` com o mesmo modulo.
- **Decisao:** `parte-2/` com backend key `parte-2/terraform.tfstate` e workspace `av2`. A Parte 1 esta congelada na tag `av1-entrega`; as duas nunca ficam de pe juntas (mesmos nomes de bucket).
- **Numero:** 34 recursos no lake da Parte 2 (22 de lake e tabelas + 12 de permissao) + 5 do bootstrap.

## 16. Canal de entrada no gerador

- **Contexto:** feedback da AV1: o discurso de varios canais nao batia com o gerador.
- **Decisao:** coluna `canal` (email, whatsapp, portal, dda) por mensagem, com sorteador separado (semente + 1), para o resto do dado ficar identico ao da AV1. DDA so boleto; repetido sempre chega por canal diferente. Na trusted, `canal_entrada` = canal do primeiro recebimento (`min_by`).
- **Numero:** email 52.645, portal 15.345, whatsapp 15.260, dda 3.624. Dos 4.136 repetidos, 1.099 sao e-mail -> WhatsApp e 1.053 e-mail -> portal: o caso que justifica a chave pela linha digitavel.

## 17. Particao: `semana_vencimento`, registrada pelo INSERT

- **Contexto:** a pergunta filtra por semana de vencimento.
- **Alternativas:** particao por mes / por semana; registro pelo `INSERT INTO` no catalogo / partition projection.
- **Decisao:** `semana_vencimento` (segunda-feira da semana) em `partition_keys` na trusted e na refined, registrada pelo proprio INSERT.
- **Numero:** 153 particoes = 104 semanas reais (2025-2026) + 49 de vencimentos absurdos (1 em 2046 e 48 em 2047). Projection teria de cobrir 2025-2047, mais de 1.200 semanas quase todas vazias.
- **Achado medido:** na trusted, filtrar pela particao leu 3.408 bytes e filtrar por `vencimento` (sem a particao) leu 3.718: cada particao e um arquivo, e o Parquet pula arquivos pelo min/max do rodape. O ganho grande e a particao + Parquet juntos: a trusted da AV1, sem particao, lia ~345.000 bytes para a mesma semana (~100x mais).

## 18. Refined agregada, com meta de custo por semana

- **Contexto:** feedback da AV1 (filial e empresa na refined, meta da particao por semana) e o requisito de meta declarada e cumprida.
- **Alternativas:** responder na trusted / refined agregada.
- **Decisao:** `refined_contas_a_pagar`, grao filial x semana x categoria x estado, com `situacao` conciliado/pendente, particionada por `semana_vencimento`. **Meta: a pergunta de 1 semana le no maximo 102.400 bytes.**
- **Numero:** **1.282 bytes, meta cumprida** (criterio 7). Mesma semana: raw ~19.800.000, trusted 3.408, refined 1.282 bytes (~15.000x menos que a raw). 14.484 linhas na refined; 50.720 pagamentos e R$ 487.226.772,72, iguais a trusted (criterio 9). Por empresa em 8 semanas: 5.606 bytes; por perfil em 8 semanas: 7.041.

## 19. Carga idempotente: apagar a particao e regravar

- **Contexto:** o `INSERT INTO` do Athena so acrescenta; rodar 2x duplicaria a semana.
- **Alternativas:** `INSERT INTO` puro / apagar as particoes do intervalo + `INSERT INTO` (script) / Iceberg com `MERGE INTO`.
- **Decisao:** `ingestao/carregar.sh trusted|refined INICIO FIM`: por ano (limite de 100 particoes por INSERT), apaga as pastas do intervalo no S3 e regrava. O casamento nota <-> boleto le a raw inteira; so a gravacao e filtrada pela semana.
- **Numero:** semana de 30/11/2026 carregada 2x: **485 pagamentos e R$ 5.079.400,44 nas duas** (com `INSERT INTO` puro seriam 970). **Backfill** de marco/2025: 5 particoes, 2.412 pagamentos, R$ 23.186.305,73, e o total geral seguiu 50.720 / R$ 487.226.772,72. Iceberg resolveria com `MERGE INTO`, mas troca o Parquet particionado simples do guia por outro formato de tabela.

## 20. Permissao por camada: Lake Formation no catalogo, IAM no S3

- **Contexto:** a conta e compartilhada com outros grupos, e o administrador do Lake Formation e de outro grupo.
- **Alternativas:** (A) permissoes do Lake Formation por tabela + IAM por bucket / (B) registrar os buckets no Lake Formation (credenciais emprestadas pelo servico) / configurar a conta com `aws_lakeformation_data_lake_settings`.
- **Decisao:** (A). Dois papeis: `eda262-g01-analista` le so a refined; `eda262-g01-engenheiro` le raw, trusted e refined. `data_lake_settings` fica de fora porque substitui a lista de administradores da conta inteira; (B) fica de fora porque gravar num bucket registrado exige `DATA_LOCATION_ACCESS`, concedido so pelo administrador, o que quebraria a carga.
- **Numero:** 12 recursos. Analista: SELECT na refined **SUCCEEDED** (1.096 bytes); na raw **TABLE_NOT_FOUND** (sem permissao, a tabela nem aparece); leitura direta do bucket raw **AccessDenied**. Engenheiro: SELECT na raw SUCCEEDED (19.793.967 bytes). Criterios 11 a 14.
- **Pre-requisito:** o Lake Formation precisa estar no modo em que tabelas novas nao ficam abertas a todo IAM (sem `IAM_ALLOWED_PRINCIPALS`); e o caso da conta do projeto, e o criterio 11 confere.

## 21. Transformacao em SQL no Athena, e nao em Glue Job

- **Contexto:** o Glue tem duas partes: o Data Catalog (tabelas e particoes) e os Jobs (transformacao em Spark). A carga precisa limpar, conciliar e gravar Parquet particionado.
- **Alternativas:** Glue Job (Spark) / `INSERT INTO` no Athena, disparado por script (`ingestao/carregar.sh`).
- **Decisao:** Glue so como catalogo (5 tabelas e as particoes); a transformacao e SQL no Athena (`sql/parte-2/01` e `02`). O script apenas apaga as particoes do intervalo, dispara o SQL pelo AWS CLI e imprime o resumo. Hoje a carga e disparada a mao; em producao, o mesmo SQL seria agendado (EventBridge, Step Functions ou Glue Workflow).
- **Numero:** a carga da trusted le 59.401.210 bytes por ano, ~US$ 0,0003; a da refined, ~190.000 bytes (paga o minimo, US$ 0,000052). Um Glue Job Spark cobra US$ 0,44 por DPU-hora com no minimo 2 DPUs e 1 minuto por execucao (~US$ 0,015, cerca de 50x a carga no Athena; preco de tabela em us-east-1) e leva de 1 a 2 minutos so para subir o cluster, para processar 19.793.967 bytes de CSV. O mesmo SQL testado no console e o que roda na carga.
