"""Gerador sintetico da camada raw do conformFin.

Simula o que chega pelos canais de entrada (e-mail, WhatsApp, portal e DDA:
boletos, notas e contas de consumo) e os dois cadastros (fornecedores e
pagadores). Escreve 3 CSVs na ordem exata das colunas
das tabelas raw do Glue (OpenCSVSerde le por posicao).

Uso: python3 gerador/gerar.py [--pagamentos 50000] [--semente 42] [--saida dados/raw]
So usa a biblioteca padrao.
"""

import argparse
import csv
import random
from datetime import date, datetime, timedelta
from pathlib import Path

INICIO = date(2025, 1, 6)  # primeira segunda-feira do periodo
FIM = date(2026, 12, 28)

COLUNAS_DOCUMENTOS = [
    "id_documento", "id_mensagem", "recebido_em", "tipo_documento", "codigo",
    "numero_documento", "valor", "vencimento", "data_emissao",
    "cnpj_fornecedor", "nome_fornecedor", "cnpj_pagador", "canal",
]
COLUNAS_FORNECEDORES = ["cnpj_fornecedor", "nome_fornecedor", "tem_pix", "categoria"]
COLUNAS_PAGADORES = ["cnpj_pagador", "nome_filial"]

# categoria -> (tipo de nota, faixa de valor em reais, pesos dos cenarios)
# pesos = [boleto_e_nota, so_boleto, so_nota]: cada perfil de fornecedor tem
# uma taxa de pendencia diferente (ex.: manutencao costuma mandar so o boleto)
CATEGORIAS = {
    "material": ("nfe", (150, 9000), [88, 7, 5]),
    "limpeza": ("nfse", (800, 6000), [75, 10, 15]),
    "seguranca": ("nfse", (3000, 25000), [70, 12, 18]),
    "tecnologia": ("nfse", (500, 15000), [60, 15, 25]),
    "consultoria": ("nfse", (2000, 40000), [50, 25, 25]),
    "manutencao": ("nfse", (300, 12000), [40, 25, 35]),
}
NOMES = ["Alfa", "Brisa", "Capibaribe", "Delta", "Estrela", "Farol", "Guararapes",
         "Horizonte", "Ipojuca", "Jangada", "Litoral", "Mangue", "Nordeste",
         "Oceano", "Prata", "Recife", "Sol", "Tropical", "Uniao", "Vale"]
SUFIXOS = ["Ltda", "ME", "EIRELI", "S.A.", "Servicos Ltda"]

# concessionarias pagas por boleto de arrecadacao (sem CNPJ no codigo)
CONCESSIONARIAS = [
    ("Concessionaria de Energia", "3", (900, 15000)),
    ("Companhia de Saneamento", "2", (200, 4000)),
    ("Operadora de Telefonia", "4", (150, 1500)),
]
# canal de entrada -> peso no sorteio. Sorteado por mensagem: documentos da
# mesma mensagem chegam pelo mesmo canal.
CANAIS = {"email": 55, "whatsapp": 15, "portal": 15, "dda": 15}
# o que cada canal pode trazer (DDA so registra boleto de cobranca)
CANAL_ACEITA = {
    "email": {"boleto", "nfe", "nfse", "arrecadacao"},
    "whatsapp": {"boleto", "nfe", "nfse"},
    "portal": {"boleto", "nfe", "nfse", "arrecadacao"},
    "dda": {"boleto"},
}

EMPRESAS = [
    ("Rede Atlantico", ["Recife Centro", "Boa Viagem", "Olinda", "Jaboatao", "Paulista", "Cabo"]),
    ("Grupo Sertao", ["Caruaru", "Garanhuns", "Petrolina", "Serra Talhada"]),
]


# --- utilitarios -----------------------------------------------------------

def digitos(rng, n):
    return "".join(str(rng.randint(0, 9)) for _ in range(n))


def dv_mod10(numero):
    soma, peso = 0, 2
    for d in reversed(numero):
        p = int(d) * peso
        soma += p // 10 + p % 10
        peso = 1 if peso == 2 else 2
    return str((10 - soma % 10) % 10)


def dv_mod11(numero):
    soma, peso = 0, 2
    for d in reversed(numero):
        soma += int(d) * peso
        peso = 2 if peso == 9 else peso + 1
    resto = soma % 11
    return "0" if resto < 2 else str(11 - resto)


def cnpj(raiz, filial):
    base = raiz + f"{filial:04d}"
    for pesos in ([5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2], [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]):
        resto = sum(int(d) * p for d, p in zip(base, pesos)) % 11
        base += "0" if resto < 2 else str(11 - resto)
    return base


def mascara_cnpj(c):
    return f"{c[:2]}.{c[2:5]}.{c[5:8]}/{c[8:12]}-{c[12:]}"


def valor_br(centavos):
    reais, cent = divmod(centavos, 100)
    return f"{reais:,}".replace(",", ".") + f",{cent:02d}"


def data_br(d):
    return d.strftime("%d/%m/%Y")


# --- codigos de barras ------------------------------------------------------

