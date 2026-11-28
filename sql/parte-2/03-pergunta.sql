-- Pergunta: quanto cada filial tem a pagar por semana de vencimento, quanto disso
-- esta conciliado vs pendente, e em qual perfil de fornecedor a pendencia se concentra?
-- Todas leem a refined e filtram pela particao (semana_vencimento).
-- Meta de custo: a consulta de 1 semana (A) le no maximo 102.400 bytes (100 KB).

-- A. Por filial, 1 semana (a da meta de custo)
SELECT
    nome_empresa,
    nome_filial,
    sum(valor_total) AS total,
    sum(CASE WHEN situacao = 'conciliado' THEN valor_total ELSE 0 END) AS conciliado,
    sum(CASE WHEN situacao = 'pendente' THEN valor_total ELSE 0 END) AS pendente,
    round(100.0 * sum(CASE WHEN situacao = 'pendente' THEN valor_total ELSE 0 END) / sum(valor_total), 1) AS pct_pendente
FROM eda262_g01_lake.refined_contas_a_pagar
WHERE semana_vencimento = date_trunc('week', current_date)
GROUP BY 1, 2
ORDER BY pct_pendente DESC;

-- B. Por empresa, proximas 8 semanas
SELECT
    semana_vencimento,
    nome_empresa,
    sum(valor_total) AS total,
    sum(CASE WHEN situacao = 'pendente' THEN valor_total ELSE 0 END) AS pendente,
    round(100.0 * sum(CASE WHEN situacao = 'pendente' THEN valor_total ELSE 0 END) / sum(valor_total), 1) AS pct_pendente
FROM eda262_g01_lake.refined_contas_a_pagar
WHERE semana_vencimento BETWEEN date_trunc('week', current_date) AND date_add('week', 7, date_trunc('week', current_date))
GROUP BY 1, 2
ORDER BY 1, 2;

-- C. Por perfil do fornecedor, proximas 8 semanas
SELECT
    categoria_fornecedor,
    sum(qtd_pagamentos) AS pagamentos,
    sum(valor_total) AS total,
    round(100.0 * sum(CASE WHEN situacao = 'pendente' THEN valor_total ELSE 0 END) / sum(valor_total), 1) AS pct_pendente
FROM eda262_g01_lake.refined_contas_a_pagar
WHERE semana_vencimento BETWEEN date_trunc('week', current_date) AND date_add('week', 7, date_trunc('week', current_date))
GROUP BY 1
ORDER BY pct_pendente DESC;
