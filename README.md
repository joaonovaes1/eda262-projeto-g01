# eda262-projeto-g01 — Data Lake de contas a pagar

Projeto do Grupo 1 da disciplina Engenharia de Dados (CESAR School, 2026.2).

Data Lake na AWS, 100% Terraform, sobre o dominio do conformFin (contas a pagar). A ingestao e sintetica: um gerador em Python simula os boletos e notas fiscais que chegam por quatro canais (e-mail, portal do fornecedor, WhatsApp e DDA) e os cadastros de fornecedores e filiais.

**Pergunta de negocio:** quanto cada filial (CNPJ pagador) tem a pagar por semana de vencimento, quanto disso esta conciliado (boleto + nota) vs. pendente, e em qual perfil de fornecedor a pendencia se concentra?

Este README descreve a **Parte 2 (AV2)**, em `parte-2/`. A Parte 1 (AV1) esta congelada na tag [`av1-entrega`](https://github.com/joaonovaes1/eda262-projeto-g01/tree/av1-entrega).

## Arquitetura

```
gerador/gerar.py --> dados/raw/*.csv --(aws_s3_object)--> eda262-g01-lake-raw        grao: 1 documento (CSV)
                                                              |  ingestao/carregar.sh trusted  (sql/parte-2/01)
                                                              v
                                                         eda262-g01-lake-trusted    grao: 1 pagamento (Parquet, particao semana_vencimento)
                                                              |  ingestao/carregar.sh refined  (sql/parte-2/02)
                                                              v
                                                         eda262-g01-lake-refined    grao: filial x semana x perfil x estado (Parquet, particao semana_vencimento)
                                                              |  sql/parte-2/03-pergunta.sql
                                                              v
                                                         Athena (workgroup eda262-g01-wg) --> eda262-g01-lake-athena-results

Lake Formation: papel eda262-g01-engenheiro le raw, trusted e refined; papel eda262-g01-analista le so a refined.
```

| Recurso | Nome |
|---|---|
| State do Terraform | bucket `eda262-g01-tfstate` + tabela de lock `eda262-g01-tflock` (DynamoDB) |
| Buckets do lake | `eda262-g01-lake-raw`, `-trusted`, `-refined`, `-athena-results` |
| Glue database | `eda262_g01_lake`, 5 tabelas declaradas no Terraform (sem Crawler) |
| Workgroup do Athena | `eda262-g01-wg` (limite de 1 GiB escaneado por consulta) |
| Permissao por camada | papeis IAM `eda262-g01-analista` e `eda262-g01-engenheiro` + permissoes do Lake Formation por tabela |

Todos os recursos levam o prefixo `eda262-g01-` e as tags `turma=eda262`, `grupo=g01`, `projeto=engenharia-de-dados`. Sao 39 recursos: 5 no `bootstrap/` e 34 na `parte-2/`.

## Estrutura

| Pasta | Conteudo |
|---|---|
| `bootstrap/` | Cria o backend remoto (bucket de state + lock). State **local**. |
| `modules/lake/` | Modulo reutilizavel: um bucket por camada, Glue database e workgroup. |
| `parte-2/` | Stack da AV2 (state remoto, workspace `av2`): chama o modulo, declara as tabelas, sobe os CSVs e cria a permissao por camada (`lake-formation.tf`). |
| `parte-1/` | Stack da AV1 (congelada; nao subir junto com a `parte-2/`: os nomes dos buckets sao os mesmos). |
| `gerador/` | Gerador sintetico da camada raw (so biblioteca padrao do Python). |
| `ingestao/` | `carregar.sh`: carga idempotente da trusted e da refined, por particao. |
| `sql/parte-2/` | Carga da trusted (`01`), carga da refined (`02`) e a pergunta (`03`). |
| `verificacao/` | `verifica.sh` (criterios do guia, PASSA/FALHA) e `evidencias/`. |

## Conta e pre-requisitos

- **Regiao:** `us-east-1` (fixa nos providers).
- **Conta:** qualquer conta AWS, com o AWS CLI autenticado num usuario ou papel com permissao de administrador (S3, DynamoDB, Glue, Athena, IAM e Lake Formation). Conferir com `aws sts get-caller-identity`.
- **Lake Formation:** a conta precisa estar no modo em que bancos e tabelas novos **nao** ficam abertos a todo IAM (`IAM_ALLOWED_PRINCIPALS`). No console: Lake Formation > Data Catalog settings > desmarcar "Use only IAM access control for new databases" e "...for new tables" (o console pede para cadastrar um administrador do Lake Formation). Isso e configuracao da conta inteira e fica fora do Terraform de proposito (ver `DECISOES.md`, decisao 20). O `verifica.sh` confere.
- Terraform >= 1.10 (testado com 1.16.4), provider `hashicorp/aws ~> 6.0`.
- Python 3 (gerador) e bash (scripts; testados no bash 3.2 do macOS).

## Deploy

Tudo a partir da raiz do repositorio.

```bash
# 1. Backend remoto (uma vez por conta)
cd bootstrap
terraform init && terraform apply
cd ..

# 2. Dados sinteticos (deterministico, semente 42) -> dados/raw/
python3 gerador/gerar.py

# 3. Stack da Parte 2
cd parte-2
terraform init
terraform workspace select -or-create av2
terraform workspace show        # conferir: av2
terraform apply
cd ..
```

O passo 2 precisa vir antes do 3: o `aws_s3_object` le o hash dos CSVs no `plan`.

## Carga (idempotente, com backfill)

O script apaga as particoes (semanas de vencimento) do intervalo no S3 e grava de novo pelo Athena. Rodar duas vezes o mesmo intervalo da o mesmo resultado; um intervalo no passado e um backfill. A trusted vem antes da refined.

```bash
# carga completa
./ingestao/carregar.sh trusted 2025-01-01 2047-12-31
./ingestao/carregar.sh refined 2025-01-01 2047-12-31

# reexecucao de uma semana (mesmo resumo nas duas vezes)
./ingestao/carregar.sh trusted 2026-11-30 2026-11-30

# backfill de um mes
./ingestao/carregar.sh trusted 2025-03-01 2025-03-31
./ingestao/carregar.sh refined 2025-03-01 2025-03-31
```

Cada execucao imprime, por ano, quantas particoes apagou e quantos bytes a carga leu, e no fim um resumo do intervalo (particoes, pagamentos, `id_pagamento` distintos e total em R$).

## Consulta com custo

As consultas de `sql/parte-2/03-pergunta.sql` leem a refined e filtram pela particao da semana: (A) por filial, 1 semana; (B) por empresa, 8 semanas; (C) por perfil do fornecedor, 8 semanas. Rodar no console do Athena, workgroup `eda262-g01-wg`, uma consulta por vez.

**Meta de custo:** a consulta de 1 semana le no maximo **102.400 bytes** (medido: 1.282). Os bytes escaneados aparecem no console, ou pelo CLI:

```bash
aws athena get-query-execution --query-execution-id <ID> \
  --query 'QueryExecution.[Status.State,Statistics.DataScannedInBytes]' --output text
```

## Verificacao

```bash
./verificacao/verifica.sh             # depois do deploy e da carga: PASSA/FALHA por criterio
./verificacao/verifica.sh --destroy   # depois do destroy: confere que nada sobrou
```

Apos o deploy, o script confere infraestrutura, modulo, backend, workspace, schema sem Crawler, tags, Parquet particionado, meta de custo, unicidade, refined = trusted, idempotencia (recarrega a refined de uma semana duas vezes, regravando os mesmos dados), a permissao por camada (assume os dois papeis) e o erro em reais de somar direto na raw. Sai com codigo 1 se algum criterio falhar.

## Destroy

Ordem inversa do deploy: primeiro a `parte-2/`, depois o `bootstrap/` (o state da `parte-2/` mora no bucket do bootstrap; destruir o bootstrap antes deixaria o lake orfao).

```bash
cd parte-2
terraform workspace show        # conferir: av2
terraform destroy               # 34 recursos
cd ../bootstrap
terraform destroy               # 5 recursos
cd ..
./verificacao/verifica.sh --destroy
```

Todos os buckets e o workgroup tem `force_destroy = true`: o destroy apaga junto os CSVs, o Parquet das particoes e os resultados do Athena. As permissoes do Lake Formation saem junto com os papeis. Nada e criado fora do Terraform.

## Backend

- State da `parte-2/`: `s3://eda262-g01-tfstate/env:/av2/parte-2/terraform.tfstate`, criptografado, com lock na tabela `eda262-g01-tflock` (DynamoDB).
- State do `bootstrap/`: local, de proposito (ver `DECISOES.md`, decisao 13).

## Decisoes

Grao, chaves, particao, formato e custo, cada decisao com o numero medido: ver [`DECISOES.md`](DECISOES.md).
