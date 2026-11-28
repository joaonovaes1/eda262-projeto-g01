#!/usr/bin/env bash
# Verificacao da Parte 1: imprime PASSA/FALHA por criterio do guia.
#
# Uso (da raiz do repo, com o AWS CLI autenticado na conta do projeto):
#   ./verificacao/verifica.sh            depois do deploy e da carga da trusted
#   ./verificacao/verifica.sh --destroy  depois do destroy: confere que nada sobrou
#
# Precisa so do AWS CLI v2 (sem jq). Sai com codigo 1 se algum criterio falhar.

set -u

export AWS_DEFAULT_REGION=us-east-1
export AWS_PAGER=""

PREFIXO=eda262-g01
DB=eda262_g01_lake
WG=eda262-g01-wg
LOCK=eda262-g01-tflock
STATE_BUCKET=eda262-g01-tfstate
STATE_KEY="env:/av1/parte-1/terraform.tfstate"
BUCKETS_LAKE="$PREFIXO-lake-raw $PREFIXO-lake-trusted $PREFIXO-lake-athena-results"
RAIZ=$(cd "$(dirname "$0")/.." && pwd)

falhas=0

resultado() { # $1 = status (0 = ok), $2 = criterio, $3 = detalhe opcional
  if [ "$1" -eq 0 ]; then
    printf 'PASSA  %s' "$2"
  else
    printf 'FALHA  %s' "$2"
    falhas=$((falhas + 1))
  fi
  [ -n "${3:-}" ] && printf '  (%s)' "$3"
  printf '\n'
}

bucket_existe() { aws s3api head-bucket --bucket "$1" >/dev/null 2>&1; }

# --- modo destroy: nada pode ter sobrado ------------------------------------
if [ "${1:-}" = "--destroy" ]; then
  echo "== Verificacao pos-destroy =="

  sobrou=""
  for b in $BUCKETS_LAKE $STATE_BUCKET; do
    bucket_existe "$b" && sobrou="$sobrou $b"
  done
  resultado "$([ -z "$sobrou" ]; echo $?)" "Nenhum bucket $PREFIXO-* restante" "${sobrou:+sobrou:$sobrou}"

  aws glue get-database --name "$DB" >/dev/null 2>&1
  resultado "$([ $? -ne 0 ]; echo $?)" "Glue database $DB removido"

  aws athena get-work-group --work-group "$WG" >/dev/null 2>&1
  resultado "$([ $? -ne 0 ]; echo $?)" "Workgroup $WG removido"

  aws dynamodb describe-table --table-name "$LOCK" >/dev/null 2>&1
  resultado "$([ $? -ne 0 ]; echo $?)" "Tabela de lock $LOCK removida"

  # a API de tags pode levar alguns minutos para esquecer recursos apagados
  restantes=$(aws resourcegroupstaggingapi get-resources --tag-filters Key=grupo,Values=g01 \
    --query 'ResourceTagMappingList[].ResourceARN' --output text 2>/dev/null)
  resultado "$([ -z "$restantes" ]; echo $?)" "Nenhum recurso com a tag grupo=g01" "${restantes:+$restantes}"

  echo "== $falhas falha(s) =="
  [ "$falhas" -eq 0 ]
  exit $?
fi

echo "== Verificacao da Parte 1 =="

# 1. Bucket, Glue Data Catalog e workgroup provisionados
faltando=""
for b in $BUCKETS_LAKE; do
  bucket_existe "$b" || faltando="$faltando $b"
done
resultado "$([ -z "$faltando" ]; echo $?)" "Buckets do lake (raw, trusted, athena-results)" "${faltando:+faltando:$faltando}"

aws glue get-database --name "$DB" >/dev/null 2>&1
resultado $? "Glue database $DB"

limite=$(aws athena get-work-group --work-group "$WG" \
  --query 'WorkGroup.Configuration.BytesScannedCutoffPerQuery' --output text 2>/dev/null)
imposto=$(aws athena get-work-group --work-group "$WG" \
  --query 'WorkGroup.Configuration.EnforceWorkGroupConfiguration' --output text 2>/dev/null)
resultado "$([ "$imposto" = "True" ] && [ "$limite" != "None" ] && [ -n "$limite" ]; echo $?)" \
  "Workgroup $WG com limite de bytes por consulta" "limite=$limite bytes"

# 2. Stack em modulo, backend remoto (S3 + DynamoDB) e workspace
grep -q 'source *= *"../modules/lake"' "$RAIZ/parte-1/main.tf" 2>/dev/null
resultado $? "Stack em modulo (parte-1 chama modules/lake)"

bucket_existe "$STATE_BUCKET" && aws dynamodb describe-table --table-name "$LOCK" >/dev/null 2>&1
resultado $? "Backend remoto: bucket $STATE_BUCKET + lock DynamoDB $LOCK"

aws s3api head-object --bucket "$STATE_BUCKET" --key "$STATE_KEY" >/dev/null 2>&1
resultado $? "Workspace av1: state em s3://$STATE_BUCKET/$STATE_KEY"

