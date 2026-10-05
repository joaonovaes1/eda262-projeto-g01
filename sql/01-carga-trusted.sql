-- Carga da trusted: raw_documentos (1 linha = 1 documento) -> trusted_pagamentos (1 linha = 1 pagamento).
-- INSERT INTO acrescenta: antes de rodar de novo, esvaziar s3://eda262-g01-lake-trusted/pagamentos/.
INSERT INTO eda262_g01_lake.trusted_pagamentos
WITH docs AS (
    -- limpeza: CNPJ so digitos, valor BR -> decimal, datas tipadas
    SELECT
        tipo_documento,
        codigo,
        nullif(regexp_replace(cnpj_fornecedor, '[^0-9]', ''), '') AS cnpj_fornecedor,
        nome_fornecedor,
        regexp_replace(cnpj_pagador, '[^0-9]', '') AS cnpj_pagador,
        CAST(replace(replace(valor, '.', ''), ',', '.') AS decimal(12, 2)) AS valor,
        CAST(date_parse(vencimento, '%d/%m/%Y') AS date) AS vencimento,
        CAST(date_parse(recebido_em, '%Y-%m-%d %H:%i:%s') AS timestamp) AS recebido_em
    FROM eda262_g01_lake.raw_documentos
),
unicos AS (
    -- repetidos: mesmo codigo chegou em mais de um e-mail; fica 1 linha, com a contagem
    SELECT
        tipo_documento, codigo, cnpj_fornecedor, nome_fornecedor, cnpj_pagador, valor, vencimento,
        min(recebido_em) AS primeiro_recebido_em,
        count(*) AS qtd
    FROM docs
    GROUP BY 1, 2, 3, 4, 5, 6, 7
),
boletos AS (
    SELECT *, row_number() OVER (PARTITION BY cnpj_fornecedor, cnpj_pagador, valor ORDER BY vencimento, codigo) AS ordem
    FROM unicos
    WHERE tipo_documento = 'boleto'
),
notas AS (
    SELECT *, row_number() OVER (PARTITION BY cnpj_fornecedor, cnpj_pagador, valor ORDER BY vencimento, codigo) AS ordem
    FROM unicos
    WHERE tipo_documento IN ('nfe', 'nfse')
),
pares AS (
    -- nota <-> boleto por fornecedor + pagador + valor exato (ordem desempata valores iguais)
    SELECT
        b.codigo AS linha_digitavel,
        n.codigo AS chave_nota,
        coalesce(b.cnpj_pagador, n.cnpj_pagador) AS cnpj_pagador,
        coalesce(b.cnpj_fornecedor, n.cnpj_fornecedor) AS cnpj_fornecedor,
        coalesce(b.nome_fornecedor, n.nome_fornecedor) AS nome_fornecedor,
        coalesce(b.valor, n.valor) AS valor,
        coalesce(b.vencimento, n.vencimento) AS vencimento,
        coalesce(b.qtd, 0) + coalesce(n.qtd, 0) AS qtd,
        coalesce(least(b.primeiro_recebido_em, n.primeiro_recebido_em), b.primeiro_recebido_em, n.primeiro_recebido_em) AS primeiro_recebido_em
    FROM boletos b
    FULL OUTER JOIN notas n
        ON b.cnpj_fornecedor = n.cnpj_fornecedor
       AND b.cnpj_pagador = n.cnpj_pagador
       AND b.valor = n.valor
       AND b.ordem = n.ordem
),
fornecedores AS (
    SELECT regexp_replace(cnpj_fornecedor, '[^0-9]', '') AS cnpj_fornecedor, tem_pix = 'true' AS tem_pix, categoria
    FROM eda262_g01_lake.raw_fornecedores
),
pagamentos AS (
    SELECT
        p.*,
        f.categoria AS categoria_fornecedor,
        CASE
            WHEN p.linha_digitavel IS NOT NULL THEN 'boleto'
            WHEN f.tem_pix THEN 'pix'
        END AS forma_pagamento,
        CASE
            WHEN p.linha_digitavel IS NOT NULL AND p.chave_nota IS NOT NULL THEN 'conciliado'
            WHEN p.linha_digitavel IS NULL AND f.tem_pix THEN 'conciliado'
            WHEN p.linha_digitavel IS NULL THEN 'sem_boleto'
            ELSE 'sem_nota'
        END AS estado
    FROM pares p
    LEFT JOIN fornecedores f ON f.cnpj_fornecedor = p.cnpj_fornecedor
    UNION ALL
    -- arrecadacao (contas de consumo): sem nota e sem CNPJ do fornecedor, ja e conciliado
    SELECT
        codigo, NULL, cnpj_pagador, NULL, nome_fornecedor, valor, vencimento, qtd, primeiro_recebido_em,
        'utilidades', 'arrecadacao', 'conciliado'
    FROM unicos
    WHERE tipo_documento = 'arrecadacao'
)
SELECT
    coalesce(linha_digitavel, chave_nota) AS id_pagamento,
    linha_digitavel,
    chave_nota,
    forma_pagamento,
    cnpj_pagador,
    cnpj_fornecedor,
    nome_fornecedor,
    categoria_fornecedor,
    valor,
    vencimento,
    CAST(date_trunc('week', vencimento) AS date) AS semana_vencimento,
    -- vencimento mais de 1 ano depois do recebimento = erro de leitura (ex.: 2047)
    CASE
        WHEN vencimento > date_add('year', 1, CAST(primeiro_recebido_em AS date)) THEN 'precisa_conferencia'
        ELSE estado
    END AS estado,
    CAST(qtd AS integer) AS qtd_documentos,
    primeiro_recebido_em
FROM pagamentos
