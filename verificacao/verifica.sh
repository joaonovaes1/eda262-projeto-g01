#!/usr/bin/env bash
# Verificacao da Parte 2 (AV2): imprime PASSA/FALHA por criterio do guia.
#
# Uso (da raiz do repo, com o AWS CLI autenticado na conta do projeto):
#   ./verificacao/verifica.sh            depois do deploy e da carga (trusted e refined)
#   ./verificacao/verifica.sh --destroy  depois do destroy: confere que nada sobrou
#
# O criterio de idempotencia recarrega a refined de 1 semana duas vezes
# (ingestao/carregar.sh): regrava os mesmos dados, nada muda no lake.
# A verificacao da Parte 1 esta na tag av1-entrega.
#
# Precisa so do AWS CLI v2 (sem jq), bash 3.2+. Sai com codigo 1 se algum criterio falhar.

set -u

export AWS_DEFAULT_REGION=us-east-1
export AWS_PAGER=""

PREFIXO=eda262-g01
DB=eda262_g01_lake
WG=eda262-g01-wg
LOCK=eda262-g01-tflock
STATE_BUCKET=eda262-g01-tfstate
STATE_KEY="env:/av2/parte-2/terraform.tfstate"
BUCKETS_LAKE="$PREFIXO-lake-raw $PREFIXO-lake-trusted $PREFIXO-lake-refined $PREFIXO-lake-athena-results"
PAPEIS="$PREFIXO-analista $PREFIXO-engenheiro"
SEMANA=2026-11-23      # semana de referencia (fixa, para o resultado ser reprodutivel)
META_BYTES=102400      # meta de custo: pergunta de 1 semana na refined (ver DECISOES.md)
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

# US$ 5 por TB, minimo cobrado de 10 MB por consulta
custo() { awk -v b="$1" 'BEGIN { m = 10 * 1024 * 1024; if (b < m) b = m; printf "%.6f", b / 1e12 * 5 }'; }

# roda uma consulta no workgroup e espera.
# Imprime: qid<TAB>estado<TAB>bytes<TAB>motivo
roda() {
  local qid estado i
  qid=$(aws athena start-query-execution --work-group "$WG" --query-string "$1" \
    --query QueryExecutionId --output text 2>/dev/null)
  if [ -z "$qid" ]; then
    printf -- '-\tFAILED\t0\tnao iniciou\n'
    return
  fi
  for i in $(seq 1 120); do
    estado=$(aws athena get-query-execution --query-execution-id "$qid" \
      --query 'QueryExecution.Status.State' --output text)
    case "$estado" in (QUEUED|RUNNING) sleep 1 ;; (*) break ;; esac
  done
  printf '%s\t' "$qid"
  aws athena get-query-execution --query-execution-id "$qid" \
    --query 'QueryExecution.[Status.State,Statistics.DataScannedInBytes,Status.StateChangeReason]' --output text
}

# primeira linha de dados do resultado, separada por TAB
linha1() {
  aws athena get-query-results --query-execution-id "$1" --max-items 2 \
    --query 'ResultSet.Rows[1].Data[*].VarCharValue' --output text | head -1
}

# roda uma consulta vestindo um papel (sts assume-role); mesma saida de roda()
roda_como() { # $1 = papel (analista|engenheiro), $2 = sql
  local creds
  creds=$(aws sts assume-role --role-arn "arn:aws:iam::$CONTA:role/$PREFIXO-$1" \
    --role-session-name verifica --query 'Credentials.[AccessKeyId,SecretAccessKey,SessionToken]' \
    --output text 2>/dev/null)
  if [ -z "$creds" ]; then
    printf -- '-\tFAILED\t0\tassume-role falhou\n'
    return
  fi
  (
    set -- $creds
    unset AWS_PROFILE
    export AWS_ACCESS_KEY_ID="$1" AWS_SECRET_ACCESS_KEY="$2" AWS_SESSION_TOKEN="$3"
    roda "$SQL_PAPEL"
  )
}

