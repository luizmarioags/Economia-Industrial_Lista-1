/****************************************************************************************
indep_instr: seleciona, na ordem dada, os instrumentos excluídos linearmente
independentes da constante, dos controles e dos instrumentos anteriores.

Uso:  indep_instr <instrumentos>, controls(<controles>)
      -> r(varlist) com os instrumentos efetivos

Por que existe: num único mercado, rival_x = total_x - x - own_x, e total_x é
constante. Os blocos own e rival são, portanto, colineares com a constante e as
características: ZBOTH tem 3 colunas efetivas de 6 e ZNESTALL, 5 de 14. O Stata
nem sempre omite essas colunas automaticamente (os valores com casas decimais
geram resíduos de arredondamento da ordem de 1e-16), e o teste conjunto de todas
as colunas produz um F sem sentido. O critério abaixo é o mesmo usado nas
versões R e Python do pacote.
****************************************************************************************/

capture mata: mata drop _indep_instr()
mata:
void _indep_instr(string scalar ctrl, string scalar inst)
{
    real matrix B, Z
    real colvector z, r
    string rowvector nomes
    string scalar manter
    real scalar j

    B = (J(st_nobs(), 1, 1), st_data(., tokens(ctrl)))
    nomes = tokens(inst)
    Z = st_data(., nomes)
    manter = ""
    for (j = 1; j <= cols(Z); j++) {
        z = Z[., j]
        r = z - B * qrsolve(B, z)
        if (norm(r) > 1e-8 * max((norm(z), 1))) {
            manter = manter + " " + nomes[j]
            B = (B, z)
        }
    }
    st_local("instr_efetivos", strtrim(manter))
}
end

capture program drop indep_instr
program define indep_instr, rclass
    syntax varlist(numeric), CONTrols(varlist numeric)
    local instr_efetivos ""
    mata: _indep_instr("`controls'", "`varlist'")
    local n_lista : word count `varlist'
    local n_efet  : word count `instr_efetivos'
    di as text "[indep_instr] instrumentos efetivos: `n_efet' de `n_lista' (`instr_efetivos')"
    return local varlist "`instr_efetivos'"
    return scalar k = `n_efet'
end
