"""Robustez: sistema AIDS com homogeneidade, simetria e tendência linear.

Motivação
---------
Entre 1970 e 2010 as participações mudam muito (pescados: 6,2% -> 14,3%;
frango: 13% -> 23%; bovina: 54% -> 42%), enquanto todos os log-preços crescem
com o tempo (correlação com o ano entre 0,95 e 0,98). Sem tendência, o modelo
atribui aos preços essa mudança de preferências: a elasticidade própria dos
pescados fica positiva (+0,49), a do frango fica em -3,72 e a matriz de Slutsky
tem um autovalor positivo (0,11).

Esta rotina reestima a especificação final da lista (homogeneidade + simetria,
GMM em dois passos com preços defasados) acrescentando um termo tau_g * t em
cada equação estimada, com t = ano - 1990 também usado como instrumento. A
tendência da equação omitida (frango) é -soma das demais, por adding-up.
A especificação pedida na lista continua sendo a principal; esta é apenas um
exercício de robustez.

Saída: output/tables/robustez_tendencia_<TAG>.csv, com uma linha por modelo.
"""

from __future__ import annotations

import numpy as np
import pandas as pd

from .config import AIDSConfig, default_config
from .estimate_aids import build_design, estimate_linear_gmm
from .utils import chi2_sf, write_csv

ANO_CENTRAL = 1990  # média de 1970-2010; só afeta os interceptos.

INST_L1 = ["const", "ln_real_x", "L1_lngp_bfvl", "L1_lngp_pork", "L1_lngp_poult", "L1_lngp_fish"]


def _elasticidades(theta: pd.Series, wbar: np.ndarray) -> dict:
    """Elasticidades nas participações médias (mesmas fórmulas de elasticities_aids)."""
    # Ordem dos bens: bfvl, pork, poult, fish. A linha/coluna do frango vem de adding-up.
    G = np.zeros((4, 4))
    pares = {"g11": (0, 0), "g12": (0, 1), "g14": (0, 3), "g22": (1, 1), "g24": (1, 3), "g44": (3, 3)}
    for nome, (i, j) in pares.items():
        G[i, j] = G[j, i] = theta[nome]
    for j in (0, 1, 3):
        G[2, j] = G[j, 2] = -G[[0, 1, 3], j].sum()
    G[2, 2] = -G[2, [0, 1, 3]].sum()
    b = np.array([theta["b_bfvl"], theta["b_pork"], 0.0, theta["b_fish"]])
    b[2] = -b.sum()

    marsh = -np.eye(4) + G / wbar[:, None] - np.outer(b / wbar, wbar)
    eta = 1.0 + b / wbar
    comp = marsh + np.outer(eta, wbar)
    slutsky = wbar[:, None] * comp
    autovalores = np.linalg.eigvalsh((slutsky + slutsky.T) / 2)
    return {"marsh": marsh, "eta": eta, "comp": comp, "max_autovalor": float(autovalores.max())}


def _linha(nome: str, model, wbar: np.ndarray, goods: tuple[str, ...]) -> dict:
    el = _elasticidades(model.theta, wbar)
    linha = {"modelo": nome}
    for i, g in enumerate(goods):
        linha[f"elast_propria_{g}"] = el["marsh"][i, i]
    for i, g in enumerate(goods):
        linha[f"elast_propria_comp_{g}"] = el["comp"][i, i]
    for i, g in enumerate(goods):
        linha[f"eta_{g}"] = el["eta"][i]
    linha.update({
        "J": model.J,
        "gl_J": model.df_J,
        "p_J": chi2_sf(model.J, model.df_J),
        "max_autovalor_slutsky": el["max_autovalor"],
    })
    for g in ("bfvl", "pork", "fish"):
        nome_t = f"tend_{g}"
        if nome_t in model.theta.index:
            linha[nome_t] = model.theta[nome_t]
            linha[f"t_{nome_t}"] = model.theta[nome_t] / model.se[nome_t]
        else:
            linha[nome_t] = np.nan
            linha[f"t_{nome_t}"] = np.nan
    return linha


def estimate_trend_robustness(cfg: AIDSConfig | None = None) -> pd.DataFrame:
    cfg = cfg or default_config()
    cfg.ensure_dirs()

    dados = pd.read_pickle(cfg.proc_pickle).copy()
    dados["const"] = 1.0
    dados["trend"] = dados["year"] - ANO_CENTRAL

    # Participações médias na amostra completa, como em calculate_elasticities(wbar_sample="full").
    wbar = np.array([dados[f"w_{g}"].mean() for g in cfg.goods])

    cols = ["w_bfvl", "w_pork", "w_fish", "ln_real_x", "trend",
            *[f"lngp_{g}" for g in cfg.goods], *[f"L1_lngp_{g}" for g in cfg.goods]]
    amostra = dados.dropna(subset=cols).reset_index(drop=True)
    n = len(amostra)

    # 1) Especificação da lista (sem tendência), para comparação.
    base = estimate_linear_gmm(build_design(amostra, "hsym", INST_L1, cfg), cfg)

    # 2) Mesma especificação com tendência em cada equação (e como instrumento).
    desenho = build_design(amostra, "hsym", INST_L1 + ["trend"], cfg)
    for i, g in enumerate(cfg.est_goods):
        coluna = np.zeros(n * len(cfg.est_goods))
        coluna[i * n:(i + 1) * n] = amostra["trend"].to_numpy(dtype=float)
        desenho.X[f"tend_{g}"] = coluna
    com_tendencia = estimate_linear_gmm(desenho, cfg)

    tabela = pd.DataFrame([
        _linha("sem_tendencia", base, wbar, cfg.goods),
        _linha("com_tendencia", com_tendencia, wbar, cfg.goods),
    ])
    write_csv(tabela, cfg.tagged_table("robustez_tendencia"))
    print("Robustez com tendência:")
    print(tabela[["modelo", *[f"elast_propria_{g}" for g in cfg.goods], "J", "p_J",
                  "max_autovalor_slutsky"]].round(4).to_string(index=False))
    return tabela


if __name__ == "__main__":
    estimate_trend_robustness()
