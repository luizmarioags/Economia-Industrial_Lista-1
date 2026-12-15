"""
Funções econométricas: MQO, 2SLS, GMM, Hansen J, Wald, AR e MOP.
CORREÇÕES APLICADAS:
  - mop_f_eff(): retorna np.nan com aviso quando denominador ~ 0
  - ar_interval(): varredura completa em [-100, 100] + bisseção nas fronteiras;
                   reporta conjuntos AR que são união de intervalos e usa o
                   p-valor limite (primeiro estágio) para decidir se há caudas infinitas
"""
import numpy as np
import pandas as pd
import warnings
from scipy import stats


def pinv(a: np.ndarray) -> np.ndarray:
    return np.linalg.pinv(np.asarray(a, dtype=float))


def add_const(df) -> pd.DataFrame:
    if isinstance(df, np.ndarray):
        df = pd.DataFrame(df)
    out = df.copy()
    out.insert(0, "const", 1.0)
    return out


def ols_hc1(y, x):
    """MQO com variância robusta HC1."""
    y = np.asarray(y, dtype=float).reshape(-1, 1)
    x = np.asarray(x, dtype=float)
    n, k = x.shape
    beta   = pinv(x.T @ x) @ (x.T @ y)
    resid  = (y - x @ beta).reshape(-1)
    fitted = (x @ beta).reshape(-1)
    meat   = (x * resid[:, None]).T @ (x * resid[:, None])
    vcov   = (n / (n - k)) * pinv(x.T @ x) @ meat @ pinv(x.T @ x)
    se     = np.sqrt(np.diag(vcov))
    return {"beta": beta.reshape(-1), "vcov": vcov, "se": se,
            "resid": resid, "fitted": fitted, "n": n, "k": k, "df": n - k}


def wald_test(beta, vcov, r_matrix, r=None, df_denom=None):
    """Teste de Wald robusto para H0: R*beta = r."""
    beta = np.asarray(beta, dtype=float).reshape(-1, 1)
    R    = np.asarray(r_matrix, dtype=float)
    if r is None:
        r = np.zeros((R.shape[0], 1))
    diff = R @ beta - r
    W    = (diff.T @ pinv(R @ vcov @ R.T) @ diff).item()
    q    = R.shape[0]
    F    = W / q
    if df_denom is None:
        pval = stats.chi2.sf(W, q)
    else:
        pval = stats.f.sf(F, q, df_denom)
    return {"W": W, "F": F, "p": pval, "q": q}


def partial_r2(x, controls, instruments):
    """R² parcial dos instrumentos excluídos condicional aos controles."""
    x       = np.asarray(x, dtype=float)
    C       = np.asarray(controls, dtype=float)
    Z       = np.asarray(instruments, dtype=float)
    rx      = ols_hc1(x, C)["resid"]
    rz_cols = []
    for j in range(Z.shape[1]):
        rz_cols.append(ols_hc1(Z[:, j], C)["resid"])
    RZ  = np.column_stack(rz_cols)
    fit = ols_hc1(rx, RZ)
    ssr = np.sum(fit["resid"] ** 2)
    tss = np.sum(rx ** 2)
    return 1.0 - ssr / tss


def mop_f_eff(y_endog, z_excl, x_incl):
    """
    F Efetivo de Montiel Olea-Pflueger — implementação 'na mão'.

    Parâmetros
    ----------
    y_endog : variável endógena (vetor n×1)
    z_excl  : instrumentos excluídos (matriz n×L); SEM constante
    x_incl  : controles incluídos (matriz n×K); DEVE incluir a constante

    Retorna np.nan com aviso se o denominador for numericamente zero.
    """
    y_endog = np.asarray(y_endog, dtype=float).reshape(-1, 1)
    z_excl  = np.asarray(z_excl,  dtype=float)
    x_incl  = np.asarray(x_incl,  dtype=float)

    if z_excl.ndim == 1:
        z_excl = z_excl.reshape(-1, 1)

    n       = x_incl.shape[0]
    k_total = x_incl.shape[1] + z_excl.shape[1]

    # 1. Residualizar endógena e instrumentos excluídos contra os controles.
    y_perp = ols_hc1(y_endog, x_incl)["resid"].reshape(-1, 1)
    z_perp = np.zeros_like(z_excl)
    for j in range(z_excl.shape[1]):
        z_perp[:, j] = ols_hc1(z_excl[:, j], x_incl)["resid"]

    # 2. Primeiro estágio nos resíduos.
    W      = z_perp.T @ z_perp
    pi_hat = pinv(W) @ (z_perp.T @ y_perp)

    # 3. Resíduos do primeiro estágio residualizado.
    v_hat = (y_perp - z_perp @ pi_hat).reshape(-1)

    # 4. Numerador: pi' W pi.
    numerator = (pi_hat.T @ W @ pi_hat).item()

    # 5. Denominador: traço da covariância robusta (HC1).
    dfc         = n / (n - k_total)
    meat        = (z_perp * v_hat[:, None]).T @ (z_perp * v_hat[:, None]) * dfc
    S           = pinv(W) @ meat
    denominator = np.trace(S)

    # 6. Proteção contra denominador zero.
    if abs(denominator) < np.finfo(float).eps * 100:
        warnings.warn("mop_f_eff: denominador numericamente zero — retornando np.nan.")
        return np.nan

    return numerator / denominator


