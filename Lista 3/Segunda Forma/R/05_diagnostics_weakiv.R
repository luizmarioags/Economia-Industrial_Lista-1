# 05_diagnostics_weakiv.R --------------------------------------------------
# Diagnóstico dos instrumentos/primeiro estágio.

source(file.path(ROOT, "R", "functions_gmm.R"))

df <- readRDS(file.path(OUTDATA, "prepared_data_R.rds"))

first_stage_diag <- tibble::tibble(
  endogenous_variable = character(),
  excluded_instruments = numeric(),
  effective_instruments = numeric(),
  partial_F_homoskedastic = numeric(),
  robust_Wald_F_manual = numeric(),
  first_stage_R2 = numeric(),
  specification = character()
)

add_diag <- function(y, excluded, spec) {
  controls <- XVARS
  # Só instrumentos linearmente independentes (ZBOTH: 3 de 6; ZNESTALL: 5 de 14).
  # Antes a coluna homocedástica repetia o F robusto.
  eff <- effective_excluded(df, controls, excluded)
  r2 <- r2_ols(df, y, c("cons", controls, eff))
  rob <- wald_test_excluded(df, y, controls, eff, robust = TRUE)
  tibble::tibble(
    endogenous_variable = y,
    excluded_instruments = length(excluded),
    effective_instruments = length(eff),
    partial_F_homoskedastic = partial_f_homoskedastic(df, y, controls, eff),
    robust_Wald_F_manual = rob$F,
    first_stage_R2 = r2,
    specification = spec
  )
}

first_stage_diag <- bind_rows(
  first_stage_diag,
  add_diag(NEG_PRICE, ZBOTH, "simple_logit_both"),
  add_diag(NEG_PRICE, ZNESTALL, "nested_logit"),
  add_diag("log_share_within_nest", ZNESTALL, "nested_logit")
)

readr::write_csv(first_stage_diag, file.path(OUTDATA, "first_stage_diagnostics_R.csv"))
saveRDS(first_stage_diag, file.path(OUTDATA, "first_stage_diagnostics_R.rds"))
message("Diagnósticos de primeiro estágio calculados.")
