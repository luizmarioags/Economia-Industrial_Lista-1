"""05 - Diagnóstico dos instrumentos/primeiro estágio."""
from __future__ import annotations
import pandas as pd
import config
from gmm_core import wald_test_excluded, r2_ols, effective_excluded, partial_f_homoskedastic


def _diag(df, y, excluded, spec):
    # Usa só os instrumentos linearmente independentes (ZBOTH tem 3 efetivos de 6;
    # ZNESTALL, 5 de 14). Antes a coluna homocedástica repetia o F robusto.
    eff = effective_excluded(df, config.XVARS, excluded)
    rob = wald_test_excluded(df, y, config.XVARS, eff)
    r2 = r2_ols(df, y, ["cons"] + config.XVARS + eff)
    return {
        "endogenous_variable": y,
        "excluded_instruments": len(excluded),
        "effective_instruments": len(eff),
        "partial_F_homoskedastic": partial_f_homoskedastic(df, y, config.XVARS, eff),
        "robust_Wald_F_manual": rob["F"],
        "first_stage_R2": r2,
        "specification": spec,
    }


def main():
    df = pd.read_pickle(config.OUTDATA / "prepared_data_python.pkl")
    out = pd.DataFrame([
        _diag(df, "neg_price", config.ZBOTH, "simple_logit_both"),
        _diag(df, "neg_price", config.ZNESTALL, "nested_logit"),
        _diag(df, "log_share_within_nest", config.ZNESTALL, "nested_logit"),
    ])
    out.to_pickle(config.OUTDATA / "first_stage_diagnostics_python.pkl")
    out.to_csv(config.OUTDATA / "first_stage_diagnostics_python.csv", index=False)
    print("Diagnósticos de primeiro estágio calculados.")
    return out


if __name__ == "__main__":
    main()