def linha_boleto(rng, vencimento, centavos):
    """Linha digitavel de boleto bancario (47 digitos), com fator de vencimento e valor."""
    banco = rng.choice(["001", "033", "104", "237", "341"])
    livre = digitos(rng, 25)
    campo1 = banco + "9" + livre[:5]
    campo2 = livre[5:15]
    campo3 = livre[15:25]
    fator = 1000 + (vencimento - date(2025, 2, 22)).days  # fator reiniciado em 22/02/2025
    fator = fator if 1000 <= fator <= 9999 else 1000
    return (campo1 + dv_mod10(campo1) + campo2 + dv_mod10(campo2) + campo3 + dv_mod10(campo3)
            + digitos(rng, 1) + f"{fator:04d}" + f"{centavos:010d}")


def linha_arrecadacao(rng, segmento, vencimento, centavos):
    """Linha digitavel de arrecadacao (48 digitos): 4 blocos de 11 + DV."""
    corpo = "8" + segmento + "6" + f"{centavos:011d}" + digitos(rng, 4) + vencimento.strftime("%Y%m%d") + digitos(rng, 17)
    barras = corpo[:3] + dv_mod10(corpo) + corpo[3:]
    return "".join(barras[i:i + 11] + dv_mod10(barras[i:i + 11]) for i in range(0, 44, 11))


def chave_nfe(rng, cnpj_emit, emissao, numero):
    base = "26" + emissao.strftime("%y%m") + cnpj_emit + "55" + "001" + f"{numero:09d}" + "1" + digitos(rng, 8)
    return base + dv_mod11(base)


def chave_nfse(rng, cnpj_emit, emissao, numero):
    base = "2611606" + "2" + cnpj_emit + f"{numero:013d}" + emissao.strftime("%y%m") + digitos(rng, 9)
    return base + dv_mod11(base) + dv_mod11(base + dv_mod11(base))


# --- cadastros ---------------------------------------------------------------

def gerar_pagadores(rng):
    pagadores = []
    for empresa, filiais in EMPRESAS:
        raiz = digitos(rng, 8)
        for i, nome in enumerate(filiais, start=1):
            pagadores.append({"cnpj": cnpj(raiz, i), "nome": f"{empresa} - {nome}"})
    return pagadores


def gerar_fornecedores(rng, quantidade=300):
    fornecedores, usados = [], set()
    while len(fornecedores) < quantidade:
        categoria = rng.choice(list(CATEGORIAS))
        nome = f"{rng.choice(NOMES)} {categoria.capitalize()} {rng.choice(SUFIXOS)}"
        if nome in usados:
            nome = f"{nome} {len(fornecedores)}"
        usados.add(nome)
        fornecedores.append({
            "cnpj": cnpj(digitos(rng, 8), 1),
            "nome": nome,
            "tem_pix": rng.random() < 0.4,
            "categoria": categoria,
        })
    return fornecedores


# --- documentos --------------------------------------------------------------

class Caixa:
    """Caixa de entrada: numera documentos e mensagens."""

    def __init__(self, rng):
        self.rng = rng
        self.docs = []
        self.n_doc = 0
        self.n_msg = 0
        self.origem = {}  # mensagem do repetido -> mensagem do original

    def nova_mensagem(self, vencimento):
        self.n_msg += 1
        dias = self.rng.randint(3, 25)
        hora = timedelta(hours=self.rng.randint(7, 19), minutes=self.rng.randint(0, 59), seconds=self.rng.randint(0, 59))
        recebido = datetime.combine(vencimento - timedelta(days=dias), datetime.min.time()) + hora
        return f"msg-{self.n_msg:07d}", recebido

    def adicionar(self, msg, recebido, tipo, codigo, numero, centavos, vencimento, emissao, forn_cnpj, forn_nome, pag_cnpj):
        self.n_doc += 1
        mascara = self.rng.random() < 0.5  # sujeira: CNPJ com e sem mascara
        self.docs.append([
            f"doc-{self.n_doc:07d}", msg, recebido.strftime("%Y-%m-%d %H:%M:%S"), tipo, codigo,
            numero, valor_br(centavos), data_br(vencimento), data_br(emissao),
            (mascara_cnpj(forn_cnpj) if mascara else forn_cnpj) if forn_cnpj else "",
            forn_nome,
            mascara_cnpj(pag_cnpj) if mascara else pag_cnpj,
        ])


