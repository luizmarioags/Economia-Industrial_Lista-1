# -------------------------------------------------------------------
# Preparação da base: importa chicken e cria variáveis
# -------------------------------------------------------------------

source("R/00_setup.R")
log_step("Preparação dos dados: iniciando")
log_step("Objetivo: construir ln_q, ln_y, ln_pch, ln_pb, z, z_sq, z_cu, z_lag e z_lag_sq")

# Lê apenas o .dta. O chicken.csv da pasta raw perdeu os separadores decimais
# (ex.: Y = 1045600 em vez de 10456,00) e o número de dígitos varia ao longo da
# série, de modo que nenhuma divisão fixa recupera os valores corretos.
dta_path <- file.path(RAW, "chicken.dta")
if (!file.exists(dta_path)) {
  stop("Arquivo não encontrado: ", dta_path,
       ". O chicken.csv não serve como substituto: os decimais foram perdidos.")
}
log_step("Fonte usada: data/raw/chicken.dta")
raw <- haven::read_dta(dta_path)

log_step(paste0("Base importada: ", nrow(raw), " linhas e ", ncol(raw), " colunas"))
log_vars("Colunas originais", names(raw))

# Padroniza nomes em minúsculas.
names(raw) <- tolower(names(raw))
log_vars("Colunas após padronização para minúsculas", names(raw))

# Harmoniza nomes alternativos.
if ("tim" %in% names(raw) && !("time" %in% names(raw))) {
  raw$time <- raw$tim
  log_step("Nome harmonizado: tim -> time")
}
if ("eatex" %in% names(raw) && !("meatex" %in% names(raw))) {
  raw$meatex <- raw$eatex
  log_step("Nome harmonizado: eatex -> meatex")
}

# Converte colunas para numérico quando necessário.
log_step("Convertendo colunas para numérico quando possível")
raw[] <- lapply(raw, function(x) suppressWarnings(as.numeric(x)))

# Ordena por ano para criar defasagens corretamente.
raw <- raw[order(raw$year), ]
log_step(paste0("Série ordenada por ano: ", min(raw$year, na.rm = TRUE), " a ", max(raw$year, na.rm = TRUE)))

# Cria variáveis da lista.
log_step("Calculando variáveis principais da demanda")
log_step("ln_q = log(Q); ln_y = log(Y); ln_pch = log(PCHICK/CPI); ln_pb = log(PBEEF/CPI); z = log(PCOR/CPI)")
raw$ln_q   <- log(raw$q)
raw$ln_y   <- log(raw$y)
raw$ln_pch <- log(raw$pchick / raw$cpi)
raw$ln_pb  <- log(raw$pbeef / raw$cpi)
raw$z      <- log(raw$pcor / raw$cpi)

# Cria termos não lineares e defasados da questão 8.
log_step("Calculando instrumentos alternativos: z_sq, z_cu, z_lag e z_lag_sq")
raw$z_sq     <- raw$z^2
raw$z_cu     <- raw$z^3
raw$z_lag    <- c(NA, raw$z[-nrow(raw)])
raw$z_lag_sq <- raw$z_lag^2
log_vars("Variáveis calculadas", c("ln_q", "ln_y", "ln_pch", "ln_pb", "z", "z_sq", "z_cu", "z_lag", "z_lag_sq"))

# Salva a base tratada.
saveRDS(raw, file.path(PROC, "chicken_prepared_r.rds"))
readr::write_csv(raw, file.path(PROC, "chicken_prepared_r.csv"))
log_step("Base tratada salva em data/processed/chicken_prepared_r.rds e data/processed/chicken_prepared_r.csv")