def iv_2sls(y, x, z):
    """2SLS com variância robusta à heterocedasticidade (sandwich HC)."""
    y = np.asarray(y, dtype=float).reshape(-1, 1)
    X = np.asarray(x, dtype=float)
    Z = np.asarray(z, dtype=float)
    n, k = X.shape

    W    = pinv(Z.T @ Z)
    beta = pinv(X.T @ Z @ W @ Z.T @ X) @ (X.T @ Z @ W @ Z.T @ y)
    resid  = (y - X @ beta).reshape(-1)
    fitted = (X @ beta).reshape(-1)

    Qxz  = X.T @ Z / n
    Wn   = pinv(Z.T @ Z / n)
    S    = (Z * resid[:, None]).T @ (Z * resid[:, None]) / n
    A    = Qxz @ Wn @ Qxz.T
    vcov = pinv(A) @ Qxz @ Wn @ S @ Wn @ Qxz.T @ pinv(A) / n
    vcov = (n / (n - k)) * vcov
    se   = np.sqrt(np.diag(vcov))

    return {"beta": beta.reshape(-1), "vcov": vcov, "se": se,
            "resid": resid, "fitted": fitted, "n": n, "k": k, "df": n - k}


def iv_gmm_2step(y, x, z):
    """GMM em dois passos com teste Hansen J."""
    y = np.asarray(y, dtype=float).reshape(-1, 1)
    X = np.asarray(x, dtype=float)
    Z = np.asarray(z, dtype=float)
    n, k = X.shape
    l = Z.shape[1]

    # Passo 1
    W1    = pinv(Z.T @ Z / n)
    beta1 = pinv(X.T @ Z @ W1 @ Z.T @ X) @ (X.T @ Z @ W1 @ Z.T @ y)
    u1    = (y - X @ beta1).reshape(-1)

    # Passo 2
    S     = (Z * u1[:, None]).T @ (Z * u1[:, None]) / n
    W2    = pinv(S)
    beta2 = pinv(X.T @ Z @ W2 @ Z.T @ X) @ (X.T @ Z @ W2 @ Z.T @ y)
    u2    = (y - X @ beta2).reshape(-1)

    Qxz  = X.T @ Z / n
    S2   = (Z * u2[:, None]).T @ (Z * u2[:, None]) / n
    A    = Qxz @ W2 @ Qxz.T
    vcov = pinv(A) @ Qxz @ W2 @ S2 @ W2 @ Qxz.T @ pinv(A) / n
    vcov = (n / (n - k)) * vcov
    se   = np.sqrt(np.diag(vcov))

    # Hansen J
    gbar = np.mean(Z * u2[:, None], axis=0).reshape(-1, 1)
    df_j = l - k
    J    = (n * gbar.T @ W2 @ gbar).item()
    p_j  = stats.chi2.sf(J, df_j) if df_j > 0 else np.nan

    return {"beta": beta2.reshape(-1), "vcov": vcov, "se": se, "resid": u2,
            "n": n, "k": k, "l": l,
            "hansen_J":  J    if df_j > 0 else np.nan,
            "hansen_p":  p_j,
            "hansen_df": df_j}


