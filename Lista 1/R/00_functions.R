# -------------------------------------------------------------------
# Funções econométricas auxiliares: MQO, 2SLS, GMM, Hansen J, AR e MOP
# CORREÇÕES APLICADAS:
#   - mop_f_eff(): retorna NA de forma segura quando denominador == 0
#   - ar_interval(): varredura completa + bisseção; reporta conjuntos AR que são
#     união de intervalos e usa o p-valor limite (1º estágio) para caudas infinitas
#   - Documentação inline aprimorada em todas as funções
# -------------------------------------------------------------------

# Pseudo-inversa via decomposição em valores singulares.
pinv <- function(A, tol = sqrt(.Machine$double.eps)) {
  s <- svd(A)
  positive <- s$d > tol * max(s$d)
  if (!any(positive)) return(matrix(0, nrow = ncol(A), ncol = nrow(A)))
  s$v[, positive, drop = FALSE] %*%
    diag(1 / s$d[positive], nrow = sum(positive)) %*%
    t(s$u[, positive, drop = FALSE])
}

# Adiciona coluna de constante (intercepto) à esquerda de uma matriz.
add_const <- function(M) {
  cbind(const = 1, as.matrix(M))
}

# MQO com matriz de variância robusta HC1 (correção de graus de liberdade n/(n-k)).
ols_hc1 <- function(y, X) {
  y <- as.matrix(y)
  X <- as.matrix(X)
  n <- nrow(X)
  k <- ncol(X)
  beta   <- pinv(crossprod(X)) %*% crossprod(X, y)
  resid  <- as.numeric(y - X %*% beta)
  fitted <- as.numeric(X %*% beta)
  meat   <- crossprod(X * resid)
  vcov   <- (n / (n - k)) * pinv(crossprod(X)) %*% meat %*% pinv(crossprod(X))
  list(beta = as.numeric(beta), vcov = vcov, se = sqrt(diag(vcov)),
       resid = resid, fitted = fitted, n = n, k = k, df = n - k)
}

# Teste de Wald robusto para H0: R*beta = r.
# df_denom = NULL -> qui-quadrado; df_denom = inteiro -> F com df_denom no denominador.
wald_test <- function(beta, vcov, R, r = NULL, df_denom = NULL) {
  beta <- as.matrix(beta)
  R    <- as.matrix(R)
  if (is.null(r)) r <- matrix(0, nrow = nrow(R), ncol = 1)
  diff <- R %*% beta - r
  W    <- as.numeric(t(diff) %*% pinv(R %*% vcov %*% t(R)) %*% diff)
  q    <- nrow(R)
  Fstat <- W / q
  pval <- if (is.null(df_denom)) {
    pchisq(W, df = q, lower.tail = FALSE)
  } else {
    pf(Fstat, df1 = q, df2 = df_denom, lower.tail = FALSE)
  }
  list(W = W, F = Fstat, p = pval, q = q)
}

# R2 parcial dos instrumentos excluídos (Z), condicional aos controles (C).
partial_r2 <- function(x, controls, instruments) {
  x    <- as.matrix(x)
  C    <- as.matrix(controls)
  Z    <- as.matrix(instruments)
  rx   <- ols_hc1(x, C)$resid
  RZ   <- matrix(NA_real_, nrow = nrow(Z), ncol = ncol(Z))
  for (j in seq_len(ncol(Z))) RZ[, j] <- ols_hc1(Z[, j], C)$resid
  fit  <- lm(rx ~ RZ - 1)
  as.numeric(summary(fit)$r.squared)
}

