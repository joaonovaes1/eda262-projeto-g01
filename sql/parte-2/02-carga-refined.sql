-- Carga da refined: trusted_pagamentos (1 linha = 1 pagamento) -> refined_contas_a_pagar
-- (1 linha = filial x semana x categoria x estado), com filial e empresa.
-- Grava so as semanas entre os 2 parametros (?, ?), no formato 'AAAA-MM-DD'.
-- Nao rodar direto: ingestao/carregar.sh refined apaga as particoes do intervalo antes.
-- Le so as particoes da trusted no intervalo (filtro na coluna de particao).
INSERT INTO eda262_g01_lake.refined_contas_a_pagar
WITH filiais AS (
    -- nome_filial vem como "Empresa - Filial": a empresa e o que vem antes do " - "
    SELECT
        regexp_replace(cnpj_pagador, '[^0-9]', '') AS cnpj_filial,
        nome_filial,
        split_part(nome_filial, ' - ', 1) AS nome_empresa
    FROM eda262_g01_lake.raw_pagadores
)
SELECT
    substr(t.cnpj_pagador, 1, 8) AS cnpj_empresa,
    f.nome_empresa,
    t.cnpj_pagador AS cnpj_filial,
    f.nome_filial,
    t.categoria_fornecedor,
    t.estado,
    CASE WHEN t.estado = 'conciliado' THEN 'conciliado' ELSE 'pendente' END AS situacao,
    CAST(count(*) AS integer) AS qtd_pagamentos,
    CAST(sum(t.valor) AS decimal(15, 2)) AS valor_total,
    -- coluna de particao: sempre a ultima do SELECT
    t.semana_vencimento
FROM eda262_g01_lake.trusted_pagamentos t
LEFT JOIN filiais f ON f.cnpj_filial = t.cnpj_pagador
WHERE t.semana_vencimento BETWEEN CAST(? AS date) AND CAST(? AS date)
GROUP BY 1, 2, 3, 4, 5, 6, 7, 10
