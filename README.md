# eda262-projeto-g01 — Data Lake de contas a pagar

Projeto do Grupo 1 da disciplina Engenharia de Dados (CESAR School, 2026.2).

Data Lake na AWS, 100% Terraform, sobre o dominio do conformFin (contas a pagar recebidas por e-mail). A ingestao e sintetica: um gerador em Python simula os boletos e notas fiscais que chegam por e-mail e os cadastros de fornecedores e filiais.

**Pergunta de negocio:** quanto cada filial (CNPJ pagador) tem a pagar por semana de vencimento, e quanto disso esta conciliado (boleto + nota) vs. pendente? Recortes adicionais: por empresa (raiz do CNPJ) e por categoria do fornecedor.

## Arquitetura

```
gerador/gerar.py --> dados/raw/*.csv --(aws_s3_object)--> eda262-g01-lake-raw
                                                              |
                                          Glue: raw_documentos, raw_fornecedores, raw_pagadores (CSV)
                                                              |  sql/parte-1/01-carga-trusted.sql (INSERT INTO)
                                                              v
                                          eda262-g01-lake-trusted / Glue: trusted_pagamentos (Parquet)
                                                              |  sql/parte-1/02-pergunta.sql
                                                              v
                                          Athena (workgroup eda262-g01-wg) --> eda262-g01-lake-athena-results
```

| Recurso | Nome |
|---|---|
| State do Terraform | bucket `eda262-g01-tfstate` + tabela de lock `eda262-g01-tflock` (DynamoDB) |
| Buckets do lake | `eda262-g01-lake-raw`, `eda262-g01-lake-trusted`, `eda262-g01-lake-athena-results` |
| Glue database | `eda262_g01_lake` |
| Workgroup do Athena | `eda262-g01-wg` (limite de 1 GiB escaneado por consulta) |

Todos os recursos levam as tags `turma=eda262`, `grupo=g01`, `projeto=engenharia-de-dados`.

## Estrutura

| Pasta | Conteudo |
|---|---|
| `bootstrap/` | Cria o backend remoto (bucket de state + lock). State **local**. |
| `modules/lake/` | Modulo reutilizavel: buckets por camada, Glue database e workgroup. |
| `parte-1/` | Stack da AV1 (state remoto, workspace `av1`): chama o modulo, declara as tabelas e sobe os CSVs. |
| `gerador/` | Gerador sintetico da camada raw (so biblioteca padrao do Python). |
| `sql/parte-1/` | Carga da trusted e consultas da pergunta. |

## Pre-requisitos

- Terraform >= 1.10 (testado com 1.16.4) e provider `hashicorp/aws ~> 6.0`
- AWS CLI autenticado na conta do projeto (`aws sts get-caller-identity`)
- Python 3
- Regiao: **us-east-1**

## Deploy

```bash
# 1. Backend remoto (uma vez por conta)
cd bootstrap
terraform init && terraform apply
cd ..

# 2. Dados sinteticos (deterministico, semente 42) -> dados/raw/
python3 gerador/gerar.py

# 3. Stack da Parte 1
cd parte-1
terraform init
terraform workspace new av1     # ou: terraform workspace select av1
terraform apply
cd ..
```

O passo 2 precisa vir antes do 3: o `aws_s3_object` le o hash dos CSVs no `plan`.

## Carga da trusted e consulta

No Athena (console ou CLI), workgroup `eda262-g01-wg`:

1. Rodar `sql/parte-1/01-carga-trusted.sql` (raw -> trusted em Parquet).
2. Rodar as consultas de `sql/parte-1/02-pergunta.sql` (por filial, por empresa e por categoria).

O `INSERT INTO` acrescenta linhas. Para recarregar a trusted, esvaziar antes:

```bash
aws s3 rm s3://eda262-g01-lake-trusted/pagamentos/ --recursive
```

## Destroy

Ordem inversa do deploy: primeiro a `parte-1/`, depois o `bootstrap/`.

```bash
cd parte-1
terraform workspace show        # conferir: av1
terraform destroy
cd ../bootstrap
terraform destroy
```

Todos os buckets tem `force_destroy = true`: o destroy apaga os objetos (CSVs, Parquet, resultados do Athena) junto. O workgroup tem `force_destroy = true` pelo mesmo motivo. Nada e criado fora do Terraform.

## Backend

- State da `parte-1/`: `s3://eda262-g01-tfstate/env:/av1/parte-1/terraform.tfstate`, criptografado, com lock na tabela `eda262-g01-tflock`.
- State do `bootstrap/`: local, de proposito (ver `DECISOES.md`).

## Decisoes

Ver [`DECISOES.md`](DECISOES.md).
