variable "prefixo" {
  description = "Prefixo dos recursos, ex.: eda262-g01"
  type        = string
}

variable "camadas" {
  description = "Camadas do lake; cada uma vira um bucket"
  type        = set(string)
  default     = ["raw", "trusted", "athena-results"]
}

variable "limite_bytes_scan" {
  description = "Limite de bytes escaneados por consulta no Athena"
  type        = number
  default     = 1073741824 # 1 GiB
}