-- Carga da trusted: raw_documentos (1 linha = 1 documento) -> trusted_pagamentos (1 linha = 1 pagamento).
-- Grava so as semanas de vencimento entre os 2 parametros (?, ?), no formato 'AAAA-MM-DD'.
-- Nao rodar direto: ingestao/carregar-trusted.sh apaga as particoes do intervalo antes,
-- e e isso que torna a carga idempotente (o INSERT INTO so acrescenta).
-- O casamento nota <-> boleto le a raw inteira; so a gravacao e filtrada pela semana.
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
        CAST(date_parse(recebido_em, '%Y-%m-%d %H:%i:%s') AS timestamp) AS recebido_em,
        canal
    FROM eda262_g01_lake.raw_documentos
),
unicos AS (
    -- repetidos: mesmo codigo chegou mais de uma vez (outro canal ou outra mensagem);
    -- fica 1 linha, com a contagem e o canal do primeiro recebimento
    SELECT
        tipo_documento, codigo, cnpj_fornecedor, nome_fornecedor, cnpj_pagador, valor, vencimento,
        min(recebido_em) AS primeiro_recebido_em,
        min_by(canal, recebido_em) AS canal_entrada,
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
        coalesce(least(b.primeiro_recebido_em, n.primeiro_recebido_em), b.primeiro_recebido_em, n.primeiro_recebido_em) AS primeiro_recebido_em,
        -- canal do documento que chegou primeiro (boleto ou nota)
        CASE
            WHEN n.primeiro_recebido_em IS NULL OR b.primeiro_recebido_em <= n.primeiro_recebido_em THEN b.canal_entrada
            ELSE n.canal_entrada
        END AS canal_entrada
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
        codigo, NULL, cnpj_pagador, NULL, nome_fornecedor, valor, vencimento, qtd, primeiro_recebido_em, canal_entrada,
        'utilidades', 'arrecadacao', 'conciliado'
    FROM unicos
    WHERE tipo_documento = 'arrecadacao'
),
resultado AS (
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
    -- vencimento mais de 1 ano depois do recebimento = erro de leitura (ex.: 2047)
    CASE
        WHEN vencimento > date_add('year', 1, CAST(primeiro_recebido_em AS date)) THEN 'precisa_conferencia'
        ELSE estado
    END AS estado,
    CAST(qtd AS integer) AS qtd_documentos,
    primeiro_recebido_em,
    canal_entrada,
    -- coluna de particao: sempre a ultima do SELECT
    CAST(date_trunc('week', vencimento) AS date) AS semana_vencimento
FROM pagamentos
)
SELECT *
FROM resultado
WHERE semana_vencimento BETWEEN CAST(? AS date) AND CAST(? AS date)