# 3. Schema declarado no IaC, nao inferido por Crawler
n_tf=$(cat "$RAIZ"/parte-1/*.tf | grep -c 'resource "aws_glue_catalog_table"')
n_glue=$(aws glue get-tables --database-name "$DB" --query 'length(TableList)' --output text 2>/dev/null)
n_crawler=$(aws glue get-crawlers --query "length(Crawlers[?DatabaseName=='$DB'])" --output text 2>/dev/null)
resultado "$([ "$n_tf" -ge 4 ] && [ "$n_glue" = "$n_tf" ] && [ "$n_crawler" = "0" ]; echo $?)" \
  "Schema no Terraform, sem Crawler" "tabelas no .tf=$n_tf, no Glue=$n_glue, crawlers=$n_crawler"

# 4. Tabela trusted modelada, com grao declarado
serde=$(aws glue get-table --database-name "$DB" --name trusted_pagamentos \
  --query 'Table.StorageDescriptor.SerdeInfo.SerializationLibrary' --output text 2>/dev/null)
descricao=$(aws glue get-table --database-name "$DB" --name trusted_pagamentos \
  --query 'Table.Description' --output text 2>/dev/null)
resultado "$(echo "$serde" | grep -qi parquet && echo "$descricao" | grep -qi grao; echo $?)" \
  "Trusted modelada (Parquet) com grao declarado" "$descricao"

# 5. Dados na raw
n_csv=$(aws s3 ls "s3://$PREFIXO-lake-raw/" --recursive 2>/dev/null | grep -c '\.csv$')
resultado "$([ "$n_csv" -eq 3 ]; echo $?)" "Raw com os 3 CSVs (documentos, fornecedores, pagadores)" "$n_csv arquivo(s)"

# 6. Prefixo e as tres tags em todos os recursos
recursos=$(aws resourcegroupstaggingapi get-resources --tag-filters Key=grupo,Values=g01 \
  --query 'ResourceTagMappingList[].[ResourceARN, join(`,`, Tags[].join(`=`, [Key, Value]))]' --output text 2>/dev/null)
n_rec=$(echo "$recursos" | grep -c .)
ruins=$(echo "$recursos" | while IFS=$'\t' read -r arn tags; do
  [ -z "$arn" ] && continue
  case "$arn" in (*eda262-g01*|*eda262_g01*) ;; (*) echo "$arn(prefixo)"; continue ;; esac
  for t in turma=eda262 grupo=g01 projeto=engenharia-de-dados; do
    case ",$tags," in (*",$t,"*) ;; (*) echo "$arn(sem $t)" ;; esac
  done
done)
resultado "$([ "$n_rec" -ge 7 ] && [ -z "$ruins" ]; echo $?)" \
  "Prefixo $PREFIXO e as 3 tags nos recursos" "$n_rec recursos${ruins:+; problemas: $ruins}"

# 7. Pergunta respondida no Athena, com custo medido
CONSULTA="SELECT p.nome_filial, t.semana_vencimento, sum(t.valor) AS total,
  sum(CASE WHEN t.estado = 'conciliado' THEN t.valor ELSE 0 END) AS conciliado,
  sum(CASE WHEN t.estado <> 'conciliado' THEN t.valor ELSE 0 END) AS pendente
FROM $DB.trusted_pagamentos t JOIN $DB.raw_pagadores p ON p.cnpj_pagador = t.cnpj_pagador
WHERE t.semana_vencimento BETWEEN date_trunc('week', current_date) AND date_add('week', 7, date_trunc('week', current_date))
GROUP BY 1, 2"

qid=$(aws athena start-query-execution --work-group "$WG" --query-string "$CONSULTA" \
  --query QueryExecutionId --output text 2>/dev/null)
estado=FAILED
if [ -n "$qid" ]; then
  for _ in $(seq 1 60); do
    estado=$(aws athena get-query-execution --query-execution-id "$qid" \
      --query 'QueryExecution.Status.State' --output text)
    case "$estado" in SUCCEEDED|FAILED|CANCELLED) break ;; esac
    sleep 1
  done
fi
if [ "$estado" = "SUCCEEDED" ]; then
  bytes=$(aws athena get-query-execution --query-execution-id "$qid" \
    --query 'QueryExecution.Statistics.DataScannedInBytes' --output text)
  linhas=$(aws athena get-query-results --query-execution-id "$qid" \
    --query 'length(ResultSet.Rows)' --output text | awk '{ s += $1 } END { print s }')
  linhas=$((${linhas:-1} - 1)) # soma das paginas, menos o cabecalho
  # US$ 5 por TB, minimo cobrado de 10 MB por consulta
  custo=$(awk -v b="$bytes" 'BEGIN { m = 10 * 1024 * 1024; if (b < m) b = m; printf "%.6f", b / 1e12 * 5 }')
  resultado "$([ "$linhas" -gt 0 ]; echo $?)" "Pergunta respondida no Athena" \
    "$linhas linhas, $bytes bytes escaneados, ~US\$ $custo"
else
  resultado 1 "Pergunta respondida no Athena" "estado=$estado; rodou sql/parte-1/01-carga-trusted.sql?"
fi

echo "== $falhas falha(s) =="
[ "$falhas" -eq 0 ]