# --- modo destroy: nada pode ter sobrado ------------------------------------
if [ "${1:-}" = "--destroy" ]; then
  echo "== Verificacao pos-destroy (Parte 2) =="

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

  sobrou=""
  for p in $PAPEIS; do
    aws iam get-role --role-name "$p" >/dev/null 2>&1 && sobrou="$sobrou $p"
  done
  resultado "$([ -z "$sobrou" ]; echo $?)" "Papeis do Lake Formation removidos (e suas permissoes)" "${sobrou:+sobrou:$sobrou}"

  # a API de tags pode levar alguns minutos para esquecer recursos apagados
  restantes=$(aws resourcegroupstaggingapi get-resources --tag-filters Key=grupo,Values=g01 \
    --query 'ResourceTagMappingList[].ResourceARN' --output text 2>/dev/null)
  resultado "$([ -z "$restantes" ]; echo $?)" "Nenhum recurso com a tag grupo=g01" "${restantes:+$restantes}"

  echo "== $falhas falha(s) =="
  [ "$falhas" -eq 0 ]
  exit $?
fi

echo "== Verificacao da Parte 2 =="
CONTA=$(aws sts get-caller-identity --query Account --output text 2>/dev/null)

# --- Infraestrutura ---------------------------------------------------------

# 1. Buckets por camada, Glue database e workgroup com limite
faltando=""
for b in $BUCKETS_LAKE; do
  bucket_existe "$b" || faltando="$faltando $b"
done
resultado "$([ -z "$faltando" ]; echo $?)" "Buckets do lake (raw, trusted, refined, athena-results)" "${faltando:+faltando:$faltando}"

aws glue get-database --name "$DB" >/dev/null 2>&1
resultado $? "Glue database $DB"

limite=$(aws athena get-work-group --work-group "$WG" \
  --query 'WorkGroup.Configuration.BytesScannedCutoffPerQuery' --output text 2>/dev/null)
imposto=$(aws athena get-work-group --work-group "$WG" \
  --query 'WorkGroup.Configuration.EnforceWorkGroupConfiguration' --output text 2>/dev/null)
resultado "$([ "$imposto" = "True" ] && [ "$limite" != "None" ] && [ -n "$limite" ]; echo $?)" \
  "Workgroup $WG com limite de bytes por consulta" "limite=$limite bytes"

# 2. Stack em modulo, backend remoto (S3 + DynamoDB) e workspace av2
grep -q 'source *= *"../modules/lake"' "$RAIZ/parte-2/main.tf" 2>/dev/null
resultado $? "Stack em modulo (parte-2 chama modules/lake)"

bucket_existe "$STATE_BUCKET" && aws dynamodb describe-table --table-name "$LOCK" >/dev/null 2>&1
resultado $? "Backend remoto: bucket $STATE_BUCKET + lock DynamoDB $LOCK"

aws s3api head-object --bucket "$STATE_BUCKET" --key "$STATE_KEY" >/dev/null 2>&1
resultado $? "Workspace av2: state em s3://$STATE_BUCKET/$STATE_KEY"

