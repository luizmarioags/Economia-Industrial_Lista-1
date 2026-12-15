/****************************************************************************************
COMENTÁRIOS DETALHADOS
- reg neg_price ... estima o primeiro estágio do preço com sinal negativo contra controles e instrumentos excluídos.
- test aplica o teste conjunto dos instrumentos excluídos no primeiro estágio.
- ivregress 2sls reestima a equação IV necessária para chamar weakivtest.
- weakivtest executa o teste Montiel-Olea--Pflueger no Stata quando o pacote está instalado.
- No nested logit, o primeiro estágio é feito separadamente para neg_price e ln(s_j|g).
- esttab exporta as regressões de primeiro estágio em TEX e CSV.
****************************************************************************************/
/****************************************************************************************
05 - Diagnóstico dos instrumentos. Inclui weakivtest (Montiel-Olea-Pflueger) no Stata.
****************************************************************************************/
use "$OUTDATA/prepared_data_stata.dta", clear

capture drop neg_price
gen double neg_price = -price


global ZOWN "own_cals own_fat own_sugar"
global ZRIVAL "rival_cals rival_fat rival_sugar"
global ZBOTH "$ZOWN $ZRIVAL"
global ZNEST "n_same_nest_other n_rival_nest nest_own_cals nest_own_fat nest_own_sugar nest_rival_cals nest_rival_fat nest_rival_sugar"
global ZNESTALL "$ZOWN $ZRIVAL $ZNEST"

* Diagnóstico só com os instrumentos linearmente independentes: own e rival são
* colineares num único mercado (ver stata/indep_instr.do).
do "$ROOT/stata/indep_instr.do"
indep_instr $ZBOTH, controls($XVARS)
global ZBOTH_EFF "`r(varlist)'"
indep_instr $ZNESTALL, controls($XVARS)
global ZNESTALL_EFF "`r(varlist)'"

* Primeiro estágio do preço com sinal negativo.
reg neg_price $XVARS $ZBOTH_EFF, vce(robust)
eststo FS_neg_price_simple
test $ZBOTH_EFF

* IV + weakivtest MO-P para uma endógena.
ivregress 2sls delta $XVARS (neg_price = $ZBOTH_EFF), vce(robust)
capture noisily weakivtest

* Nested: diagnósticos separados.
reg neg_price $XVARS $ZNESTALL_EFF, vce(robust)
eststo FS_neg_price_nested
test $ZNESTALL_EFF
reg log_share_within_nest $XVARS $ZNESTALL_EFF, vce(robust)
eststo FS_lnsjgnested
test $ZNESTALL_EFF

* IV nested e weakivtest. Para múltiplas endógenas, reportar também testes separados acima.
ivregress 2sls delta $XVARS (neg_price log_share_within_nest = $ZNESTALL_EFF), vce(robust)
capture noisily weakivtest

* Exportação padronizada transferida para 08_standard_tables.do.
* Exportação padronizada transferida para 08_standard_tables.do.
