/********************************************************************
 Questão 11: conjuntos de confiança Anderson-Rubin (AR)

 Ideia: para cada beta0 candidato, estima-se
   ln_q - beta0*ln_pch = controles + instrumentos + erro
 com erro-padrão robusto e testa-se se os instrumentos excluídos são
 conjuntamente zero. O conjunto dos beta0 NÃO rejeitados forma o
 conjunto de confiança AR.

 Algoritmo (idêntico nas versões Python, R e Stata do pacote):
   1. Varre beta0 em [-max_abs_beta, max_abs_beta] com passo coarse_step.
   2. Agrupa os pontos aceitos (p >= alpha) em componentes contíguas.
      O conjunto AR pode ser uma UNIÃO de intervalos disjuntos; com
      instrumento fraco, tipicamente (-inf, a] U [b, +inf).
   3. Refina cada fronteira interna por bisseção (n_bisect iterações).
   4. Uma componente que encosta em +-max_abs_beta só é declarada
      infinita se p_limit >= alpha. p_limit é o p-valor do teste dos
      instrumentos excluídos no PRIMEIRO ESTÁGIO, que é o limite exato do
      p-valor AR quando |beta0| -> infinito (a estatística de Wald é
      invariante à escala de y_AR).

 Correção em relação à versão anterior: a grade adaptativa partia de
 [-5, 2] e só crescia para a direita quando a região aceita encostava na
 borda direita. Com Z1 (F do primeiro estágio = 2,66), o conjunto AR é
 (-inf, -0,767] U [6,196, +inf), mas apenas a primeira parte era
 reportada.

 Colunas mantidas por compatibilidade com Comparativo/:
   ar_low / ar_high: componente que contém beta0_minp (missing no lado aberto);
   ar_low_grid / ar_high_grid: a mesma componente, limitada a +-max_abs_beta;
   open_left / open_right / empty_interval.
 Colunas novas:
   ar_set: descrição do conjunto inteiro;
   n_components: número de intervalos disjuntos;
   p_limit: p-valor AR quando |beta0| -> infinito;
   set_unbounded: 1 se o conjunto contém as duas caudas.
 Limitação: componentes ou lacunas mais estreitas que coarse_step podem
 não ser detectadas.
********************************************************************/


* Carrega configuração se o script for rodado individualmente.
do "Stata/_load_config_if_needed.do"

use "$PROC/chicken_prepared_stata.dta", clear

di as text _newline "[Stata] Questão 11: conjuntos Anderson-Rubin (varredura + bisseção)"
di as text "[Stata] Modelos avaliados: Z1, Z2 e Z7"

/********************************************************************
 Programa auxiliar: p-valor AR para o beta0 guardado no escalar BNAME.
 Usa um escalar (e não um número no comando) para preservar a precisão
 dupla durante a bisseção.
********************************************************************/
capture program drop ar_pval
program define ar_pval, rclass
    version 15
    syntax varlist(min=1), BNAME(name)

    tempvar yar
    quietly gen double `yar' = ln_q - scalar(`bname') * ln_pch
    quietly regress `yar' ln_y ln_pb `varlist', vce(robust)
    quietly test `varlist'
    return scalar p = r(p)
end

* -------------------------------------------------------------------
* Parâmetros principais.
* -------------------------------------------------------------------
local alpha        = 0.05
local max_abs_beta = 100
local coarse_step  = 0.05
local n_bisect     = 40
local nsteps       = round(2 * `max_abs_beta' / `coarse_step')

local Z1 "z"
local Z2 "z z_sq"
local Z7 "z z_sq z_lag z_lag_sq"

postfile artab ///
    str5 model int N k_inst ///
    double ar_low ar_high ar_low_grid ar_high_grid beta0_minp p_min p_max ///
    double grid_min grid_max grid_step ///
    int n_expand npoints_final open_left open_right empty_interval ///
    int n_components str244 ar_set double p_limit int set_unbounded ///
    using "$TABS/stata_question_11_ar_intervals.dta", replace