# 3. Schema declarado no IaC, nao inferido por Crawler
n_tf=$(cat "$RAIZ"/parte-2/*.tf | grep -c 'resource "aws_glue_catalog_table"')
n_glue=$(aws glue get-tables --database-name "$DB" --query 'length(TableList)' --output text 2>/dev/null)
n_crawler=$(aws glue get-crawlers --query "length(Crawlers[?DatabaseName=='$DB'])" --output text 2>/dev/null)
resultado "$([ "$n_tf" -ge 5 ] && [ "$n_glue" = "$n_tf" ] && [ "$n_crawler" = "0" ]; echo $?)" \
  "Schema no Terraform, sem Crawler" "tabelas no .tf=$n_tf, no Glue=$n_glue, crawlers=$n_crawler"

# 4. Dados na raw
n_csv=$(aws s3 ls "s3://$PREFIXO-lake-raw/" --recursive 2>/dev/null | grep -c '\.csv$')
resultado "$([ "$n_csv" -eq 3 ]; echo $?)" "Raw com os 3 CSVs (documentos, fornecedores, pagadores)" "$n_csv arquivo(s)"

# 5. Prefixo e as tres tags nos recursos (a API de tags nao lista papeis IAM: conferidos a parte)
recursos=$(aws resourcegroupstaggingapi get-resources --tag-filters Key=grupo,Values=g01 \
  --query 'ResourceTagMappingList[].[ResourceARN, join(`,`, Tags[].join(`=`, [Key, Value]))]' --output text 2>/dev/null)
for p in $PAPEIS; do
  tags=$(aws iam list-role-tags --role-name "$p" --query 'join(`,`, Tags[].join(`=`, [Key, Value]))' --output text 2>/dev/null)
  recursos=$(printf '%s\n%s\t%s' "$recursos" "arn:aws:iam::$CONTA:role/$p" "$tags")
done
n_rec=$(echo "$recursos" | grep -c .)
ruins=$(echo "$recursos" | while IFS=$'\t' read -r arn tags; do
  [ -z "$arn" ] && continue
  case "$arn" in (*eda262-g01*|*eda262_g01*) ;; (*) echo "$arn(prefixo)"; continue ;; esac
  for t in turma=eda262 grupo=g01 projeto=engenharia-de-dados; do
    case ",$tags," in (*",$t,"*) ;; (*) echo "$arn(sem $t)" ;; esac
  done
done)
resultado "$([ "$n_rec" -ge 10 ] && [ -z "$ruins" ]; echo $?)" \
  "Prefixo $PREFIXO e as 3 tags nos recursos" "$n_rec recursos${ruins:+; problemas: $ruins}"

# --- Parquet particionado e meta de custo -----------------------------------

# 6. trusted e refined em Parquet, particionadas por semana_vencimento
for t in trusted_pagamentos refined_contas_a_pagar; do
  info=$(aws glue get-table --database-name "$DB" --name "$t" \
    --query 'Table.[StorageDescriptor.SerdeInfo.SerializationLibrary, PartitionKeys[0].Name]' --output text 2>/dev/null)
  n_part=$(aws glue get-partitions --database-name "$DB" --table-name "$t" \
    --query 'length(Partitions)' --output text 2>/dev/null | awk '{ s += $1 } END { print s + 0 }')
  resultado "$(echo "$info" | grep -qi parquet && echo "$info" | grep -q semana_vencimento && [ "$n_part" -gt 0 ]; echo $?)" \
    "$t em Parquet, particionada por semana_vencimento" "$n_part particoes"
done

# 7. Meta de custo: a pergunta de 1 semana na refined le no maximo META_BYTES
PERGUNTA="SELECT nome_empresa, nome_filial, sum(valor_total) AS total,
  sum(CASE WHEN situacao = 'pendente' THEN valor_total ELSE 0 END) AS pendente
FROM $DB.refined_contas_a_pagar WHERE semana_vencimento = DATE '$SEMANA' GROUP BY 1, 2"
IFS=$'\t' read -r qid estado bytes _ <<< "$(roda "$PERGUNTA")"
resultado "$([ "$estado" = SUCCEEDED ] && [ "$bytes" -le "$META_BYTES" ]; echo $?)" \
  "Meta de custo: pergunta da semana $SEMANA na refined <= $META_BYTES bytes" \
  "estado=$estado, $bytes bytes, ~US\$ $(custo "${bytes:-0}")"

# --- Qualidade e idempotencia -----------------------------------------------

# 8. Unicidade: 1 linha por pagamento na trusted
IFS=$'\t' read -r qid estado bytes _ <<< "$(roda "SELECT count(*), count(DISTINCT id_pagamento) FROM $DB.trusted_pagamentos")"
IFS=$'\t' read -r linhas distintos <<< "$([ "$estado" = SUCCEEDED ] && linha1 "$qid")"
resultado "$([ -n "${linhas:-}" ] && [ "$linhas" = "$distintos" ]; echo $?)" \
  "Unicidade: linhas da trusted = id_pagamento distintos" "${linhas:-?} linhas, ${distintos:-?} distintos"

# 9. refined bate com a trusted (mesmos pagamentos e mesmo total em R$)
IFS=$'\t' read -r qid estado bytes _ <<< "$(roda "SELECT t.n, t.v, r.n, r.v FROM
  (SELECT count(*) AS n, sum(valor) AS v FROM $DB.trusted_pagamentos) t CROSS JOIN
  (SELECT sum(qtd_pagamentos) AS n, sum(valor_total) AS v FROM $DB.refined_contas_a_pagar) r")"
IFS=$'\t' read -r tn tv rn rv <<< "$([ "$estado" = SUCCEEDED ] && linha1 "$qid")"
resultado "$([ -n "${tn:-}" ] && [ "$tn" = "$rn" ] && [ "$tv" = "$rv" ]; echo $?)" \
  "refined = trusted (pagamentos e R\$)" "trusted ${tn:-?} / R\$ ${tv:-?}; refined ${rn:-?} / R\$ ${rv:-?}"

# 10. Idempotencia: recarregar a mesma semana 2x da o mesmo resumo
r1=$("$RAIZ/ingestao/carregar.sh" refined "$SEMANA" "$SEMANA" 2>/dev/null | tail -1)
r2=$("$RAIZ/ingestao/carregar.sh" refined "$SEMANA" "$SEMANA" 2>/dev/null | tail -1)
resultado "$([ -n "$r1" ] && [ "$r1" = "$r2" ] && echo "$r1" | grep -q resumo; echo $?)" \
  "Carga idempotente: refined da semana $SEMANA recarregada 2x" "${r2:-sem resumo}"

# --- Permissao por camada (Lake Formation) -----------------------------------

# 11. Nenhuma permissao aberta a todo IAM (IAM_ALLOWED_PRINCIPALS) no database ou nas tabelas
abertas=""
aws lakeformation list-permissions --resource "{\"Database\":{\"Name\":\"$DB\"}}" \
  --query 'PrincipalResourcePermissions[].Principal.DataLakePrincipalIdentifier' --output text 2>/dev/null |
  grep -q IAM_ALLOWED_PRINCIPALS && abertas="$abertas database"
for t in raw_documentos raw_fornecedores raw_pagadores trusted_pagamentos refined_contas_a_pagar; do
  aws lakeformation list-permissions --resource "{\"Table\":{\"DatabaseName\":\"$DB\",\"Name\":\"$t\"}}" \
    --query 'PrincipalResourcePermissions[].Principal.DataLakePrincipalIdentifier' --output text 2>/dev/null |
    grep -q IAM_ALLOWED_PRINCIPALS && abertas="$abertas $t"
done
resultado "$([ -z "$abertas" ]; echo $?)" "Lake Formation controla o acesso (sem IAM_ALLOWED_PRINCIPALS)" "${abertas:+abertos:$abertas}"

# 12. Analista le a refined
SQL_PAPEL="SELECT count(*) FROM $DB.refined_contas_a_pagar WHERE semana_vencimento = DATE '$SEMANA'"
IFS=$'\t' read -r qid estado bytes motivo <<< "$(roda_como analista)"
resultado "$([ "$estado" = SUCCEEDED ]; echo $?)" "Papel analista le a refined" "estado=$estado"

# 13. Analista NAO le a raw (para ele a tabela nem aparece no catalogo)
SQL_PAPEL="SELECT canal FROM $DB.raw_documentos LIMIT 1"
IFS=$'\t' read -r qid estado bytes motivo <<< "$(roda_como analista)"
resultado "$([ "$estado" = FAILED ] && echo "$motivo" | grep -Eqi 'not found|does not exist|permission|denied'; echo $?)" \
  "Papel analista negado na raw" "estado=$estado: ${motivo:-}"

# 14. Engenheiro le a trusted (contraprova: a trava e do papel, nao da tabela)
SQL_PAPEL="SELECT count(*) FROM $DB.trusted_pagamentos WHERE semana_vencimento = DATE '$SEMANA'"
IFS=$'\t' read -r qid estado bytes motivo <<< "$(roda_como engenheiro)"
resultado "$([ "$estado" = SUCCEEDED ]; echo $?)" "Papel engenheiro le a trusted" "estado=$estado"

# --- Por que a engenharia e necessaria ---------------------------------------

# 15. A mesma semana somada direto na raw erra o total (repetidos + boleto e nota do mesmo pagamento)
RAW_SQL="SELECT sum(CAST(replace(replace(valor, '.', ''), ',', '.') AS decimal(15, 2)))
FROM $DB.raw_documentos
WHERE date_trunc('week', CAST(date_parse(vencimento, '%d/%m/%Y') AS date)) = DATE '$SEMANA'"
IFS=$'\t' read -r qid estado bytes_raw _ <<< "$(roda "$RAW_SQL")"
v_raw=$([ "$estado" = SUCCEEDED ] && linha1 "$qid")
IFS=$'\t' read -r qid estado _ _ <<< "$(roda "SELECT sum(valor_total) FROM $DB.refined_contas_a_pagar WHERE semana_vencimento = DATE '$SEMANA'")"
v_ref=$([ "$estado" = SUCCEEDED ] && linha1 "$qid")
erro=$(awk -v r="${v_raw:-0}" -v f="${v_ref:-0}" 'BEGIN { if (f > 0) printf "R$ %.2f a mais (+%.1f%%)", r - f, 100 * (r - f) / f }')
resultado "$([ -n "$v_raw" ] && [ -n "$v_ref" ] && awk -v r="$v_raw" -v f="$v_ref" 'BEGIN { exit !(r > f) }'; echo $?)" \
  "Raw sem tratamento superestima a semana $SEMANA" \
  "raw R\$ ${v_raw:-?} ($bytes_raw bytes) vs refined R\$ ${v_ref:-?}: ${erro:-?}"

echo "== $falhas falha(s) =="
[ "$falhas" -eq 0 ]
