# Decisoes — Parte 1

Cada decisao traz o numero que a sustenta. Medicoes feitas em 04/10/2026 no workgroup `eda262-g01-wg` (us-east-1), com os dados do `gerador/gerar.py` (semente 42, 50.000 pagamentos).

Preco do Athena: US$ 5 por TB escaneado, minimo de 10 MB cobrado por consulta.

## Resumo dos numeros

| Medida | Valor |
|---|---|
| Documentos na raw (`documentos.csv`) | 86.874 linhas, 19,0 MB |
| Codigos unicos (apos remover repetidos) | 82.738 (4.136 repetidos) |
| Pagamentos na trusted | 50.720 (Parquet, 2 arquivos, 5,3 MB) |
| Consulta na raw (CSV), agregacao por tipo | **19.045.090 bytes** escaneados |
| Pergunta por filial/empresa na trusted | **345.140 bytes** escaneados |
| Pergunta por categoria na trusted | **333.513 bytes** escaneados (57x menos que a raw) |
| Carga `INSERT INTO` (roda uma vez) | 57.154.579 bytes escaneados (~US$ 0,0003) |

## 1. Grao da trusted: 1 linha = 1 pagamento

- **Contexto:** a pergunta soma valores a pagar. Na raw, 1 linha = 1 documento recebido, e o mesmo pagamento chega como boleto + nota (2 linhas), as vezes repetido em outro e-mail.
- **Alternativas:** grao de documento (somaria o mesmo valor 2 ou 3 vezes) / grao de pagamento.
- **Decisao:** `trusted_pagamentos` com 1 linha por pagamento. `qtd_documentos` guarda quantos documentos o compoem.
- **Numero:** 86.874 documentos viram 50.720 pagamentos. Somar na raw contaria os 4.136 repetidos e duplicaria os 31.881 pagamentos com boleto + nota.

## 2. Chaves: identidade do pagamento e ligacao nota <-> boleto

- **Contexto:** boleto e nota nao trazem um identificador comum.
- **Alternativas:** numero do documento (nem todo boleto traz) / valor exato + CNPJ do fornecedor + CNPJ do pagador.
- **Decisao:** `id_pagamento` = linha digitavel do boleto; sem boleto, a chave da nota. Nota e boleto se ligam por **fornecedor + pagador + valor exato**; `row_number()` desempata valores iguais. Repetidos sao removidos pelo `codigo` (linha digitavel ou chave), ficando o primeiro recebimento.
- **Numero:** 31.881 pares boleto + nota conciliados; 7.763 boletos sem nota; 5.903 notas sem boleto e sem PIX.

## 3. Formato: raw em CSV, trusted em Parquet

- **Contexto:** o Athena cobra por byte lido. O guia deixa Parquet fora do escopo da AV1, mas a pergunta precisa de custo medido e o ganho e grande o suficiente para antecipar.
- **Alternativas:** trusted em CSV / trusted em Parquet (Snappy).
- **Decisao:** raw em CSV (espelha a fonte, tudo `string`); trusted em Parquet. Colunar: o Athena le so as colunas da consulta.
- **Numero:** a consulta na raw le o arquivo inteiro, **19,0 MB**; a pergunta por categoria na trusted le **326 KB**, 57x menos. O arquivo encolhe 3,6x (19,0 MB de CSV -> 5,3 MB de Parquet), e o resto do ganho vem de ler so as colunas usadas. Em dinheiro, nesse volume, o minimo de 10 MB por consulta limita a economia a ~2x (US$ 0,000095 -> US$ 0,00005). A diferenca de 57x cresce com o volume.

## 4. Particionamento: nenhum na AV1

- **Contexto:** a pergunta filtra por semana de vencimento, candidata natural a particao.
- **Alternativas:** particionar por `semana_vencimento` ou mes / nao particionar.
- **Decisao:** sem particao na AV1 (fora do escopo do guia; entra na AV2).
- **Numero:** a trusted inteira tem 5,3 MB; a consulta ja le 0,3 MB, abaixo do minimo cobrado de 10 MB. Particionar agora nao muda o custo.

## 5. Schema declarado no Terraform, sem Crawler

- **Contexto:** o guia pede schema no IaC.
- **Alternativas:** Glue Crawler / `aws_glue_catalog_table`.
- **Decisao:** 4 tabelas declaradas em `parte-1/tabelas-raw.tf` e `parte-1/tabelas-trusted.tf`. O schema e o contrato do dominio; o gerador o cumpre.
- **Numero:** 4 tabelas, 0 crawlers. `OpenCSVSerde` le por posicao: o gerador escreve as 12 colunas de `raw_documentos` na mesma ordem.

