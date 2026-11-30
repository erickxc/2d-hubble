# Partes comuns aos painéis do Zabbix da VPS 187 (Observabilidade 2D e Capacidade e Integridade 2D).
# Carregado com ". (Join-Path $PSScriptRoot 'comum.ps1')" depois do param() do script, que define $Aplicar e $Token.

$ErrorActionPreference = 'Stop'
$zabbix = 'http://187.77.56.125:6710/api_jsonrpc.php'
$tk = (Get-Content $Token -Raw).Trim()
function Zabbix($metodo, $params) {
  if (-not $Aplicar -and $metodo -notmatch '\.get$') { throw "gravação bloqueada sem -Aplicar: $metodo" }
  $corpo = @{ jsonrpc = '2.0'; method = $metodo; params = $params; id = 1 } | ConvertTo-Json -Depth 14 -Compress
  $r = Invoke-RestMethod $zabbix -Method Post -ContentType 'application/json-rpc; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($corpo)) -Headers @{ Authorization = "Bearer $tk" }
  if ($r.error) { throw "$metodo : $($r.error.data)" }
  $r.result
}

$VPS = 'vps-187'; $VPS_NOME = 'VPS 187'

# Produtos: sites (host da sonda; o primeiro alimenta os cartões), containers da VPS 187 (nome => rótulo) e o
# trecho que identifica os problemas desses containers
$PRODUTOS = [ordered]@{
  '2D Acessos'    = @{ sites = @('2d-2d-acessos-api') }
  '2D Hub'        = @{ sites = @('2d-2d-hub'); containers = [ordered]@{ '2d-hub-api-1' = 'API'; '2d-hub-postgres-1' = 'Banco' }; filtro = '2d-hub-' }
  '2Decide'       = @{ sites = @('2d-2decide') }
  '578'           = @{ sites = @('2d-578', '2d-578-api') }
  'Alcance'       = @{ sites = @('2d-alcance', '2d-alcance-77'); containers = [ordered]@{ 'alcance-app' = 'App' }; filtro = 'alcance-app' }
  'Apura'         = @{ sites = @('2d-apura', '2d-apura-api'); containers = [ordered]@{ 'apura-backend' = 'Backend'; 'apura-frontend' = 'Frontend'; 'apura-worker' = 'Worker' }; filtro = 'apura-' }
  'Baixar XML'    = @{ sites = @('2d-baixar-xml'); containers = [ordered]@{ 'baixar-xml' = 'App'; 'baixar-xml-automacao-pendentes' = 'Pendentes'; 'baixar-xml-automacao-solicitados' = 'Solicitados' }; filtro = 'baixar-xml' }
  'Book Tevah'    = @{ sites = @('2d-book-tevah') }
  'Controle BI'   = @{ sites = @('2d-controle-bi') }
  'Controle DARJ' = @{ sites = @('2d-controle-darj', '2d-controle-darj-v2') }
  'Evolution'     = @{ sites = @('2d-evolution-2d'); containers = [ordered]@{ 'evolution-2d-evolution-1' = 'App'; 'evolution-2d-postgres-1' = 'Banco'; 'evolution-2d-redis-1' = 'Redis' }; filtro = 'evolution-2d-' }
  'Harmonização'  = @{ sites = @('2d-harmonizacao', '2d-harmonizacao-187'); containers = [ordered]@{ 'harmonizacao-web' = 'Web' }; filtro = 'harmonizacao-web' }
  # Lens: mesmas medidas com chaves próprias (detalhe de APDEX e uso no painel "2D Lens", id 401)
  'Lens'          = @{ sites = @('2d-lens'); containers = [ordered]@{ '2d-lens' = 'Lens' }; filtro = '2d-lens'
    chaves = @{ 'site.codigo' = 'lens.saude.codigo'; 'site.tempo' = 'lens.saude.tempo'; 'site.disponibilidade.24h' = 'lens.disponibilidade.24h'; 'tls.dias' = 'lens.tls.dias'; 'web.test.fail[Site]' = 'web.test.fail[Saúde do Lens]' }
    itemTempo = 'Tempo de resposta da saúde'; erros = @('web.test.error[Saúde do Lens]', 'web.test.error[Front do Lens]')
    logs = 'lens.logs' }   # uma linha por requisição (rota, status), enviada pelo coletor do Lens
  'Metabase'      = @{ sites = @('2d-metabase') }
  'MinIO'         = @{ sites = @('2d-minio') }
  'Opti Web'      = @{ sites = @('2d-opti-web-187'); containers = [ordered]@{ 'opti-web' = 'Web' }; filtro = 'opti-web' }
  'OptiMarco'     = @{ sites = @('2d-optimarco') }
  'Pregão'        = @{ sites = @('2d-pregao'); containers = [ordered]@{ 'pregao-backend' = 'Backend'; 'pregao-frontend' = 'Frontend'; 'pregao-watcher' = 'Watcher' }; filtro = 'pregao-' }
  'Price'         = @{ sites = @('2d-price', '2d-price-v3', '2d-price-dashboard') }
  'Raptor'        = @{ sites = @('2d-raptor', '2d-file-server-raptor') }
  'Virada'        = @{ sites = @(); containers = [ordered]@{ 'virada-backend-1' = 'Backend'; 'virada-frontend-1' = 'Frontend' }; filtro = 'virada-' }
}