def mop_cv_tsls_lista1(model: str) -> dict:
    """
    Valores críticos TSLS do weakivtest/Stata para os modelos Z1-Z7.

    Observação:
    Estes valores vêm dos escalares r(c_TSLS_5), r(c_TSLS_10) e r(c_TSLS_20)
    reportados pelo weakivtest no log do Stata desta aplicação. Em Python puro,
    esta função não recalcula a distribuição tabulada de Montiel Olea-Pflueger;
    ela apenas registra os valores críticos usados na comparação do pacote.

    Se a amostra, a lista de instrumentos ou o desenho do exercício mudar,
    atualize esta tabela ou retorne np.nan.
    """
    cv_tab = {
        "Z1": {"cv5": 37.418, "cv10": 23.109, "cv20": 15.062},
        "Z2": {"cv5": 23.816, "cv10": 15.080, "cv20": 10.117},
        "Z3": {"cv5": 28.391, "cv10": 17.476, "cv20": 11.370},
        "Z4": {"cv5": 37.418, "cv10": 23.109, "cv20": 15.062},
        "Z5": {"cv5": 18.452, "cv10": 11.808, "cv20":  8.050},
        "Z6": {"cv5": 10.947, "cv10":  7.572, "cv20":  5.605},
        "Z7": {"cv5": 27.595, "cv10": 16.774, "cv20": 10.773},
    }
    return cv_tab.get(str(model).upper(), {"cv5": np.nan, "cv10": np.nan, "cv20": np.nan})


def ar_pvalue_factory(data: pd.DataFrame, inst_vars):
    """
    Prepara a função beta0 -> p-valor do teste Anderson-Rubin (Wald robusto HC1, F).

    Para cada beta0 candidato, regride-se y_AR = ln_q - beta0*ln_pch em
    constante + controles (ln_y, ln_pb) + instrumentos excluídos e testa-se
    conjuntamente que os coeficientes dos instrumentos são zero.

    Retorna também p_limit: o limite do p-valor AR quando |beta0| -> infinito.
    Como a estatística de Wald é invariante à escala de y_AR, esse limite é
    exatamente o p-valor do teste dos instrumentos excluídos no primeiro
    estágio (ln_pch em controles + instrumentos). Se p_limit >= alpha, o
    conjunto AR é ilimitado: contém as duas caudas (-inf, a] e [b, +inf).
    """
    inst_vars = list(inst_vars)
    keep = ["ln_q", "ln_pch", "ln_y", "ln_pb"] + inst_vars
    d = data[keep].dropna().copy()
    if d.empty:
        raise ValueError("ar_interval: nenhuma observação completa para as variáveis informadas.")

    X_ar = add_const(d[["ln_y", "ln_pb"] + inst_vars])
    x_cols = list(X_ar.columns)
    R = np.zeros((len(inst_vars), X_ar.shape[1]))
    for j, var in enumerate(inst_vars):
        R[j, x_cols.index(var)] = 1
    x_np = X_ar.to_numpy()
    ln_q = d["ln_q"].to_numpy()
    ln_pch = d["ln_pch"].to_numpy()

    def p_of(y):
        fit = ols_hc1(y, x_np)
        return wald_test(fit["beta"], fit["vcov"], R, df_denom=fit["df"])["p"]

    def pval(b0: float) -> float:
        return p_of(ln_q - b0 * ln_pch)

    p_limit = p_of(ln_pch)
    return pval, p_limit, int(len(d))