foreach m in 1 2 7 {
    local inst  "`Z`m''"
    local model "Z`m'"
    local k_inst : word count `inst'

    di as text _newline "[Stata] AR `model': instrumentos excluídos = `inst'"

    preserve
        keep if !missing(ln_q, ln_pch, ln_y, ln_pb)
        foreach v of local inst {
            keep if !missing(`v')
        }
        quietly count
        local N_ar = r(N)
        di as text "[Stata] AR `model': N = `N_ar'"

        tempfile arbase scan
        quietly save `arbase', replace

        * -----------------------------------------------------------
        * p-valor limite (|beta0| -> infinito) = teste do 1º estágio
        * -----------------------------------------------------------
        quietly regress ln_pch ln_y ln_pb `inst', vce(robust)
        quietly test `inst'
        scalar p_limit = r(p)
        local set_unbounded = (scalar(p_limit) >= `alpha')
        di as text "[Stata] AR `model': p-valor limite (1º estágio) = " %9.6f scalar(p_limit)

        * -----------------------------------------------------------
        * Passo 1: varredura completa em [-max_abs_beta, max_abs_beta]
        * -----------------------------------------------------------
        di as text "[Stata] AR `model': varredura em [-`max_abs_beta', `max_abs_beta'], passo `coarse_step'"
        tempname ph
        postfile `ph' long idx double beta0 p_value using `scan', replace
        forvalues i = 0/`nsteps' {
            scalar b0s = round(-`max_abs_beta' + `i' * `coarse_step', 1e-10)
            ar_pval `inst', bname(b0s)
            post `ph' (`i') (scalar(b0s)) (r(p))
        }
        postclose `ph'

        * -----------------------------------------------------------
        * Passo 2: componentes contíguas de pontos aceitos
        * -----------------------------------------------------------
        use `scan', clear
        sort idx
        local npoints = _N
        gen byte acc   = (p_value >= `alpha')
        gen byte start = acc == 1 & (_n == 1 | acc[_n - 1] == 0)
        gen comp       = sum(start) if acc == 1

        quietly summarize p_value
        scalar p_min = r(min)
        scalar p_max = r(max)
        quietly summarize idx if p_value == scalar(p_max), meanonly
        local imax = r(min)
        scalar beta0_minp = beta0[`imax' + 1]

        quietly count if start == 1
        local ncomp = r(N)
        forvalues k = 1/`ncomp' {
            quietly summarize idx if comp == `k', meanonly
            local i_`k' = r(min)
            local j_`k' = r(max)
        }

        * -----------------------------------------------------------
        * Passo 3: bisseção nas fronteiras internas
        * -----------------------------------------------------------
        use `arbase', clear
        local ar_set ""
        local kmain = 0
        forvalues k = 1/`ncomp' {
            local i = `i_`k''
            local j = `j_`k''
            local ol_`k' = 0
            local or_`k' = 0

            * Fronteira esquerda
            if (`i' == 0) {
                if (`set_unbounded') {
                    scalar low_`k' = .
                    local ol_`k' = 1
                }
                else scalar low_`k' = -`max_abs_beta'
            }
            else {
                scalar lo = round(-`max_abs_beta' + (`i' - 1) * `coarse_step', 1e-10)
                scalar hi = round(-`max_abs_beta' + `i' * `coarse_step', 1e-10)
                forvalues it = 1/`n_bisect' {
                    scalar mid = (scalar(lo) + scalar(hi)) / 2
                    ar_pval `inst', bname(mid)
                    if (r(p) >= `alpha') scalar hi = scalar(mid)
                    else scalar lo = scalar(mid)
                }
                scalar low_`k' = (scalar(lo) + scalar(hi)) / 2
            }

            * Fronteira direita
            if (`j' == `nsteps') {
                if (`set_unbounded') {
                    scalar high_`k' = .
                    local or_`k' = 1
                }
                else scalar high_`k' = `max_abs_beta'
            }
            else {
                scalar lo = round(-`max_abs_beta' + `j' * `coarse_step', 1e-10)
                scalar hi = round(-`max_abs_beta' + (`j' + 1) * `coarse_step', 1e-10)
                forvalues it = 1/`n_bisect' {
                    scalar mid = (scalar(lo) + scalar(hi)) / 2
                    ar_pval `inst', bname(mid)
                    if (r(p) >= `alpha') scalar lo = scalar(mid)
                    else scalar hi = scalar(mid)
                }
                scalar high_`k' = (scalar(lo) + scalar(hi)) / 2
            }

            if ((`i' == 0 | `j' == `nsteps') & !`set_unbounded') {
                di as error "ATENÇÃO: AR `model': componente encosta em +-`max_abs_beta', mas p_limit < alpha;"
                di as error "         o conjunto é limitado e pode se estender além da grade. Aumente max_abs_beta."
            }

            * Texto da componente
            if (`ol_`k'') local txt_lo "(-inf"
            else local txt_lo = "[" + strtrim(string(scalar(low_`k'), "%12.4f"))
            if (`or_`k'') local txt_hi "+inf)"
            else local txt_hi = strtrim(string(scalar(high_`k'), "%12.4f")) + "]"
            if ("`ar_set'" == "") local ar_set "`txt_lo', `txt_hi'"
            else local ar_set "`ar_set' U `txt_lo', `txt_hi'"

            if (`i' <= `imax' & `imax' <= `j' & `kmain' == 0) local kmain = `k'
        }
        if (`ncomp' > 0 & `kmain' == 0) local kmain = 1

        * -----------------------------------------------------------
        * Colunas de saída
        * -----------------------------------------------------------
        if (`ncomp' == 0) {
            local ar_set "vazio"
            scalar ar_low  = .
            scalar ar_high = .
            scalar ar_low_grid  = .
            scalar ar_high_grid = .
            local open_left  = 0
            local open_right = 0
            local empty = 1
        }
        else {
            local open_left  = `ol_`kmain''
            local open_right = `or_`kmain''
            local empty = 0
            scalar ar_low  = scalar(low_`kmain')
            scalar ar_high = scalar(high_`kmain')
            scalar ar_low_grid  = cond(`open_left',  -`max_abs_beta', scalar(low_`kmain'))
            scalar ar_high_grid = cond(`open_right',  `max_abs_beta', scalar(high_`kmain'))
        }

        di as text "[Stata] AR `model': conjunto AR = `ar_set'"
        di as text "[Stata] AR `model': componentes = `ncomp' | beta0 menos rejeitado = " ///
            %9.4f scalar(beta0_minp) " | p_max = " %9.6f scalar(p_max)

    restore

    post artab ("`model'") (`N_ar') (`k_inst') ///
               (scalar(ar_low)) (scalar(ar_high)) (scalar(ar_low_grid)) (scalar(ar_high_grid)) ///
               (scalar(beta0_minp)) (scalar(p_min)) (scalar(p_max)) ///
               (-`max_abs_beta') (`max_abs_beta') (`coarse_step') ///
               (0) (`npoints') (`open_left') (`open_right') (`empty') ///
               (`ncomp') ("`ar_set'") (scalar(p_limit)) (`set_unbounded')
}

postclose artab

use "$TABS/stata_question_11_ar_intervals.dta", clear
export delimited using "$TABS/stata_question_11_ar_intervals.csv", replace

di as text "[Stata] Tabela salva: output/tables/stata_question_11_ar_intervals.csv"