## 6. Raw separada por fonte

- **Contexto:** os dados vem de fontes diferentes: robo de e-mail (documentos) e cadastros (fornecedores, filiais).
- **Alternativas:** um CSV unico / uma tabela por fonte.
- **Decisao:** 3 tabelas raw, uma pasta cada: `documentos/`, `fornecedores/`, `pagadores/`. Tudo `string`, a tipagem acontece na trusted.
- **Numero:** 86.874 documentos, 300 fornecedores (6 categorias), 10 filiais de 2 empresas.

## 7. Sujeira tratada na trusted

| Sujeira (injetada pelo gerador) | Quantidade | Tratamento |
|---|---|---|
| Documento repetido em outro e-mail | 4.136 | `GROUP BY codigo`, fica o primeiro recebimento |
| CNPJ com e sem mascara | 43.342 com mascara | `regexp_replace` para so digitos |
| Valor em formato BR (`1.234,56`) | todas as linhas | `replace` + `CAST` para `decimal(12,2)` |
| Vencimento absurdo (ano 2047) | 179 pagamentos | estado `precisa_conferencia` (vencimento > 1 ano apos o recebimento) |
| Boleto sem nota / nota sem boleto | 7.763 / 10.177 | estados `sem_nota` / `sem_boleto`; nota de fornecedor com PIX conta como conciliada (4.274) |

## 8. Categoria do fornecedor como dimensao

- **Contexto:** a pergunta por filial mostrava ~25% pendente em toda parte; faltava uma dimensao que explicasse onde esta a pendencia.
- **Decisao:** coluna `categoria` no cadastro de fornecedores, propagada para a trusted. O gerador da a cada categoria uma taxa propria de documento faltante.
- **Numero (proximas 8 semanas):** pendente vai de **10,0%** (material) a **40,8%** (manutencao); consultoria concentra o maior valor pendente (R$ 4,7 mi).

## 9. Um bucket por camada

- **Alternativas:** um bucket com prefixos / um bucket por camada.
- **Decisao:** `eda262-g01-lake-raw`, `-trusted`, `-athena-results`, criados com `for_each` no modulo `lake`.
- **Numero:** 3 buckets, custo fixo zero. Segue a nomenclatura do guia e deixa a permissao por camada (Lake Formation, AV2) por bucket.

## 10. Limite de bytes por consulta no workgroup

- **Decisao:** `bytes_scanned_cutoff_per_query` = 1 GiB, com `enforce_workgroup_configuration` (o usuario nao muda a saida nem o limite).
- **Numero:** a maior consulta (a carga, 54,5 MB) usa 5% do limite. Uma consulta errada no lake custa no maximo US$ 0,005.

## 11. Lock do state: DynamoDB, e nao `use_lockfile`

- **Alternativas:** tabela DynamoDB / `use_lockfile = true` (Terraform 1.10+, arquivo `.tflock` no proprio bucket).
- **Decisao:** DynamoDB (`eda262-g01-tflock`, `PAY_PER_REQUEST`), porque o guia pede "S3 + DynamoDB". O Terraform avisa que `dynamodb_table` esta obsoleto; `use_lockfile` e a alternativa para a AV2.
- **Numero:** custo ~US$ 0 (uma escrita e uma remocao por `plan`/`apply`).

## 12. `force_destroy` em todo bucket com dados

- **Contexto:** a AWS nao apaga bucket com objetos; `destroy` limpo e criterio de aceite.
- **Decisao:** `force_destroy = true` no bucket de state e nos 3 do lake; `force_destroy = true` no workgroup.
- **Numero:** sem ele, o destroy falharia com 3 CSVs na raw, 2 Parquet na trusted e os resultados no `athena-results`.

## 13. State do `bootstrap/` fica local

- **Alternativas:** migrar o state do bootstrap para o bucket que ele mesmo cria / manter local.
- **Decisao:** local.
- **Numero:** 5 recursos (bucket, versionamento, criptografia, bloqueio publico, tabela de lock). No destroy, o bootstrap apagaria o bucket que guarda o proprio state; manter local evita o passo manual de migrar de volta. Recuperavel com `terraform import`.

## 14. Volume do gerador

- **Contexto:** abaixo de 10 MB toda consulta custa o minimo, e a comparacao CSV x Parquet nao apareceria em dinheiro.
- **Decisao:** 50.000 pagamentos (jan/2025 a dez/2026), o que gera um CSV de 19,0 MB, acima do minimo cobrado.
- **Numero:** 19,0 MB na raw vs 0,3 MB na trusted.
