/*******************************************************************************
Arquivo: stata/08_robustez_tendencia_stata.do
Objetivo: robustez do modelo final (homogeneidade + simetria) com tendência linear.

Motivação: entre 1970 e 2010 as participações mudam muito (pescados: 6,2% ->
14,3%; frango: 13% -> 23%; bovina: 54% -> 42%), e todos os log-preços crescem
com o tempo (correlação com o ano entre 0,95 e 0,98). Sem tendência, o modelo
atribui aos preços essa mudança de preferências: elasticidade própria dos
pescados positiva (+0,49), do frango em -3,72 e autovalor positivo (0,11) na
matriz de Slutsky.

O script reestima a especificação final da lista com um termo tend_g*trend em
cada equação, com trend = ano - 1990 também como instrumento. A tendência do
frango é -soma das demais (adding-up). É um exercício de robustez: a
especificação pedida na lista continua sendo a principal.

Saída: output/tables/robustez_tendencia_stata.csv (uma linha por modelo), com
as mesmas colunas de robustez_tendencia_PY.csv e robustez_tendencia_R.csv.
*******************************************************************************/

do "stata/00_config_aids.do"                       // Carrega caminhos, macros e opções gerais.
log using "$LOGS/08_robustez_tendencia_stata.log", replace text

* -----------------------------------------------------------------------------
* Elasticidades nas participações médias (mesmas fórmulas de 03_elasticities).
* Lê os parâmetros dos escalares c_*, e a linha/coluna do frango vem de adding-up.
* -----------------------------------------------------------------------------
capture mata: mata drop aids_elast()
mata:
void aids_elast()
{
    real matrix G, E, C, S
    real colvector b, w, eta
    real scalar i, j

    w = (st_numscalar("wbar_bfvl") \ st_numscalar("wbar_pork") \ st_numscalar("wbar_poult") \ st_numscalar("wbar_fish"))
    G = J(4, 4, 0)
    G[1,1] = st_numscalar("c_g11")
    G[1,2] = st_numscalar("c_g12")
    G[2,1] = G[1,2]
    G[1,4] = st_numscalar("c_g14")
    G[4,1] = G[1,4]
    G[2,2] = st_numscalar("c_g22")
    G[2,4] = st_numscalar("c_g24")
    G[4,2] = G[2,4]
    G[4,4] = st_numscalar("c_g44")
    for (j = 1; j <= 4; j++) {
        if (j != 3) {
            G[3,j] = -(G[1,j] + G[2,j] + G[4,j])
            G[j,3] = G[3,j]
        }
    }
    G[3,3] = -(G[3,1] + G[3,2] + G[3,4])

    b = (st_numscalar("c_b_bfvl") \ st_numscalar("c_b_pork") \ 0 \ st_numscalar("c_b_fish"))
    b[3] = -(b[1] + b[2] + b[4])

    E   = -I(4) + G :/ w - (b :/ w) * w'
    eta = 1 :+ b :/ w
    C   = E + eta * w'
    S   = w :* C

    st_numscalar("r_maxeig", max(symeigenvalues((S + S') / 2)))
    for (i = 1; i <= 4; i++) {
        st_numscalar("r_e"   + strofreal(i), E[i,i])
        st_numscalar("r_c"   + strofreal(i), C[i,i])
        st_numscalar("r_eta" + strofreal(i), eta[i])
    }
}
end

* -----------------------------------------------------------------------------
* Grava uma linha da tabela a partir do gmm ativo.
* -----------------------------------------------------------------------------
capture program drop aids_post
program define aids_post
    args nome com_tendencia
    foreach p in g11 g12 g14 g22 g24 g44 b_bfvl b_pork b_fish {
        scalar c_`p' = _b[/`p']
    }
    mata: aids_elast()
    scalar Jm = e(J)
    foreach g in bfvl pork fish {
        if "`com_tendencia'" == "1" {
            scalar tc_`g' = _b[/tend_`g']
            scalar tt_`g' = _b[/tend_`g'] / _se[/tend_`g']
        }
        else {
            scalar tc_`g' = .
            scalar tt_`g' = .
        }
    }
    * Graus de liberdade do J: 3 equações x 6 instrumentos - 12 parâmetros = 6
    * (com tendência: 3 x 7 - 15 = 6).
    post robtab ("`nome'") ///
        (scalar(r_e1)) (scalar(r_e2)) (scalar(r_e3)) (scalar(r_e4)) ///
        (scalar(r_c1)) (scalar(r_c2)) (scalar(r_c3)) (scalar(r_c4)) ///
        (scalar(r_eta1)) (scalar(r_eta2)) (scalar(r_eta3)) (scalar(r_eta4)) ///
        (scalar(Jm)) (6) (chi2tail(6, scalar(Jm))) (scalar(r_maxeig)) ///
        (scalar(tc_bfvl)) (scalar(tt_bfvl)) (scalar(tc_pork)) (scalar(tt_pork)) ///
        (scalar(tc_fish)) (scalar(tt_fish))
end

* -----------------------------------------------------------------------------
* Dados
* -----------------------------------------------------------------------------
use "$PROC_DTA", clear

* Participações médias na amostra completa (mesma escolha de 03_elasticities).
foreach g of global GOODS {
    quietly summarize w_`g', meanonly
    scalar wbar_`g' = r(mean)
}

gen double trend = year - 1990                     // Média de 1970-2010; só afeta os interceptos.

drop if missing(w_bfvl, w_pork, w_fish, lngp_bfvl, lngp_pork, lngp_poult, lngp_fish, ln_real_x, L1_lngp_bfvl, L1_lngp_pork, L1_lngp_poult, L1_lngp_fish, trend)

global Z1  "ln_real_x L1_lngp_bfvl L1_lngp_pork L1_lngp_poult L1_lngp_fish"
global Z1T "$Z1 trend"

postfile robtab str20 modelo ///
    double elast_propria_bfvl elast_propria_pork elast_propria_poult elast_propria_fish ///
    double elast_propria_comp_bfvl elast_propria_comp_pork elast_propria_comp_poult elast_propria_comp_fish ///
    double eta_bfvl eta_pork eta_poult eta_fish ///
    double J gl_J p_J max_autovalor_slutsky ///
    double tend_bfvl t_tend_bfvl tend_pork t_tend_pork tend_fish t_tend_fish ///
    using "$TABLES/robustez_tendencia_stata.dta", replace

* -----------------------------------------------------------------------------
* 1) Especificação da lista (sem tendência), igual a aids_hsym em 02_estimate.
* -----------------------------------------------------------------------------
gmm                                                                          ///
    (eq_bfvl: w_bfvl - {a_bfvl} - {g11}*(lngp_bfvl-lngp_poult) - {g12}*(lngp_pork-lngp_poult) - {g14}*(lngp_fish-lngp_poult) - {b_bfvl}*ln_real_x) ///
    (eq_pork: w_pork - {a_pork} - {g12}*(lngp_bfvl-lngp_poult) - {g22}*(lngp_pork-lngp_poult) - {g24}*(lngp_fish-lngp_poult) - {b_pork}*ln_real_x) ///
    (eq_fish: w_fish - {a_fish} - {g14}*(lngp_bfvl-lngp_poult) - {g24}*(lngp_pork-lngp_poult) - {g44}*(lngp_fish-lngp_poult) - {b_fish}*ln_real_x), ///
    instruments(eq_bfvl: $Z1)                                               ///
    instruments(eq_pork: $Z1)                                               ///
    instruments(eq_fish: $Z1)                                               ///
    winitial(unadjusted, independent) wmatrix(unadjusted) twostep nolog
aids_post "sem_tendencia" 0

* -----------------------------------------------------------------------------
* 2) Mesma especificação com tendência linear em cada equação.
* -----------------------------------------------------------------------------
gmm                                                                          ///
    (eq_bfvl: w_bfvl - {a_bfvl} - {tend_bfvl}*trend - {g11}*(lngp_bfvl-lngp_poult) - {g12}*(lngp_pork-lngp_poult) - {g14}*(lngp_fish-lngp_poult) - {b_bfvl}*ln_real_x) ///
    (eq_pork: w_pork - {a_pork} - {tend_pork}*trend - {g12}*(lngp_bfvl-lngp_poult) - {g22}*(lngp_pork-lngp_poult) - {g24}*(lngp_fish-lngp_poult) - {b_pork}*ln_real_x) ///
    (eq_fish: w_fish - {a_fish} - {tend_fish}*trend - {g14}*(lngp_bfvl-lngp_poult) - {g24}*(lngp_pork-lngp_poult) - {g44}*(lngp_fish-lngp_poult) - {b_fish}*ln_real_x), ///
    instruments(eq_bfvl: $Z1T)                                              ///
    instruments(eq_pork: $Z1T)                                              ///
    instruments(eq_fish: $Z1T)                                              ///
    winitial(unadjusted, independent) wmatrix(unadjusted) twostep nolog
estat overid
aids_post "com_tendencia" 1

postclose robtab

use "$TABLES/robustez_tendencia_stata.dta", clear
export delimited using "$TABLES/robustez_tendencia_stata.csv", replace
list modelo elast_propria_* J p_J max_autovalor_slutsky, noobs abbreviate(24)

log close