# -------------------------------------------------------------------
# F Efetivo de Montiel Olea-Pflueger — implementação "na mão"
# Retorna NA de forma segura se denominador numericamente zero.
# -------------------------------------------------------------------
mop_f_eff <- function(y_endog, Z_excl, X_incl) {
  y_endog <- as.matrix(y_endog)
  Z_excl  <- as.matrix(Z_excl)
  X_incl  <- as.matrix(X_incl)

  n       <- nrow(X_incl)
  k_total <- ncol(X_incl) + ncol(Z_excl)

  # 1. Residualizar a variável endógena e os instrumentos excluídos
  #    contra os controles (X_incl deve já incluir a constante).
  y_perp <- ols_hc1(y_endog, X_incl)$resid
  Z_perp <- matrix(NA_real_, nrow = n, ncol = ncol(Z_excl))
  for (j in seq_len(ncol(Z_excl))) {
    Z_perp[, j] <- ols_hc1(Z_excl[, j], X_incl)$resid
  }

  # 2. Primeiro estágio nos resíduos.
  W      <- crossprod(Z_perp)
  pi_hat <- pinv(W) %*% crossprod(Z_perp, y_perp)

  # 3. Resíduos do primeiro estágio residualizado.
  v_hat <- as.numeric(y_perp - Z_perp %*% pi_hat)

  # 4. Numerador: pi' W pi.
  numerator <- as.numeric(t(pi_hat) %*% W %*% pi_hat)

  # 5. Denominador: traço da matriz de covariância robusta dos momentos.
  #    Correção HC1 (small-sample adjustment): n / (n - k_total).
  dfc         <- n / (n - k_total)
  meat        <- crossprod(Z_perp * v_hat) * dfc
  S           <- pinv(W) %*% meat
  denominator <- sum(diag(S))

  # 6. Estatística F efetiva.
  if (abs(denominator) < .Machine$double.eps * 100) {
    warning("mop_f_eff: denominador numericamente zero — retornando NA.")
    return(NA_real_)
  }
  numerator / denominator
}

# 2SLS com variância robusta à heterocedasticidade (sandwich HC).
iv_2sls <- function(y, X, Z) {
  y <- as.matrix(y)
  X <- as.matrix(X)
  Z <- as.matrix(Z)
  n <- nrow(X)
  k <- ncol(X)
  W    <- pinv(crossprod(Z))
  beta <- pinv(t(X) %*% Z %*% W %*% t(Z) %*% X) %*%
          (t(X) %*% Z %*% W %*% t(Z) %*% y)
  resid  <- as.numeric(y - X %*% beta)
  fitted <- as.numeric(X %*% beta)

  Qxz  <- t(X) %*% Z / n
  Wn   <- pinv(crossprod(Z) / n)
  S    <- crossprod(Z * resid) / n
  A    <- Qxz %*% Wn %*% t(Qxz)
  vcov <- pinv(A) %*% Qxz %*% Wn %*% S %*% Wn %*% t(Qxz) %*% pinv(A) / n
  vcov <- (n / (n - k)) * vcov

  list(beta = as.numeric(beta), vcov = vcov, se = sqrt(diag(vcov)),
       resid = resid, fitted = fitted, n = n, k = k, df = n - k)
}

# GMM em dois passos com teste Hansen J.
iv_gmm_2step <- function(y, X, Z) {
  y <- as.matrix(y)
  X <- as.matrix(X)
  Z <- as.matrix(Z)
  n <- nrow(X)
  k <- ncol(X)
  l <- ncol(Z)

  # Passo 1: ponderação identidade escalada.
  W1    <- pinv(crossprod(Z) / n)
  beta1 <- pinv(t(X) %*% Z %*% W1 %*% t(Z) %*% X) %*%
           (t(X) %*% Z %*% W1 %*% t(Z) %*% y)
  u1 <- as.numeric(y - X %*% beta1)

  # Passo 2: ponderação ótima.
  S  <- crossprod(Z * u1) / n
  W2 <- pinv(S)
  beta2 <- pinv(t(X) %*% Z %*% W2 %*% t(Z) %*% X) %*%
           (t(X) %*% Z %*% W2 %*% t(Z) %*% y)
  u2 <- as.numeric(y - X %*% beta2)

  Qxz  <- t(X) %*% Z / n
  S2   <- crossprod(Z * u2) / n
  A    <- Qxz %*% W2 %*% t(Qxz)
  vcov <- pinv(A) %*% Qxz %*% W2 %*% S2 %*% W2 %*% t(Qxz) %*% pinv(A) / n
  vcov <- (n / (n - k)) * vcov

  # Hansen J.
  gbar <- colMeans(Z * u2)
  df_j <- l - k
  J    <- as.numeric(n * t(gbar) %*% W2 %*% gbar)
  p_j  <- if (df_j > 0) pchisq(J, df = df_j, lower.tail = FALSE) else NA_real_

  list(beta = as.numeric(beta2), vcov = vcov, se = sqrt(diag(vcov)), resid = u2,
       n = n, k = k, l = l,
       hansen_J  = if (df_j > 0) J else NA_real_,
       hansen_p  = p_j,
       hansen_df = df_j)
}

