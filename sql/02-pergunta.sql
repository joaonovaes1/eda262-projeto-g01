-- Pergunta: quanto cada filial (CNPJ pagador) tem a pagar por semana de vencimento,
-- e quanto disso esta conciliado vs pendente? Janela: as proximas 8 semanas.
-- Pendente = todo estado diferente de 'conciliado'.

-- 1) Por filial e semana
SELECT
    p.nome_filial,
    t.semana_vencimento,
    count(*) AS pagamentos,
    sum(t.valor) AS total,
    sum(CASE WHEN t.estado = 'conciliado' THEN t.valor ELSE 0 END) AS conciliado,
    sum(CASE WHEN t.estado <> 'conciliado' THEN t.valor ELSE 0 END) AS pendente
FROM eda262_g01_lake.trusted_pagamentos t
JOIN eda262_g01_lake.raw_pagadores p ON p.cnpj_pagador = t.cnpj_pagador
WHERE t.semana_vencimento BETWEEN date_trunc('week', current_date) AND date_add('week', 7, date_trunc('week', current_date))
GROUP BY 1, 2
ORDER BY 1, 2;

-- 2) Por empresa (raiz do CNPJ = 8 primeiros digitos, igual na matriz e nas filiais) e semana
SELECT
    substr(t.cnpj_pagador, 1, 8) AS raiz_cnpj,
    split_part(p.nome_filial, ' - ', 1) AS empresa,
    t.semana_vencimento,
    count(*) AS pagamentos,
    sum(t.valor) AS total,
    sum(CASE WHEN t.estado = 'conciliado' THEN t.valor ELSE 0 END) AS conciliado,
    sum(CASE WHEN t.estado <> 'conciliado' THEN t.valor ELSE 0 END) AS pendente
FROM eda262_g01_lake.trusted_pagamentos t
JOIN eda262_g01_lake.raw_pagadores p ON p.cnpj_pagador = t.cnpj_pagador
WHERE t.semana_vencimento BETWEEN date_trunc('week', current_date) AND date_add('week', 7, date_trunc('week', current_date))
GROUP BY 1, 2, 3
ORDER BY 1, 3;

-- 3) Por categoria de fornecedor (perfil): onde esta o pendente nas proximas 8 semanas
SELECT
    t.categoria_fornecedor,
    count(*) AS pagamentos,
    sum(t.valor) AS total,
    sum(CASE WHEN t.estado <> 'conciliado' THEN t.valor ELSE 0 END) AS pendente,
    round(100.0 * sum(CASE WHEN t.estado <> 'conciliado' THEN t.valor ELSE 0 END) / sum(t.valor), 1) AS pct_pendente
FROM eda262_g01_lake.trusted_pagamentos t
WHERE t.semana_vencimento BETWEEN date_trunc('week', current_date) AND date_add('week', 7, date_trunc('week', current_date))
GROUP BY 1
ORDER BY pendente DESC;