# Paleta da 2D. Fundo neutro quando está tudo bem: a cor só aparece quando algo sai da régua
$GRAFITE = '1A1F26'; $PAPEL = 'F4F2EE'; $CINZA = '9AA0A8'; $SINAL = 'C8F23C'; $AZUL = '7FB3D5'; $LILAS = 'C39BD3'
$CORES = @($SINAL, $AZUL, $LILAS)
$AT = '6B4A0E'; $CR = '6E2121'
$REGUAS = @{
  http   = @(@('0', $CR), @('200', $GRAFITE), @('201', $CR))   # as APIs que respondem 401/404 de propósito ficam vermelhas aqui; o alerta usa {$CODIGOS}
  api    = @(@('0', $GRAFITE), @('1', $AT), @('4', $CR))       # tempo de resposta (s), como no Lens
  disp   = @(@('0', $CR), @('99', $AT), @('99.9', $GRAFITE))   # três noves
  tls    = @(@('0', $CR), @('15', $AT), @('30', $GRAFITE))     # dias; os gatilhos do host avisam em 15 e 5
  ligado = @(@('0', $CR), @('1', $GRAFITE))
  # web.test.fail vale 0 quando a sonda passa e o nº do passo que falhou quando não: a soma no período conta as falhas
  falhas = @(@('0', $GRAFITE), @('1', $AT), @('3', $CR))
  ok     = @(@('0', $CR), @('200', '3F6B1C'), @('201', $CR))   # Situação: verde com 200, vermelho fora disso
  # CPU de container é por núcleo (100% = 1 núcleo; a VPS tem 8 = 800%): âmbar com metade da máquina, vermelho com 6 núcleos
  cpu    = @(@('0', $GRAFITE), @('400', $AT), @('600', $CR))
  oom    = @(@('0', $GRAFITE), @('1', $CR))
}
$FUNCOES = @{ minimo = 1; pico = 2; media = 3; soma = 5; primeiro = 6; ultimo = 7 }
function f($tipo, $nome, $valor) { @{ type = $tipo; name = $nome; value = "$valor" } }