# -------------------------------------------------------------------
# Valores críticos MOP/weakivtest usados na comparação da Lista 1
# -------------------------------------------------------------------
# Observação importante:
#   O Stata, via weakivtest, retorna valores críticos tabulados em r(c_TSLS_5),
#   r(c_TSLS_10) e r(c_TSLS_20). Em R puro, a rotina abaixo NÃO recalcula
#   esses valores críticos; ela apenas registra os valores TSLS observados no
#   log do Stata para os modelos Z1-Z7 desta aplicação, permitindo que a tabela
#   comparativa R fique alinhada com a tabela do Stata.
#
#   Se a amostra, a lista de instrumentos ou o desenho do exercício mudar,
#   atualize esta tabela ou deixe os valores como NA_real_.
# -------------------------------------------------------------------
mop_cv_tsls_lista1 <- function(model) {
  cv_tab <- data.frame(
    model = c("Z1", "Z2", "Z3", "Z4", "Z5", "Z6", "Z7"),
    cv5   = c(37.418, 23.816, 28.391, 37.418, 18.452, 10.947, 27.595),
    cv10  = c(23.109, 15.080, 17.476, 23.109, 11.808,  7.572, 16.774),
    cv20  = c(15.062, 10.117, 11.370, 15.062,  8.050,  5.605, 10.773),
    stringsAsFactors = FALSE
  )
  out <- cv_tab[cv_tab$model == model, c("cv5", "cv10", "cv20"), drop = FALSE]
  if (nrow(out) == 0) {
    return(data.frame(cv5 = NA_real_, cv10 = NA_real_, cv20 = NA_real_))
  }
  out
}

# -------------------------------------------------------------------
# Conjunto de confiança Anderson-Rubin: varredura completa + bisseção
#
# Algoritmo (idêntico nas versões Python, R e Stata do pacote):
#   1. Varre beta0 em [-max_abs_beta, max_abs_beta] com passo coarse_step.
#   2. Agrupa os pontos aceitos (p >= alpha) em componentes contíguas. O
#      conjunto AR pode ser uma UNIÃO de intervalos disjuntos; com instrumento
#      fraco, tipicamente (-inf, a] U [b, +inf).
#   3. Refina cada fronteira interna por bisseção (n_bisect iterações).
#   4. Uma componente que encosta em +-max_abs_beta só é declarada infinita se
#      p_limit >= alpha. p_limit é o p-valor do teste dos instrumentos excluídos
#      no primeiro estágio, que é o limite exato do p-valor AR quando
#      |beta0| -> infinito (a estatística de Wald é invariante à escala de y_AR).
#
# Colunas mantidas por compatibilidade (Comparativo/):
#   ar_low, ar_high: componente que contém beta0_minp (NA no lado aberto);
#   ar_low_grid, ar_high_grid: a mesma componente limitada a +-max_abs_beta;
#   open_left, open_right, empty_interval.
# Colunas novas: ar_set, n_components, p_limit, set_unbounded.
# Limitação: componentes ou lacunas mais estreitas que coarse_step podem não
# ser detectadas.
# -------------------------------------------------------------------
ar_pvalue_factory <- function(data, inst_vars) {
  keep_vars <- c("ln_q", "ln_pch", "ln_y", "ln_pb", inst_vars)
  d <- as.data.frame(data)[, keep_vars, drop = FALSE]
  d <- d[complete.cases(d), , drop = FALSE]
  if (nrow(d) == 0) {
    stop("ar_interval: nenhuma observação completa para as variáveis informadas.")
  }
  X_ar <- add_const(d[, c("ln_y", "ln_pb", inst_vars), drop = FALSE])
  R <- matrix(0, nrow = length(inst_vars), ncol = ncol(X_ar))
  inst_pos <- match(inst_vars, colnames(X_ar))
  for (j in seq_along(inst_vars)) R[j, inst_pos[j]] <- 1

  p_of <- function(y) {
    fit <- ols_hc1(y, X_ar)
    wald_test(fit$beta, fit$vcov, R, df_denom = fit$df)$p
  }
  list(
    pval    = function(b0) p_of(d$ln_q - b0 * d$ln_pch),
    p_limit = p_of(d$ln_pch),
    n       = nrow(d)
  )
}

