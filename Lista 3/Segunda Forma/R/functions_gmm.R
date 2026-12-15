# functions_gmm.R ----------------------------------------------------------
# Núcleo operacional equivalente ao eberry/b_program em R.
# Correção central: GMM linear fechado para a inversão de Berry.
# Não há imposição de demanda decrescente; alpha é estimado diretamente usando neg_price = -price.

safe_solve <- function(A) {
  out <- tryCatch(solve(A), error = function(e) NULL)
  # Quando solve() falha (matriz singular, como Z'Z com ZBOTH, que é colinear), usa a
  # pseudo-inversa com tolerância max(dim) * eps, a mesma do numpy. A tolerância
  # padrão do MASS::ginv (sqrt(eps) ~ 1.5e-8) descartava direções legítimas de Z'Z
  # mal escalada no nested logit (alpha = 0,4755 em vez de 0,4848, valor do Stata).
  if (is.null(out) || any(!is.finite(out))) MASS::ginv(A, tol = max(dim(A)) * .Machine$double.eps) else out
}

as_matrix <- function(df, vars) {
  m <- as.matrix(df[, vars, drop = FALSE])
  storage.mode(m) <- "double"
  m
}

extract_alpha <- function(mod) {
  b <- mod$coefficients
  if ("alpha" %in% names(b)) return(as.numeric(b["alpha"]))
  if ("bp" %in% names(b)) return(as.numeric(-b["bp"]))
  if ("price" %in% names(b)) return(as.numeric(-b["price"]))
  NA_real_
}

extract_alpha_se <- function(mod) {
  se <- mod$se
  if ("alpha" %in% names(se)) return(as.numeric(se["alpha"]))
  if ("bp" %in% names(se)) return(as.numeric(se["bp"]))
  if ("price" %in% names(se)) return(as.numeric(se["price"]))
  NA_real_
}

fit_ols <- function(df, y, xvars, bnames = xvars, hc1 = TRUE) {
  d <- df[, unique(c(y, xvars)), drop = FALSE]
  d <- d[stats::complete.cases(d), , drop = FALSE]
  Y <- as_matrix(d, y)
  X <- as_matrix(d, xvars)
  N <- nrow(X); k <- ncol(X)
  b <- safe_solve(crossprod(X)) %*% crossprod(X, Y)
  u <- as.numeric(Y - X %*% b)
  meat <- t(X) %*% (X * as.numeric(u^2))
  if (hc1 && N > k) meat <- meat * N/(N-k)
  V <- safe_solve(crossprod(X)) %*% meat %*% safe_solve(crossprod(X))
  rownames(b) <- colnames(V) <- rownames(V) <- bnames
  se <- sqrt(pmax(diag(V), 0))
  out <- list(model = "OLS", coefficients = as.numeric(b), vcov = V, se = se, residuals = u,
              N = N, k = k, q = k, Q = NA_real_, J = NA_real_, xvars = xvars,
              zvars = xvars, bnames = bnames)
  names(out$coefficients) <- bnames
  out
}

fit_iv_2sls <- function(df, y, xvars, zvars, bnames = xvars) {
  d <- df[, unique(c(y, xvars, zvars)), drop = FALSE]
  d <- d[stats::complete.cases(d), , drop = FALSE]
  Y <- as_matrix(d, y)
  X <- as_matrix(d, xvars)
  Z <- as_matrix(d, zvars)
  N <- nrow(X); k <- ncol(X); q <- ncol(Z)
  W <- safe_solve(crossprod(Z) / N)
  b <- safe_solve(t(X) %*% Z %*% W %*% t(Z) %*% X) %*%
    (t(X) %*% Z %*% W %*% t(Z) %*% Y)
  u <- as.numeric(Y - X %*% b)
  Z_u <- Z * as.numeric(u)
  S <- crossprod(Z_u) / N
  D <- -crossprod(Z, X) / N
  A <- t(D) %*% W %*% D
  B <- t(D) %*% W %*% S %*% W %*% D
  V <- safe_solve(A) %*% B %*% safe_solve(A) / N
  gbar <- crossprod(Z, u) / N
  Q <- as.numeric(N * t(gbar) %*% W %*% gbar)
  rownames(b) <- colnames(V) <- rownames(V) <- bnames
  se <- sqrt(pmax(diag(V), 0))
  out <- list(model = "IV_2SLS", coefficients = as.numeric(b), vcov = V, se = se, residuals = u,
              N = N, k = k, q = q, Q = Q, J = q-k, xvars = xvars, zvars = zvars, bnames = bnames)
  names(out$coefficients) <- bnames
  out
}

linear_gmm_beta <- function(Y, X, Z, W) {
  safe_solve(t(X) %*% Z %*% W %*% t(Z) %*% X) %*%
    (t(X) %*% Z %*% W %*% t(Z) %*% Y)
}

