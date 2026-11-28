#!/usr/bin/env bash
# Carga idempotente da trusted, por particao (semana de vencimento).
#
#   ingestao/carregar-trusted.sh AAAA-MM-DD AAAA-MM-DD
#
# Para cada semana do intervalo: apaga a pasta da particao no S3 e grava de novo
# com sql/parte-2/01-carga-trusted.sql. Rodar 2x o mesmo intervalo da o mesmo
# resultado (idempotente); um intervalo no passado e um backfill.
# Carga completa: ingestao/carregar-trusted.sh 2025-01-01 2047-12-31
#
# O INSERT INTO do Athena grava no maximo 100 particoes por consulta: o
# intervalo e quebrado por ano (no maximo 53 semanas), so nos anos que tem dado.
# Requer AWS CLI v2 autenticada na conta do lake. Rodar da raiz do repo.
set -euo pipefail

WG="eda262-g01-wg"
DB="eda262_g01_lake"
BUCKET="eda262-g01-lake-trusted"
PREFIXO="pagamentos"
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
SQL="file://$RAIZ/sql/parte-2/01-carga-trusted.sql"

uso() { echo "uso: $0 AAAA-MM-DD AAAA-MM-DD   (semana de vencimento inicial e final)" >&2; exit 2; }
[ $# -eq 2 ] || uso
INI="$1"; FIM="$2"
for d in "$INI" "$FIM"; do
  [[ "$d" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || uso
done
[[ ! "$INI" > "$FIM" ]] || { echo "inicio depois do fim" >&2; exit 2; }

# roda uma consulta no workgroup e espera; imprime o QueryExecutionId
consulta() {
  # (o set -e nao vale dentro de $( ): cada falha e checada com || exit)
  local qid estado
  qid=$(aws athena start-query-execution --work-group "$WG" --query-string "$@" \
        --query QueryExecutionId --output text) || exit 1
  [ -n "$qid" ] || exit 1
  while :; do
    estado=$(aws athena get-query-execution --query-execution-id "$qid" \
             --query QueryExecution.Status.State --output text) || exit 1
    case "$estado" in
      (QUEUED|RUNNING) sleep 2 ;;
      (SUCCEEDED) break ;;
      (*) echo "consulta $qid: $estado" >&2
          aws athena get-query-execution --query-execution-id "$qid" \
            --query QueryExecution.Status.StateChangeReason --output text >&2
          exit 1 ;;
    esac
  done
  echo "$qid"
}

bytes() {
  aws athena get-query-execution --query-execution-id "$1" \
    --query QueryExecution.Statistics.DataScannedInBytes --output text
}

# 1. anos de semana de vencimento que existem na raw (evita 20 cargas vazias entre 2027 e 2046)
qid=$(consulta "SELECT DISTINCT year(date_trunc('week', date_parse(vencimento, '%d/%m/%Y'))) FROM $DB.raw_documentos")
anos=$(aws athena get-query-results --query-execution-id "$qid" --output text \
       --query 'ResultSet.Rows[1:].Data[0].VarCharValue' | tr '\t' '\n' | sort -n)
[ -n "$anos" ] || { echo "raw sem documentos: rodou o gerador e o apply?" >&2; exit 1; }

# 2. por ano: apaga as particoes do intervalo e grava de novo
for ano in $anos; do
  ini="$ano-01-01"; fim="$ano-12-31"
  [[ "$INI" > "$ini" ]] && ini="$INI"
  [[ "$FIM" < "$fim" ]] && fim="$FIM"
  [[ "$ini" > "$fim" ]] && continue

  apagadas=0
  for pasta in $(aws s3 ls "s3://$BUCKET/$PREFIXO/" 2>/dev/null | awk '$1 == "PRE" {print $2}' || true); do
    semana="${pasta#semana_vencimento=}"; semana="${semana%/}"
    if [[ ! "$semana" < "$ini" && ! "$semana" > "$fim" ]]; then
      aws s3 rm "s3://$BUCKET/$PREFIXO/$pasta" --recursive --quiet
      apagadas=$((apagadas + 1))
    fi
  done

  qid=$(consulta "$SQL" --execution-parameters "'$ini'" "'$fim'")
  echo "$ini a $fim: $apagadas particao(oes) apagada(s), carga lida $(bytes "$qid") bytes"
done

# 3. resumo do intervalo: o mesmo numero a cada execucao = idempotente
qid=$(consulta "SELECT count(DISTINCT semana_vencimento), count(*), count(DISTINCT id_pagamento), sum(valor)
  FROM $DB.trusted_pagamentos
  WHERE semana_vencimento BETWEEN DATE '$INI' AND DATE '$FIM'")
aws athena get-query-results --query-execution-id "$qid" --output text \
  --query 'ResultSet.Rows[1].Data[*].VarCharValue' |
  awk -F'\t' '{printf "resumo %s a %s: %s particoes, %s pagamentos, %s id_pagamento distintos, R$ %s\n", ini, fim, $1, $2, $3, $4}' ini="$INI" fim="$FIM"
