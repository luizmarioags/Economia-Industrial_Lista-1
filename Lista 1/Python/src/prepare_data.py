"""Prepara a base chicken para a Lista 1."""
import numpy as np
import pandas as pd
from config import RAW, PROC, log_step, log_vars

def prepare_data() -> pd.DataFrame:
    log_step("Preparação dos dados: iniciando")
    # Lê apenas o .dta. O chicken.csv da pasta raw perdeu os separadores
    # decimais (ex.: Y = 1045600 em vez de 10456,00) e o número de dígitos varia
    # ao longo da série, de modo que nenhuma divisão fixa recupera os valores.
    dta_path = RAW / "chicken.dta"
    if not dta_path.exists():
        raise FileNotFoundError(
            f"Arquivo não encontrado: {dta_path}. O chicken.csv não serve como "
            "substituto: os decimais foram perdidos."
        )
    log_step("Fonte usada: data/raw/chicken.dta")
    df = pd.read_stata(dta_path)

    df.columns = [c.lower() for c in df.columns]

    if "tim" in df.columns and "time" not in df.columns:
        df["time"] = df["tim"]
    if "eatex" in df.columns and "meatex" not in df.columns:
        df["meatex"] = df["eatex"]

    df = df.sort_values("year").reset_index(drop=True)

    df["ln_q"] = np.log(df["q"])
    df["ln_y"] = np.log(df["y"])
    df["ln_pch"] = np.log(df["pchick"] / df["cpi"])
    df["ln_pb"] = np.log(df["pbeef"] / df["cpi"])
    df["z"] = np.log(df["pcor"] / df["cpi"])

    df["z_sq"] = df["z"] ** 2
    df["z_cu"] = df["z"] ** 3
    df["z_lag"] = df["z"].shift(1)
    df["z_lag_sq"] = df["z_lag"] ** 2

    out = PROC / "chicken_prepared_python.csv"
    df.to_csv(out, index=False)
    return df

if __name__ == "__main__":
    prepare_data()
