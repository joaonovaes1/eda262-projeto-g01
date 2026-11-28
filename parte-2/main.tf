# Mesmo modulo da parte-1, agora com as tres camadas de dados da AV2
# (raw, trusted, refined) + o bucket de resultados do Athena.
module "lake" {
  source  = "../modules/lake"
  prefixo = "eda262-g01"
  camadas = ["raw", "trusted", "refined", "athena-results"]
}