ar_interval <- function(data, inst_vars,
                        alpha = 0.05,
                        max_abs_beta = 100,
                        coarse_step = 0.05,
                        n_bisect = 40,
                        verbose = TRUE) {
  label <- paste(inst_vars, collapse = "+")
  f     <- ar_pvalue_factory(data, inst_vars)
  B     <- max_abs_beta

  n_steps <- round(2 * B / coarse_step)
  grid    <- round(-B + coarse_step * (0:n_steps), 10)
  pvals   <- vapply(grid, f$pval, numeric(1))
  acc     <- pvals >= alpha
  n       <- length(grid)

  imax          <- which.max(pvals)
  beta0_minp    <- grid[imax]
  set_unbounded <- f$p_limit >= alpha

  bisect <- function(lo_b, hi_b, lo_acc) {
    for (it in seq_len(n_bisect)) {
      mid <- (lo_b + hi_b) / 2
      if ((f$pval(mid) >= alpha) == lo_acc) lo_b <- mid else hi_b <- mid
    }
    (lo_b + hi_b) / 2
  }

  comps <- list()
  i <- 1
  while (i <= n) {
    if (!acc[i]) { i <- i + 1; next }
    j <- i
    while (j + 1 <= n && acc[j + 1]) j <- j + 1
    if (i == 1) {
      low <- if (set_unbounded) -Inf else grid[1]
      o_left <- set_unbounded
    } else {
      low <- bisect(grid[i - 1], grid[i], FALSE)
      o_left <- FALSE
    }
    if (j == n) {
      high <- if (set_unbounded) Inf else grid[n]
      o_right <- set_unbounded
    } else {
      high <- bisect(grid[j], grid[j + 1], TRUE)
      o_right <- FALSE
    }
    if ((i == 1 || j == n) && !set_unbounded) {
      warning(sprintf(
        "ar_interval [%s]: componente encosta em +-%g, mas p_limit=%.4f < alpha; o conjunto é limitado e pode se estender além da grade. Aumente max_abs_beta.",
        label, B, f$p_limit))
    }
    comps[[length(comps) + 1]] <- list(low = low, high = high, open_left = o_left,
                                       open_right = o_right, i = i, j = j)
    i <- j + 1
  }

  fmt_comp <- function(cc) {
    lo <- if (is.infinite(cc$low))  "(-inf" else sprintf("[%.4f", cc$low)
    hi <- if (is.infinite(cc$high)) "+inf)" else sprintf("%.4f]", cc$high)
    paste0(lo, ", ", hi)
  }

  empty  <- length(comps) == 0
  ar_set <- if (empty) "vazio" else paste(vapply(comps, fmt_comp, character(1)), collapse = " U ")

  main <- NULL
  if (!empty) {
    hit  <- vapply(comps, function(cc) cc$i <= imax && imax <= cc$j, logical(1))
    main <- if (any(hit)) comps[[which(hit)[1]]] else comps[[1]]
  }

  if (verbose) {
    message(sprintf("ar_interval [%s]: conjunto AR = %s | p_limit = %.6f | componentes = %d",
                    label, ar_set, f$p_limit, length(comps)))
  }

  data.frame(
    N              = f$n,
    ar_low         = if (empty || main$open_left)  NA_real_ else main$low,
    ar_high        = if (empty || main$open_right) NA_real_ else main$high,
    ar_low_grid    = if (empty) NA_real_ else max(main$low, -B),
    ar_high_grid   = if (empty) NA_real_ else min(main$high, B),
    beta0_minp     = beta0_minp,
    p_min          = min(pvals),
    p_max          = max(pvals),
    grid_min       = -B,
    grid_max       = B,
    grid_step      = coarse_step,
    n_expand       = 0L,
    npoints_final  = n,
    open_left      = if (empty) FALSE else main$open_left,
    open_right     = if (empty) FALSE else main$open_right,
    empty_interval = empty,
    n_components   = length(comps),
    ar_set         = ar_set,
    p_limit        = f$p_limit,
    set_unbounded  = set_unbounded,
    stringsAsFactors = FALSE
  )
}