def ar_interval(data: pd.DataFrame, inst_vars, alpha: float = 0.05,
                max_abs_beta: float = 100.0, coarse_step: float = 0.05,
                n_bisect: int = 40, verbose: bool = True) -> dict:
    """
    Conjunto de confiança Anderson-Rubin por varredura completa + refinamento.

    Algoritmo (idêntico nas versões Python, R e Stata do pacote):
      1. Varre beta0 em [-max_abs_beta, max_abs_beta] com passo coarse_step.
      2. Agrupa os pontos aceitos (p >= alpha) em componentes contíguas.
         O conjunto AR pode ser uma UNIÃO de intervalos disjuntos — com
         instrumento fraco, tipicamente (-inf, a] U [b, +inf).
      3. Refina cada fronteira interna por bisseção entre o último ponto
         rejeitado e o primeiro aceito (n_bisect iterações).
      4. Uma componente que encosta em +-max_abs_beta é declarada aberta
         (infinita) somente se p_limit >= alpha, em que p_limit é o p-valor
         do primeiro estágio, limite exato do p-valor AR quando |beta0| -> inf.

    Colunas mantidas por compatibilidade com os scripts de Comparativo/:
      ar_low, ar_high          componente que contém beta0_minp (NaN no lado aberto)
      ar_low_grid, ar_high_grid a mesma componente, limitada a +-max_abs_beta
      open_left, open_right    componente principal aberta à esquerda/direita
      empty_interval           nenhum beta0 aceito
    Colunas novas:
      ar_set                   descrição do conjunto inteiro, ex. "(-inf, -0.7668] U [6.1959, +inf)"
      n_components             número de intervalos disjuntos
      p_limit                  p-valor AR quando |beta0| -> infinito
      set_unbounded            conjunto contém as duas caudas
    Limitação: componentes ou lacunas mais estreitas que coarse_step podem
    não ser detectadas.
    """
    inst_vars = list(inst_vars)
    label = "+".join(inst_vars)
    pval, p_limit, n_obs = ar_pvalue_factory(data, inst_vars)
    B = float(max_abs_beta)

    n_steps = int(round(2 * B / coarse_step))
    grid = np.round(-B + coarse_step * np.arange(n_steps + 1), 10)
    pvals = np.array([pval(b) for b in grid])
    acc = pvals >= alpha

    imax = int(np.nanargmax(pvals))
    beta0_minp = float(grid[imax])
    p_min = float(np.nanmin(pvals))
    p_max = float(np.nanmax(pvals))
    set_unbounded = bool(p_limit >= alpha)

    def bisect(lo_b, hi_b, lo_acc):
        """Fronteira entre lo_b e hi_b; lo_acc indica se lo_b é aceito."""
        for _ in range(n_bisect):
            mid = 0.5 * (lo_b + hi_b)
            if (pval(mid) >= alpha) == lo_acc:
                lo_b = mid
            else:
                hi_b = mid
        return 0.5 * (lo_b + hi_b)

    comps = []  # lista de (low, high, open_left, open_right)
    i = 0
    n = grid.size
    while i < n:
        if not acc[i]:
            i += 1
            continue
        j = i
        while j + 1 < n and acc[j + 1]:
            j += 1
        if i == 0:
            low, o_left = (-np.inf, True) if set_unbounded else (grid[0], False)
        else:
            low, o_left = bisect(grid[i - 1], grid[i], False), False
        if j == n - 1:
            high, o_right = (np.inf, True) if set_unbounded else (grid[-1], False)
        else:
            high, o_right = bisect(grid[j], grid[j + 1], True), False
        comps.append((float(low), float(high), o_left, o_right, int(i), int(j)))
        i = j + 1

    def fmt(c):
        lo = "(-inf" if np.isinf(c[0]) else f"[{c[0]:.4f}"
        hi = "+inf)" if np.isinf(c[1]) else f"{c[1]:.4f}]"
        return f"{lo}, {hi}"

    empty = len(comps) == 0
    ar_set = "vazio" if empty else " U ".join(fmt(c) for c in comps)

    if empty:
        main = None
    else:
        main = next((c for c in comps if c[4] <= imax <= c[5]), comps[0])

    if not empty:
        for c in comps:
            if (c[4] == 0 or c[5] == n - 1) and not set_unbounded:
                warnings.warn(
                    f"ar_interval [{label}]: componente encosta em +-{B:g}, mas p_limit={p_limit:.4f} < alpha; "
                    f"o conjunto é limitado e pode se estender além da grade. Aumente max_abs_beta."
                )

    if verbose:
        print(f"ar_interval [{label}]: conjunto AR = {ar_set} | p_limit = {p_limit:.6f} | "
              f"componentes = {len(comps)}")

    return {
        "N": n_obs,
        "ar_low": np.nan if empty or main[2] else main[0],
        "ar_high": np.nan if empty or main[3] else main[1],
        "ar_low_grid": np.nan if empty else max(main[0], -B),
        "ar_high_grid": np.nan if empty else min(main[1], B),
        "beta0_minp": beta0_minp,
        "p_min": p_min,
        "p_max": p_max,
        "grid_min": -B,
        "grid_max": B,
        "grid_step": float(coarse_step),
        "n_expand": 0,
        "npoints_final": int(n),
        "open_left": bool(False if empty else main[2]),
        "open_right": bool(False if empty else main[3]),
        "empty_interval": bool(empty),
        "n_components": int(len(comps)),
        "ar_set": ar_set,
        "p_limit": float(p_limit),
        "set_unbounded": set_unbounded,
    }
