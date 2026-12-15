# -----------------------------------------------------------------------------
# Robustez: sistema AIDS com homogeneidade, simetria e tendência linear.
#
# Entre 1970 e 2010 as participações mudam muito (pescados: 6,2% -> 14,3%;
# frango: 13% -> 23%; bovina: 54% -> 42%), e todos os log-preços crescem com o
# tempo (correlação com o ano entre 0,95 e 0,98). Sem tendência, o modelo atribui
# aos preços essa mudança de preferências: elasticidade própria dos pescados
# positiva (+0,49), do frango em -3,72 e autovalor positivo (0,11) na matriz de
# Slutsky.
#
# Este script reestima a especificação final da lista (homogeneidade + simetria,
# GMM em dois passos com preços defasados, no padrão do Stata) acrescentando
# tau_g * t em cada equação estimada, com t = ano - 1990 também como instrumento.
# A tendência do frango é -soma das demais (adding-up). É um exercício de
# robustez: a especificação pedida na lista continua sendo a principal.
#
# Saída: output/tables/robustez_tendencia_R.csv (uma linha por modelo).
# -----------------------------------------------------------------------------

source("R/00_config_aids.R")

dados <- readRDS(file.path(PROC, "meatdata_aids_preparado_R.rds"))
dados$trend <- dados$year - 1990       # média de 1970-2010; só afeta os interceptos

# Participações médias na amostra completa (mesma escolha das elasticidades).
wbar <- sapply(GOODS, function(g) mean(dados[[paste0("w_", g)]], na.rm = TRUE))

cols <- c("w_bfvl", "w_pork", "w_fish", "ln_real_x", "trend",
          paste0("lngp_", GOODS), paste0("L1_lngp_", GOODS))
amostra <- dados[stats::complete.cases(dados[, cols]), , drop = FALSE]
n <- nrow(amostra)

inst_L1 <- c("ln_real_x", paste0("L1_lngp_", GOODS))

# GMM linear empilhado em dois passos, como gmm ..., winitial(unadjusted, independent)
# wmatrix(unadjusted) twostep no Stata.
gmm_hsym <- function(d, inst, com_tendencia) {
  n <- nrow(d)
  d1 <- d$lngp_bfvl - d$lngp_poult
  d2 <- d$lngp_pork - d$lngp_poult
  d4 <- d$lngp_fish - d$lngp_poult
  rx <- d$ln_real_x
  par <- c("a_bfvl", "a_pork", "a_fish", "g11", "g12", "g14", "g22", "g24", "g44",
           "b_bfvl", "b_pork", "b_fish")
  if (com_tendencia) par <- c(par, "tend_bfvl", "tend_pork", "tend_fish")
  X <- matrix(0, 3 * n, length(par), dimnames = list(NULL, par))
  r1 <- 1:n; r2 <- (n + 1):(2 * n); r4 <- (2 * n + 1):(3 * n)
  X[r1, "a_bfvl"] <- 1; X[r1, "g11"] <- d1; X[r1, "g12"] <- d2; X[r1, "g14"] <- d4; X[r1, "b_bfvl"] <- rx
  X[r2, "a_pork"] <- 1; X[r2, "g12"] <- d1; X[r2, "g22"] <- d2; X[r2, "g24"] <- d4; X[r2, "b_pork"] <- rx
  X[r4, "a_fish"] <- 1; X[r4, "g14"] <- d1; X[r4, "g24"] <- d2; X[r4, "g44"] <- d4; X[r4, "b_fish"] <- rx
  if (com_tendencia) {
    X[r1, "tend_bfvl"] <- d$trend; X[r2, "tend_pork"] <- d$trend; X[r4, "tend_fish"] <- d$trend
  }
  y <- c(d$w_bfvl, d$w_pork, d$w_fish)

  Z0 <- cbind(1, as.matrix(d[, inst, drop = FALSE]))
  Z <- kronecker(diag(3), Z0)
  Qz <- crossprod(Z0) / n

  W1 <- solve(kronecker(diag(3), Qz))
  th1 <- solve(t(X) %*% Z %*% W1 %*% t(Z) %*% X, t(X) %*% Z %*% W1 %*% t(Z) %*% y)
  U1 <- matrix(y - X %*% th1, n, 3)
  Sigma <- crossprod(U1) / n

  W2 <- solve(kronecker(Sigma, Qz))
  th2 <- solve(t(X) %*% Z %*% W2 %*% t(Z) %*% X, t(X) %*% Z %*% W2 %*% t(Z) %*% y)
  U2 <- matrix(y - X %*% th2, n, 3)
  gbar <- as.vector(crossprod(Z0, U2)) / n
  D <- crossprod(Z, X) / n
  V <- solve(t(D) %*% W2 %*% D) / n
  J <- as.numeric(n * t(gbar) %*% W2 %*% gbar)
  list(theta = setNames(as.vector(th2), par), se = setNames(sqrt(diag(V)), par),
       J = J, df_J = ncol(Z) - ncol(X))
}