# Cartão (sem barra de título): rótulo pequeno em cinza em cima, valor grande em Papel.
#  -agrega 'media'|'pico': sobre o período do filtro do painel; sem ele, último valor
#  -SoRotulo: só o texto (nome do container, "Falta de memória"), centralizado; o fundo vira vermelho fora da régua
#  -SoValor: só o valor, sem rótulo (grade da aba Todos, onde o rótulo fica no cabeçalho da coluna)
function Cartao($rotulo, $chave, $x, $y, $w, $h, $casas = 0, $regua = $null, $agrega = $null, [switch]$SoRotulo, $corRotulo = $CINZA, $tamRotulo = 16, [switch]$SoValor, $periodo = $null, $unidades = $null, $ref = $null, $tamValor = 34) {
  $id = $ids[$chave]; if (-not $id) { throw "item não encontrado: $chave" }
  $fs = @((f 4 'itemid.0' $id), (f 1 'description' $rotulo), (f 0 'decimal_places' $casas),
    (f 1 'units_color' $CINZA), (f 1 'value_color' $PAPEL), (f 0 'units_show' 1), (f 1 'bg_color' $GRAFITE))
  if (-not $SoValor) { $fs += (f 0 'show.0' 1) }
  if ($SoValor) { $fs += @((f 0 'show.0' 2), (f 0 'value_size' 45), (f 0 'value_bold' 1)) }
  elseif ($SoRotulo) { $fs += @((f 0 'desc_size' $tamRotulo), (f 0 'desc_bold' $(if ($tamRotulo -ge 20) { 1 } else { 0 })), (f 1 'desc_color' $corRotulo), (f 0 'desc_v_pos' 1)) }
  else { $fs += @((f 0 'show.1' 2), (f 0 'desc_v_pos' 0), (f 0 'desc_size' 14), (f 1 'desc_color' $CINZA), (f 0 'value_size' $tamValor), (f 0 'value_bold' 1)) }
  # -ref: segue o seletor de host (filtro de Cliente) com essa referência
  if ($ref) { $fs += (f 1 'override_hostid._reference' "$ref._hostid") }
  if ($chave -match '\|(site|lens\.saude)\.tempo$') { $fs += (f 1 'units' '!s') }   # sempre em segundos ("!" impede o Zabbix de trocar para ms)
  # -periodo @('now/M','now/M'): período fixo (ex.: mês atual) em vez do filtro do painel. -unidades: troca a unidade do item
  if ($agrega) { $fs += (f 0 'aggregate_function' $FUNCOES[$agrega]); if ($periodo) { $fs += @((f 1 'time_period.from' $periodo[0]), (f 1 'time_period.to' $periodo[1])) } else { $fs += (f 1 'time_period._reference' 'DASHBOARD._timeperiod') } }
  if ($unidades) { $fs += (f 1 'units' $unidades) }
  if ($regua) { $k = 0; foreach ($p in $REGUAS[$regua]) { $fs += (f 1 "thresholds.$k.color" $p[1]); $fs += (f 1 "thresholds.$k.threshold" $p[0]); $k++ } }
  @{ type = 'item'; name = $rotulo; x = $x; y = $y; width = $w; height = $h; view_mode = 1; fields = $fs }
}
# Gráfico: cada série é @{ host; item (padrão do nome); cor; rotulo }. A série é a média de 1 min do conjunto,
# com o rótulo curto na legenda (sem isso a legenda mostra "VPS 187: Container /pregao-backend: Me...")
function Grafico($titulo, $series, $x, $y, $w, $h, $unidade = $null, $unidadeDir = $null, $ref = $null) {
  # Eixo a partir de zero: na escala automática, 1,0913 → 1,0917 GB virava uma lupa (variação mínima parecendo salto)
  $fs = @((f 0 'legend' 1), (f 1 'time_period._reference' 'DASHBOARD._timeperiod'), (f 1 'lefty_min' '0'))
  $n = 0
  foreach ($s in $series) {
    $fs += @((f 1 "ds.$n.hosts.0" $s.host), (f 1 "ds.$n.items.0" $s.item), (f 1 "ds.$n.color" $s.cor),
      (f 0 "ds.$n.width" 2), (f 0 "ds.$n.fill" $(if ($s.empilhar) { 5 } else { 1 })), (f 0 "ds.$n.stacked" $(if ($s.empilhar) { 1 } else { 0 })),
      (f 0 "ds.$n.aggregate_function" $(if ($s.agg) { $s.agg } else { 3 })), (f 1 "ds.$n.aggregate_interval" $(if ($s.intervalo) { $s.intervalo } else { '1m' })), (f 0 "ds.$n.aggregate_grouping" 1), (f 1 "ds.$n.data_set_label" $s.rotulo), (f 0 "ds.$n.axisy" $(if ($s.eixo) { 1 } else { 0 })))
    $n++
  }
  if ($unidade) { $fs += @((f 0 'lefty_units' 1), (f 1 'lefty_static_units' $unidade)) }
  # série com eixo = 1 vai para o eixo da direita (ex.: CPU em % à esquerda e tempo em s à direita); $unidadeDir é a unidade dele
  if (@($series | Where-Object { $_.eixo }).Count) { $fs += @((f 0 'righty' 1), (f 1 'righty_min' '0')); if ($unidadeDir) { $fs += @((f 0 'righty_units' 1), (f 1 'righty_static_units' $unidadeDir)) } }
  if ($ref) { $fs += (f 1 'override_hostid._reference' "$ref._hostid") }
  @{ type = 'svggraph'; name = $titulo; x = $x; y = $y; width = $w; height = $h; view_mode = 0; fields = $fs }
}
function Problemas($titulo, $hostids, $filtro, $x, $y, $w, $h) {
  # show 3 = histórico: os problemas que abriram e fecharam no período, com início, fim e duração
  $fs = @((f 0 'show_lines' 25), (f 0 'show' 3)); $k = 0
  foreach ($hid in $hostids) { $fs += (f 3 "hostids.$k" $hid); $k++ }
  if ($filtro) { $fs += (f 1 'problem' $filtro) }
  @{ type = 'problems'; name = $titulo; x = $x; y = $y; width = $w; height = $h; view_mode = 0; fields = $fs }
}
# Histórico de itens de texto: erros da sonda (só gravados quando a sonda falha) e logs. $colunas: @(@(nome, "host|chave"))
function Historico($titulo, $colunas, $x, $y, $w, $h) {
  # sem cabeçalho: em pt_BR o Zabbix escreve "Nome do parâmetro para o nome da página local" no lugar de "Nome"
  $fs = @((f 0 'show_lines' 50), (f 0 'show_column_header' 0), (f 1 'time_period._reference' 'DASHBOARD._timeperiod')); $n = 0
  foreach ($c in $colunas) { if (-not $ids[$c[1]]) { throw "item não encontrado: $($c[1])" }; $fs += @((f 1 "columns.$n.name" $c[0]), (f 4 "columns.$n.itemid" $ids[$c[1]])); $n++ }
  @{ type = 'itemhistory'; name = $titulo; x = $x; y = $y; width = $w; height = $h; view_mode = 0; fields = $fs }
}

