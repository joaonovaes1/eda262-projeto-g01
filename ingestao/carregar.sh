#!/usr/bin/env bash
# Carga idempotente de uma camada, por particao (semana de vencimento).
#
#   ingestao/carregar.sh trusted|refined AAAA-MM-DD AAAA-MM-DD
#
# trusted: raw -> trusted_pagamentos      (sql/parte-2/01-carga-trusted.sql)
# refined: trusted -> refined_contas_a_pagar (sql/parte-2/02-carga-refined.sql)
#
# Para cada semana do intervalo: apaga a pasta da particao no S3 e grava de novo.
# Rodar 2x o mesmo intervalo da o mesmo resultado (idempotente); um intervalo no
# passado e um backfill. Carga completa, nesta ordem:
#   ingestao/carregar.sh trusted 2025-01-01 2047-12-31
#   ingestao/carregar.sh refined 2025-01-01 2047-12-31
#
# O INSERT INTO do Athena grava no maximo 100 particoes por consulta: o
# intervalo e quebrado por ano (no maximo 53 semanas), so nos anos que tem dado.
# Requer AWS CLI v2 autenticada na conta do lake. Rodar da raiz do repo.
set -euo pipefail

WG="eda262-g01-wg"
DB="eda262_g01_lake"
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"

uso() { echo "uso: $0 trusted|refined AAAA-MM-DD AAAA-MM-DD   (semana de vencimento inicial e final)" >&2; exit 2; }
[ $# -eq 3 ] || uso
CAMADA="$1"; INI="$2"; FIM="$3"
case "$CAMADA" in
  (trusted)
    BUCKET="eda262-g01-lake-trusted"; PREFIXO="pagamentos"; TABELA="trusted_pagamentos"
    SQL="file://$RAIZ/sql/parte-2/01-carga-trusted.sql"
    RESUMO="count(DISTINCT semana_vencimento), count(*), count(DISTINCT id_pagamento), sum(valor)"
    ROTULOS="particoes|pagamentos|id_pagamento distintos|R\$" ;;
  (refined)
    BUCKET="eda262-g01-lake-refined"; PREFIXO="contas_a_pagar"; TABELA="refined_contas_a_pagar"
    SQL="file://$RAIZ/sql/parte-2/02-carga-refined.sql"
    RESUMO="count(DISTINCT semana_vencimento), count(*), sum(qtd_pagamentos), sum(valor_total)"
    ROTULOS="particoes|linhas|pagamentos|R\$" ;;
  (*) uso ;;
esac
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

# 1. anos que tem dado na camada de origem (evita 20 cargas vazias entre 2027 e 2046)
if [ "$CAMADA" = trusted ]; then
  # origem = raw: pergunta ao Athena (le o CSV de documentos, ~20 MB)
  qid=$(consulta "SELECT DISTINCT year(date_trunc('week', date_parse(vencimento, '%d/%m/%Y'))) FROM $DB.raw_documentos")
  anos=$(aws athena get-query-results --query-execution-id "$qid" --output text \
         --query 'ResultSet.Rows[1:].Data[0].VarCharValue' | tr '\t' '\n' | sort -n)
else
  # origem = trusted: os anos estao no nome das pastas das particoes (sem custo de Athena)
  anos=$(aws s3 ls "s3://eda262-g01-lake-trusted/pagamentos/" 2>/dev/null |
         awk '$1 == "PRE" {print substr($2, 19, 4)}' | sort -u || true)
fi
[ -n "$anos" ] || { echo "origem sem dado: carregou a camada anterior?" >&2; exit 1; }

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
qid=$(consulta "SELECT $RESUMO FROM $DB.$TABELA WHERE semana_vencimento BETWEEN DATE '$INI' AND DATE '$FIM'")
aws athena get-query-results --query-execution-id "$qid" --output text \
  --query 'ResultSet.Rows[1].Data[*].VarCharValue' |
  awk -F'\t' -v cab="resumo $CAMADA $INI a $FIM:" -v rot="$ROTULOS" '{
    split(rot, r, "|")
    printf "%s %s %s, %s %s, %s %s, %s %s\n", cab, $1, r[1], $2, r[2], $3, r[3], r[4], $4
  }'
