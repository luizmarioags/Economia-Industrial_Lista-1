# Implementação computacional

Este documento descreve como a implementação computacional da Lista 1 foi organizada no repositório. O objetivo é permitir que qualquer pessoa rode os códigos, entenda a sequência dos scripts e saiba onde cada resultado é salvo.

## 1. Organização dos caminhos

A configuração central está em `Stata/config.do`. A raiz do pacote é o diretório de trabalho atual do Stata, que deve ser a pasta `Lista 1/`:

```stata
global ROOT "`c(pwd)'"
```

A partir dela são definidos:

```stata
global RAW  "$ROOT/data/raw"
global PROC "$ROOT/data/processed"
global OUT  "$ROOT/output"
global TABS "$OUT/tables"
global FIGS "$OUT/figures"
global LOGS "$OUT/logs"
```

Por isso, antes de rodar, abra o Stata na pasta `Lista 1/` (ou use `cd` até ela). Se o diretório ativo for outro, as pastas `data/` e `output/` serão procuradas no lugar errado.

## 2. Execução principal

A rotina completa é chamada por:

```stata
cd "caminho/para/Lista 1"
do "Stata/00_master.do"
```

O `00_master.do` executa os scripts em ordem, registra mensagens no console e salva um log geral em:

```text
output/logs/stata_master.log
```

## 3. Preparação da base

O script `01_prepare_data.do` é responsável por:

1. importar a base bruta `data/raw/chicken.dta`;
2. padronizar nomes das variáveis para minúsculas;
3. ordenar a série temporal anual;
4. construir as variáveis logarítmicas da demanda;
5. construir instrumentos contemporâneos, potências e defasagens.

O arquivo `data/raw/chicken.csv` não é usado: ele perdeu os separadores decimais (por exemplo, `Y = 1045600` em vez de `10456,00`) e o número de dígitos varia ao longo da série, de modo que nenhuma divisão fixa recupera os valores corretos. As versões antigas tentavam corrigir a escala dividindo por constantes e erravam, por um fator de 10, `y` a partir de 1964, `pchick` e `cpi` a partir de 1984 e `pcor` em vários anos. Os resultados publicados não foram afetados, porque o `.dta` sempre foi lido primeiro.

A base tratada é salva em dois formatos:

```text
data/processed/chicken_prepared_stata.dta
data/processed/chicken_prepared_stata.csv
```

Também é gerada a base com resíduos e valores ajustados do MQO:

```text
data/processed/chicken_with_ols_residuals_stata.dta
```

Essa base é usada nos gráficos de diagnóstico.

## 4. Estimações principais

O script `02_ols_iv_first_stage.do` cobre três blocos:

### Questão 1 — MQO

Estima a equação de demanda por mínimos quadrados ordinários com erro-padrão robusto:

```stata
reg ln_q ln_pch ln_y ln_pb, vce(robust)
```

São extraídos a elasticidade-preço, erro-padrão, p-valor e intervalo de confiança.

### Questão 3 — 2SLS com `Z1`

Estima a equação estrutural com `ln_pch` instrumentado por `z`:

```stata
ivreg2 ln_q ln_y ln_pb (ln_pch = z), robust first
```

### Questão 4 — primeiro estágio

Estima:

```stata
reg ln_pch z ln_y ln_pb, vce(robust)
```

Depois calcula:

- coeficiente de `z`;
- erro-padrão robusto;
- teste F usual para o instrumento excluído;
- R² parcial do instrumento, residualizando `ln_pch` e `z` contra `ln_y` e `ln_pb`.

## 5. GMM e Hansen J

O script `03_gmm_hansen.do` implementa a questão 5. São estimados dois modelos:

- `GMM_Z1`, com instrumento excluído `{z}`;
- `GMM_Z2`, com instrumentos excluídos `{z, z^2}`.

No caso exatamente identificado, o script compara a estimativa GMM com a estimativa 2SLS. No caso sobreidentificado, o script extrai a estatística J de Hansen e seu valor-p.

Saída:

```text
output/tables/stata_question_05_gmm.csv
```

## 6. Instrumentos alternativos, F efetivo MOP e tabela comparativa

O script `04_alt_instruments_weakiv.do` resolve as questões 6, 8, 9 e 10. Ele define os sete conjuntos de instrumentos `Z1` a `Z7`, estima o primeiro estágio e a equação 2SLS de cada um.

Para cada especificação, são armazenados:

- número de observações;
- número de instrumentos excluídos;
- `beta_p`;
- erro-padrão;
- p-valor de `beta_p`;
- intervalo de confiança convencional;
- F usual do primeiro estágio;
- p-valor do F usual;
- F efetivo de Montiel Olea e Pflueger;
- valores críticos MOP para viés relativo de 5%, 10% e 20%;
- Hansen J e valor-p nos modelos sobreidentificados.

Saídas principais:

```text
output/tables/stata_question_08_first_stage_all.csv
output/tables/stata_question_09_comparative.csv
output/logs/stata_question_06_weakivtest_Z*.txt
```

## 7. Teste J de Hansen

Ainda no `04_alt_instruments_weakiv.do`, a questão 10 recebe uma rotina específica. O código importa a tabela comparativa, mantém apenas os modelos sobreidentificados e calcula os graus de liberdade do teste como:

```text
gl = número de instrumentos excluídos - número de variáveis endógenas
```

Como há uma variável endógena (`ln_pch`), os modelos exatamente identificados não possuem teste J. O script exporta uma tabela em CSV e outra em LaTeX.

Saídas:

```text
output/tables/stata_question_10_hansen_overid.csv
output/tables/stata_question_10_hansen_overid.tex
output/figures/stata_fig12_hansen_pvalues.png
output/figures/stata_fig12_hansen_pvalues.pdf
```

## 8. Intervalos Anderson-Rubin

O script `05_ar_intervals.do` resolve a questão 11. A ideia é testar uma grade de valores candidatos para `beta_p`. Para cada valor candidato `beta0`, constrói-se:

```text
y_AR = ln_q - beta0 * ln_pch
```

Em seguida, testa-se se os instrumentos excluídos são conjuntamente insignificantes na regressão auxiliar de `y_AR` contra controles e instrumentos. O conjunto de valores não rejeitados forma o conjunto de confiança Anderson-Rubin.

Esse conjunto **não precisa ser um intervalo**. Quando o instrumento é fraco, ele pode ser ilimitado e formado por duas semirretas. O algoritmo, idêntico em Stata, R e Python, é:

1. varrer `beta0` em `[-100, 100]` com passo `0,05`;
2. agrupar os valores aceitos em componentes contíguas;
3. refinar cada fronteira por bisseção;
4. declarar uma componente infinita apenas se o p-valor limite for maior que 5%. Quando `|beta0| -> infinito`, o p-valor AR converge para o p-valor do teste dos instrumentos excluídos no primeiro estágio (a estatística de Wald não depende da escala de `y_AR`).

Resultados:

| Modelo | Conjunto AR (95%) | p-valor limite |
|---|---|---|
| `Z1` | `(-inf, -0,7668] U [6,1959, +inf)` | 0,109 |
| `Z2` | vazio | 0,000 |
| `Z7` | vazio | 0,000 |

Para `Z1`, o F do primeiro estágio (2,66) fica abaixo do valor crítico, então os dados não conseguem descartar elasticidades arbitrariamente grandes em módulo. A versão anterior reportava apenas `(-inf, -0,77]`, porque a grade começava em `[-5, 2]` e não procurava a segunda componente. Para `Z2` e `Z7`, o conjunto vazio indica que nenhum `beta0` é compatível com todas as condições de momento, o que é coerente com a rejeição do teste J de Hansen.

A tabela mantém as colunas antigas (`ar_low`, `ar_high`, `open_left`, `open_right`, ...) descrevendo a componente que contém o valor menos rejeitado (`beta0_minp`), e acrescenta `ar_set`, `n_components`, `p_limit` e `set_unbounded`.

Saída:

```text
output/tables/stata_question_11_ar_intervals.csv
```

## 9. Visualizações

O script `06_visualizations.do` gera figuras usadas no relatório:

- séries logarítmicas principais;
- dispersão entre quantidade e preço do frango;
- resíduos do MQO contra valores ajustados;
- comparação visual entre MQO e 2SLS para os conjuntos de instrumentos;
- figura auxiliar de GMM e Hansen J.

Essas figuras são salvas em `output/figures/`.

## 10. Simulação de instrumentos fracos

O script `07_simulation_weak_instruments.do` implementa a questão 14. O desenho da simulação é:

```text
y = beta*x + u
x = pi*z + v
```

com:

- `beta = -1`;
- `pi` variando para representar diferentes forças do instrumento;
- correlação entre `u` e `v`, gerando endogeneidade;
- várias repetições Monte Carlo para cada valor de `pi`.

O script calcula, para cada nível de força do instrumento:

- mediana e quartis (25% e 75%) das estimativas 2SLS;
- mediana das estimativas MQO;
- viés da mediana do 2SLS;
- intervalo interquartil do 2SLS (medida de dispersão);
- F médio do primeiro estágio;
- cobertura do intervalo convencional de 95%.

Mediana e quartis são usados porque, com um único instrumento, o estimador 2SLS não tem média nem variância finitas. Com instrumento fraco, a média e o desvio-padrão das replicações ficam dominados por poucos valores extremos (por exemplo, média 8,09 e desvio-padrão 105 com `pi = 0,05` na versão Python), sem significado estatístico. As colunas antigas (`mean_iv`/`b_iv`, `sd_iv`, `bias_iv`) continuam na tabela para comparação.

Saídas:

```text
output/tables/stata_question_14_simulation.csv
output/figures/stata_fig09_q14_simulacao_instrumentos_fracos.png
output/figures/stata_fig09_q14_simulacao_instrumentos_fracos.pdf
```

## 11. Curva IV com dados observados

O script `08_iv_curve_actual_data.do` constrói uma figura conceitual com os dados efetivos. A ideia é mostrar a razão IV:

```text
beta_IV = delta / gamma
```

em que `delta` é a forma reduzida do instrumento sobre a quantidade e `gamma` é o primeiro estágio do instrumento sobre o preço. Quando `gamma` se aproxima de zero, a razão IV se torna instável.

Saídas:

```text
output/figures/stata_fig10_iv_curve_actual_data.png
output/figures/stata_fig10_iv_curve_actual_data.pdf
```

## 12. O que não está no repositório

Este repositório não contém plots comparativos entre Stata, R e Python. A documentação antiga mencionava esse tipo de comparação, mas essa informação foi removida/substituída porque não corresponde ao pacote atual.