# ---------- Tela padrão de usabilidade (a mesma para todo produto) ----------
# Segue o que as ferramentas de mercado mostram numa visão de uso (RUM/APM): volume (visitas, requisições), erros (taxa
# de erro do servidor), tempo (média, p95 e pico) e satisfação (APDEX), e o detalhe por tela. Filtro no topo: um host
# por cliente e um host "Todos os clientes" com a soma. O produto precisa enviar, com o prefixo dele (ex.: apura.):
#   <p>.nota (APDEX, um valor por requisição: a contagem dele é o nº de requisições), <p>.erro e <p>.lenta (0/100 por
#   requisição: a média é o %), <p>.visita (1 por visita), <p>.tempo (s), <p>.ultimo (unixtime),
#   <p>.tela.nota["<Tela>"] (a contagem é o nº de acessos à tela) e <p>.tela.tempo["<Tela>"] (s).
# Quando o produto registrar o tempo de TODA requisição, vale trocar "Tempo · média" por um p95 (percentil calculado).
# $ref: host de referência (o "Todos os clientes"); $grupo: id do grupo de hosts do filtro; $telas: até 6 telas.
function TelaUsabilidade($p, $ref, $grupo, $telas, $R = 'USO') {
  $REGUAS['apdex'] = @(@('0', $CR), @('0.5', $AT), @('0.8', $GRAFITE))   # meta da 2D 0,80
  $REGUAS['tela'] = @(@('0', $GRAFITE), @('2.5', $AT), @('4', $CR))        # s; 2,5 s é o "bom" do LCP (Core Web Vitals)
  $REGUAS['erro'] = @(@('0', $GRAFITE), @('1', $AT), @('5', $CR))          # % de requisições com erro do servidor
  $FUNCOES['conta'] = 4
  $nome = $hosts[$ref].name
  function C($rotulo, $chave, $x, $y, $w, $casas = 2, $regua = $null, $agrega = $null, $tam = 34) {
    if ($ids["$ref|$chave"]) { return (Cartao $rotulo "$ref|$chave" $x $y $w 2 $casas $regua $agrega -ref $R -tamValor $tam) }
    Cartao "$rotulo · sem medição ainda" "$ref|$p.nota" $x $y $w 2 -SoRotulo -tamRotulo 14
  }
  $w = @(
    @{ type = 'hostnavigator'; name = 'Cliente'; x = 0; y = 0; width = 16; height = 4; view_mode = 0; fields = @((f 2 'groupids.0' $grupo), (f 1 'reference' $R)) }
    (C 'Visitas no período' "$p.visita" 16 0 14 0 $null soma)
    (C 'Requisições no período' "$p.nota" 30 0 14 0 $null conta)
    (C 'APDEX · meta 0,80' "$p.nota" 44 0 14 2 'apdex' media)
    (C 'Erros do servidor' "$p.erro" 58 0 14 1 'erro' media)
    (C 'Lentas (mais de 1 s)' "$p.lenta" 16 2 14 1 'erro' media)
    (C 'Tempo · média das lentas' "$p.tempo" 30 2 14 2 'tela' media)
    (C 'Tempo · pico no período' "$p.tempo" 44 2 14 2 $null pico)
    (C 'Último acesso' "$p.ultimo" 58 2 14 0 $null $null 18)
  )
  $i = 0
  foreach ($t in $telas) {
    $w += (C "$t · acessos" "$p.tela.nota[`"$t`"]" (12 * $i) 4 12 0 $null conta)
    $w += (C "$t · tempo" "$p.tela.tempo[`"$t`"]" (12 * $i) 6 12 2 'tela' media)
    $w += (C "$t · APDEX" "$p.tela.nota[`"$t`"]" (12 * $i) 8 12 2 'apdex' media)
    $i++
  }
  $w += (Grafico 'Requisições por hora' @(@{ host = $nome; item = 'APDEX dos usuários (nota por requisição)'; cor = $AZUL; rotulo = 'Requisições'; agg = 4; intervalo = '1h' }) 0 10 24 5 $null $null $R)
  $w += (Grafico 'APDEX (média de 15 min)' @(@{ host = $nome; item = 'APDEX dos usuários (nota por requisição)'; cor = $SINAL; rotulo = 'APDEX'; intervalo = '15m' }) 24 10 24 5 $null $null $R)
  $w += (Grafico 'Tempo de resposta (s)' @(
      @{ host = $nome; item = 'Tempo de resposta (requisições de 0,2 s ou mais)'; cor = $LILAS; rotulo = 'Média de 15 min'; intervalo = '15m' }
      @{ host = $nome; item = 'Tempo de resposta (requisições de 0,2 s ou mais)'; cor = 'E59866'; rotulo = 'Pico de 15 min'; agg = 2; intervalo = '15m' }) 48 10 24 5 '!s' $null $R)
  $w
}

# Chave do item no produto (o Lens tem chaves próprias: lens.saude.codigo em vez de site.codigo...)
function Chave($p, $k) { if ($p.chaves -and $p.chaves[$k]) { $p.chaves[$k] } else { $k } }
