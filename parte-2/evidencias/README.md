# Evidencias da Parte 2 (AV2)

Saidas reais das execucoes no lake da Parte 2 (us-east-1, workgroup `eda262-g01-wg`), copiadas do terminal. As evidencias da Parte 1 estao em `verificacao/evidencias/av1/`.

| Arquivo | O que prova | Data |
|---|---|---|
| [`consulta-com-custo.txt`](consulta-com-custo.txt) | A pergunta respondida no Athena, com bytes escaneados: **1.282 bytes na consulta de 1 semana (meta: 102.400)**; 5.606 e 7.041 nas de 8 semanas | 28/11/2026 |
| [`cargas-idempotencia-backfill.txt`](cargas-idempotencia-backfill.txt) | Carga completa (unicidade 50.720 = 50.720), mesma semana 2x com o mesmo resumo (485 = 485), backfill de marco/2025 sem alterar o total, refined = trusted | 28/11/2026 |
| [`lake-formation.txt`](lake-formation.txt) | Apply da permissao por camada (12 recursos) e a prova com os papeis: analista le a refined, nao ve a raw e leva AccessDenied no S3; engenheiro le a raw | 01/12/2026 |
| [`erro-da-raw.txt`](erro-da-raw.txt) | Somar direto na raw da R$ 818,5 mi contra R$ 487,2 mi corretos (+68%): repetidos e boleto + nota contados em dobro. Medido localmente no mesmo CSV da raw | 01/12/2026 |

## O que falta

A saida do `verificacao/verifica.sh` da Parte 2 (apos o deploy e com `--destroy`) **nao esta aqui**: o acesso do usuario do grupo a conta da disciplina foi cortado em 01/12/2026, antes do ciclo final. O script esta no repositorio e roda numa conta nova seguindo o `README.md` da raiz.