def gerar_documentos(rng, rng_canal, pagadores, fornecedores, n_pagamentos):
    caixa = Caixa(rng)
    dias = (FIM - INICIO).days

    # contas de consumo: uma por concessionaria, por filial, por mes
    mes = date(INICIO.year, INICIO.month, 1)
    while mes <= FIM:
        for pag in pagadores:
            for nome, segmento, (lo, hi) in CONCESSIONARIAS:
                venc = mes + timedelta(days=rng.randint(4, 24))
                cent = rng.randint(lo * 100, hi * 100)
                msg, rec = caixa.nova_mensagem(venc)
                caixa.adicionar(msg, rec, "arrecadacao", linha_arrecadacao(rng, segmento, venc, cent),
                                "", cent, venc, rec.date(), "", nome, pag["cnpj"])
        mes = date(mes.year + mes.month // 12, mes.month % 12 + 1, 1)

    # pagamentos a fornecedores
    for numero in range(1, n_pagamentos + 1):
        pag = rng.choice(pagadores)
        forn = rng.choice(fornecedores)
        tipo_nota, (lo, hi), pesos = CATEGORIAS[forn["categoria"]]
        venc = INICIO + timedelta(days=rng.randint(0, dias))
        cent = rng.randint(lo * 100, hi * 100)
        cenario = rng.choices(["boleto_e_nota", "so_boleto", "so_nota"], weights=pesos)[0]

        venc_boleto = venc
        if rng.random() < 0.005:  # sujeira: vencimento absurdo (erro de leitura)
            venc_boleto = venc.replace(year=2047)

        msg, rec = caixa.nova_mensagem(venc)
        emissao = rec.date() - timedelta(days=rng.randint(0, 5))
        num_doc = str(10000 + numero)

        if cenario in ("boleto_e_nota", "so_nota"):
            chave = (chave_nfe if tipo_nota == "nfe" else chave_nfse)(rng, forn["cnpj"], emissao, numero)
            caixa.adicionar(msg, rec, tipo_nota, chave, num_doc, cent, venc, emissao,
                            forn["cnpj"], forn["nome"], pag["cnpj"])
            if cenario == "boleto_e_nota" and rng.random() < 0.4:
                msg, rec = caixa.nova_mensagem(venc)  # boleto chegou em outro e-mail

        if cenario in ("boleto_e_nota", "so_boleto"):
            caixa.adicionar(msg, rec, "boleto", linha_boleto(rng, venc_boleto, cent), num_doc, cent,
                            venc_boleto, emissao, forn["cnpj"], forn["nome"], pag["cnpj"])

    # sujeira: documento repetido (mesmo codigo, outro e-mail, recebido depois)
    originais = rng.sample(caixa.docs, k=len(caixa.docs) // 20)
    for doc in originais:
        caixa.n_doc += 1
        caixa.n_msg += 1
        caixa.origem[f"msg-{caixa.n_msg:07d}"] = doc[1]
        recebido = datetime.strptime(doc[2], "%Y-%m-%d %H:%M:%S") + timedelta(days=rng.randint(1, 4))
        caixa.docs.append([f"doc-{caixa.n_doc:07d}", f"msg-{caixa.n_msg:07d}",
                           recebido.strftime("%Y-%m-%d %H:%M:%S")] + doc[3:])

    sortear_canais(rng_canal, caixa)
    caixa.docs.sort(key=lambda d: d[2])  # ordem de chegada
    return caixa.docs


def sortear_canais(rng, caixa):
    """Acrescenta o canal no fim de cada documento.

    Usa um sorteador proprio, para o resto do dado sair igual ao da AV1.
    O repetido chega por um canal diferente do original (ex.: o boleto veio
    por e-mail e aparece de novo no DDA).
    """
    tipos = {}
    for doc in caixa.docs:
        tipos.setdefault(doc[1], set()).add(doc[3])

    canal_da_msg = {}
    for msg, tipos_msg in tipos.items():  # ordem de criacao: deterministico
        excluir = canal_da_msg.get(caixa.origem.get(msg))
        opcoes = [c for c in CANAIS if tipos_msg <= CANAL_ACEITA[c] and c != excluir]
        canal_da_msg[msg] = rng.choices(opcoes, weights=[CANAIS[c] for c in opcoes])[0]

    for doc in caixa.docs:
        doc.append(canal_da_msg[doc[1]])


# --- escrita -----------------------------------------------------------------

def escrever(caminho, colunas, linhas):
    caminho.parent.mkdir(parents=True, exist_ok=True)
    with open(caminho, "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f, quoting=csv.QUOTE_ALL, lineterminator="\n")
        w.writerow(colunas)
        w.writerows(linhas)
    print(f"{caminho}: {len(linhas)} linhas")


def main():
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--pagamentos", type=int, default=50000)
    p.add_argument("--semente", type=int, default=42)
    p.add_argument("--saida", type=Path, default=Path(__file__).resolve().parent.parent / "dados" / "raw")
    args = p.parse_args()

    rng = random.Random(args.semente)
    rng_canal = random.Random(args.semente + 1)
    pagadores = gerar_pagadores(rng)
    fornecedores = gerar_fornecedores(rng)
    documentos = gerar_documentos(rng, rng_canal, pagadores, fornecedores, args.pagamentos)

    escrever(args.saida / "pagadores" / "pagadores.csv", COLUNAS_PAGADORES,
             [[x["cnpj"], x["nome"]] for x in pagadores])
    escrever(args.saida / "fornecedores" / "fornecedores.csv", COLUNAS_FORNECEDORES,
             [[x["cnpj"], x["nome"], str(x["tem_pix"]).lower(), x["categoria"]] for x in fornecedores])
    escrever(args.saida / "documentos" / "documentos.csv", COLUNAS_DOCUMENTOS, documentos)


if __name__ == "__main__":
    main()