berry_gmm_fit <- function(df, y, xvars, zvars, bnames, step = 2, maxit = 20000) {
  d <- df[, unique(c(y, xvars, zvars)), drop = FALSE]
  d <- d[stats::complete.cases(d), , drop = FALSE]
  Y <- as_matrix(d, y)
  X <- as_matrix(d, xvars)
  Z <- as_matrix(d, zvars)
  N <- nrow(X); k <- ncol(X); q <- ncol(Z)
  if (length(bnames) != k) stop("Número de bnames difere do número de colunas de X.")

  # Primeira etapa: matriz de ponderação padrão (Z'Z/N)^(-1).
  W <- safe_solve(crossprod(Z) / N)
  b <- linear_gmm_beta(Y, X, Z, W)
  xi <- as.numeric(Y - X %*% b)
  Zxi <- Z * xi
  Szz <- crossprod(Zxi) / N

  # Segunda etapa: matriz eficiente baseada em E[Z Z' xi^2].
  if (step == 2) {
    W <- safe_solve(Szz)
    b <- linear_gmm_beta(Y, X, Z, W)
    xi <- as.numeric(Y - X %*% b)
    Zxi <- Z * xi
    Szz <- crossprod(Zxi) / N
  }

  gbar <- crossprod(Z, xi) / N
  D <- -crossprod(Z, X) / N
  A <- t(D) %*% W %*% D
  B <- t(D) %*% W %*% Szz %*% W %*% D
  V <- safe_solve(A) %*% B %*% safe_solve(A) / N
  Q <- as.numeric(N * t(gbar) %*% W %*% gbar)

  p <- as.numeric(b)
  names(p) <- bnames
  rownames(V) <- colnames(V) <- bnames
  se <- sqrt(pmax(diag(V), 0))

  out <- list(model = paste0("GMM_step", step), coefficients = p, vcov = V, se = se,
              residuals = xi, N = N, k = k, q = q, Q = Q, J = q-k, step = step,
              xvars = xvars, zvars = zvars, bnames = bnames)
  out
}

model_tidy <- function(mod, model_name) {
  b <- mod$coefficients
  se <- mod$se
  tibble(
    model = model_name,
    parameter = names(b),
    estimate = as.numeric(b),
    std_error = as.numeric(se),
    statistic = estimate/std_error,
    p_value = 2 * pnorm(-abs(statistic)),
    objective_gmm = mod$Q,
    sigma_nested = if ("sigma" %in% names(b)) as.numeric(b["sigma"]) else NA_real_
  )
}

save_models <- function(models, path = file.path(OUTDATA, "model_results_R.rds")) {
  saveRDS(models, path)
}

load_models <- function(path = file.path(OUTDATA, "model_results_R.rds")) {
  if (!file.exists(path)) return(list())
  readRDS(path)
}

# Índices (na ordem dada) dos instrumentos linearmente independentes dos controles W
# e dos instrumentos anteriores. Num único mercado, rival_x = total_x - x - own_x
# (total_x constante): own e rival são colineares, ZBOTH tem 3 colunas efetivas
# (ZNESTALL, 5 de 14). Testar todas as colunas com pseudo-inversa inflava o F
# (31,7, 185 e 288 em vez de ~1, ~3 e ~7). O Stata faz o mesmo ao omitir colineares.
independent_instruments <- function(W, Z, tol = 1e-8) {
  W <- as.matrix(W); Z <- as.matrix(Z)
  keep <- integer(0); base <- W
  for (j in seq_len(ncol(Z))) {
    z <- Z[, j]
    r <- qr.resid(qr(base), z)
    if (sqrt(sum(r^2)) > tol * max(sqrt(sum(z^2)), 1)) {
      keep <- c(keep, j); base <- cbind(base, z)
    }
  }
  keep
}

effective_excluded <- function(df, controls, excluded) {
  d <- df[stats::complete.cases(df[, c(controls, excluded)]), , drop = FALSE]
  W <- cbind(1, as.matrix(d[, controls, drop = FALSE]))
  excluded[independent_instruments(W, as.matrix(d[, excluded, drop = FALSE]))]
}

partial_f_homoskedastic <- function(df, y, controls, excluded) {
  d <- df[stats::complete.cases(df[, c(y, controls, excluded)]), , drop = FALSE]
  Y <- d[[y]]
  Xr <- cbind(1, as.matrix(d[, controls, drop = FALSE]))
  Xf <- cbind(Xr, as.matrix(d[, excluded, drop = FALSE]))
  ur <- qr.resid(qr(Xr), Y); uf <- qr.resid(qr(Xf), Y)
  q <- length(excluded)
  ((sum(ur^2) - sum(uf^2)) / q) / (sum(uf^2) / (length(Y) - ncol(Xf)))
}

wald_test_excluded <- function(df, y, controls, excluded, robust = TRUE) {
  excluded <- effective_excluded(df, controls, excluded)
  xvars <- c("cons", controls, excluded)
  mod <- fit_ols(df, y, xvars, bnames = xvars)
  b <- mod$coefficients[excluded]
  V <- mod$vcov[excluded, excluded, drop = FALSE]
  q <- length(excluded)
  W <- as.numeric(t(b) %*% safe_solve(V) %*% b)
  list(F = W/q, chi2 = W, df = q)
}

r2_ols <- function(df, y, xvars) {
  d <- df[, unique(c(y, xvars)), drop = FALSE]
  d <- d[stats::complete.cases(d), , drop = FALSE]
  Y <- d[[y]]
  X <- as_matrix(d, xvars)
  b <- safe_solve(crossprod(X)) %*% crossprod(X, Y)
  u <- as.numeric(Y - X %*% b)
  1 - sum(u^2) / sum((Y - mean(Y))^2)
}