elasticidades <- function(th, w) {
  G <- matrix(0, 4, 4)
  G[1, 1] <- th["g11"]; G[1, 2] <- G[2, 1] <- th["g12"]; G[1, 4] <- G[4, 1] <- th["g14"]
  G[2, 2] <- th["g22"]; G[2, 4] <- G[4, 2] <- th["g24"]; G[4, 4] <- th["g44"]
  for (j in c(1, 2, 4)) G[3, j] <- G[j, 3] <- -sum(G[c(1, 2, 4), j])
  G[3, 3] <- -sum(G[3, c(1, 2, 4)])
  b <- c(th["b_bfvl"], th["b_pork"], 0, th["b_fish"]); b[3] <- -sum(b)
  marsh <- -diag(4) + G / w - outer(b / w, w)
  eta <- 1 + b / w
  comp <- marsh + outer(eta, w)
  S <- w * comp
  list(marsh = marsh, comp = comp, eta = eta,
       max_autovalor = max(eigen((S + t(S)) / 2, symmetric = TRUE, only.values = TRUE)$values))
}

linha <- function(nome, m) {
  el <- elasticidades(m$theta, wbar)
  out <- data.frame(modelo = nome)
  for (i in seq_along(GOODS)) out[[paste0("elast_propria_", GOODS[i])]] <- el$marsh[i, i]
  for (i in seq_along(GOODS)) out[[paste0("elast_propria_comp_", GOODS[i])]] <- el$comp[i, i]
  for (i in seq_along(GOODS)) out[[paste0("eta_", GOODS[i])]] <- el$eta[i]
  out$J <- m$J
  out$gl_J <- m$df_J
  out$p_J <- pchisq(m$J, m$df_J, lower.tail = FALSE)
  out$max_autovalor_slutsky <- el$max_autovalor
  for (g in c("bfvl", "pork", "fish")) {
    nt <- paste0("tend_", g)
    out[[nt]] <- if (nt %in% names(m$theta)) m$theta[[nt]] else NA_real_
    out[[paste0("t_", nt)]] <- if (nt %in% names(m$theta)) m$theta[[nt]] / m$se[[nt]] else NA_real_
  }
  out
}

base <- gmm_hsym(amostra, inst_L1, FALSE)
tend <- gmm_hsym(amostra, c(inst_L1, "trend"), TRUE)

tabela <- rbind(linha("sem_tendencia", base), linha("com_tendencia", tend))
readr::write_csv(tabela, file.path(TABLES, "robustez_tendencia_R.csv"))
print(tabela[, c("modelo", paste0("elast_propria_", GOODS), "J", "p_J", "max_autovalor_slutsky")])
message("Robustez com tendência concluída: output/tables/robustez_tendencia_R.csv")
