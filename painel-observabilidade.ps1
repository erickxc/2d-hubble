# Painel "2D HUBBLE" (antes "Observabilidade 2D") do Zabbix da VPS 187: uma aba por produto, todas com o mesmo layout
# (o do Pregão, aprovado em 24/11/2026). A aba faz o papel do filtro de Produto: o seletor de host do Zabbix
# não serve aqui, porque os containers ficam todos no host vps-187 com o nome do produto na chave do item.
#  - Linha do site: código HTTP, tempo agora / média / pico no período, disponibilidade 24 h, certificado
#  - Uma linha por container da VPS 187: CPU e memória (média e pico no período), falta de memória
#  - Gráficos: tempo de resposta (um por site do produto), rede, memória e CPU por container; problemas abertos
# Produtos só com sonda (VPS 77, sem agente) ficam com a parte do site. O Lens entra com as chaves dele; o detalhe
# de APDEX, telas e uso por cliente continua no painel "2D Lens" (montar-painel.ps1, no repositório do Lens).
# Por padrão só LÊ o Zabbix e grava o painel em JSON local (painel-observabilidade.json, ao lado). -Aplicar grava.
# Uso: powershell -File painel-observabilidade.ps1 [-Aplicar] [-Token <arquivo>]   (Windows PowerShell ou pwsh)
param([switch]$Aplicar, [string]$Token = (Join-Path $env:LOCALAPPDATA '2d-lens-monitor\zabbix-token-vps.txt'))
. (Join-Path $PSScriptRoot 'comum.ps1')


$NOME = '2D HUBBLE'
$NOME_ANTIGO = 'Observabilidade 2D'   # nome até 01/12/2026 (antes ainda "2D · Pregão"); o painel com ele vira o 2D HUBBLE


# Abas publicadas por enquanto (24/11/2026); os demais ficam na tabela, prontos para entrar
$ATIVOS = @('2D Hub', 'Alcance', 'Apura', 'Baixar XML', 'Harmonização', 'Lens', 'Opti Web', 'Pregão')
foreach ($k in @($PRODUTOS.Keys)) { if ($k -notin $ATIVOS) { $PRODUTOS.Remove($k) } }

# Itens, ids e nomes visíveis (os gráficos filtram pelo nome VISÍVEL do host)
$ids = @{}; $hosts = @{}
$todosSites = @($PRODUTOS.Values | ForEach-Object { $_.sites })
foreach ($h in (Zabbix 'host.get' @{ filter = @{ host = @($todosSites + $VPS) }; output = @('hostid', 'host', 'name') })) { $hosts[$h.host] = $h }
# webitems: os itens dos cenários web (web.test.error...) só vêm com essa opção
foreach ($i in (Zabbix 'item.get' @{ hostids = @($hosts.Values | ForEach-Object { $_.hostid }); webitems = $true; output = @('itemid', 'key_'); selectHosts = @('host') })) { $ids["$($i.hosts[0].host)|$($i.key_)"] = $i.itemid }
foreach ($s in $todosSites) { if (-not $hosts[$s]) { throw "host não encontrado: $s" } }

# Colunas de erro da sonda de cada site do produto
function ErrosSonda($p) {
  foreach ($s in @($p.sites)) {
    $chaves = if ($p.erros) { $p.erros } else { @('web.test.error[Site]') }
    foreach ($k in $chaves) { , @($(if (@($p.sites).Count -gt 1 -or $chaves.Count -gt 1) { "$($hosts[$s].name) · $(($k -replace '^web\.test\.error\[|\]$','') -replace '^Site$','site')" } else { 'Erro' }), "$s|$k") }
  }
}

# Logo do produto (SVG público do KB, num widget URL; o Zabbix mostra o SVG no tamanho dele) ou, sem logo, o nome
$LOGOS = @{ 'Alcance' = 'alcance-radar'; 'Apura' = 'apura'; 'Harmonização' = 'harmonizacao'; 'Pregão' = 'pregao'; 'Lens' = 'lens' }
function Identidade($nome, $p, $x, $y, $w, $h) {
  if ($LOGOS[$nome]) { return @{ type = 'url'; name = $nome; x = $x; y = $y; width = $w; height = $h; view_mode = 1; fields = @((f 1 'url' "https://kb-2d.vercel.app/marca/zabbix/$($LOGOS[$nome]).svg")) } }
  $s = @($p.sites)[0]
  if ($s) { Cartao $nome "$s|$(Chave $p 'site.codigo')" $x $y $w $h -SoRotulo -corRotulo $PAPEL -tamRotulo 40 }
  else { Cartao $nome "$VPS|docker.container_info.state.running[`"/$(@($p.containers.Keys)[0])`"]" $x $y $w $h -SoRotulo -corRotulo $PAPEL -tamRotulo 40 }
}
# Situação do site principal: "OK" em verde com HTTP 200; o fundo fica vermelho fora disso. O texto não muda
# (trocar "OK" por "Fora" exige um mapa de valores no item, que só quem tem escrita nos hosts cria)
function Situacao($p, $s, $x, $y, $w, $h) { Cartao 'OK' "$s|$(Chave $p 'site.codigo')" $x $y $w $h 0 'ok' -SoRotulo -corRotulo $PAPEL -tamRotulo 40 }

# Uma página por produto. Grade de 72 colunas, 13 linhas (cabe numa tela 1080p com o seletor de período recolhido)
function Pagina($nome, $p) {
  $sites = @($p.sites); $cont = if ($p.containers) { $p.containers } else { [ordered]@{} }
  $w = @()
  $topo = 0
  if ($sites.Count) {
    # Linhas 0-1: logo (ou nome), situação do site principal, disponibilidade e certificado (se tiver HTTPS)
    $s = $sites[0]
    $w += (Identidade $nome $p 0 0 12 2)
    $w += (Situacao $p $s 12 0 12 2)
    $w += (Cartao 'Tempo · agora' "$s|$(Chave $p 'site.tempo')" 24 0 12 2 3 'api')
    $w += (Cartao 'Tempo · pico no período' "$s|$(Chave $p 'site.tempo')" 36 0 12 2 3 'api' pico)
    $w += (Cartao 'Falhas no período' "$s|$(Chave $p 'web.test.fail[Site]')" 48 0 12 2 0 'falhas' soma)
    if ($ids["$s|$(Chave $p 'tls.dias')"]) { $w += (Cartao 'Certificado vence em' "$s|$(Chave $p 'tls.dias')" 60 0 12 2 0 'tls') }
    else { $w += (Cartao 'sem HTTPS' "$s|$(Chave $p 'site.codigo')" 60 0 12 2 -SoRotulo) }
    $topo = 2
  }
  $hostidsSites = @($sites | ForEach-Object { $hosts[$_].hostid })
  $itemTempo = if ($p.itemTempo) { $p.itemTempo } else { 'Tempo de resposta' }
  $serieTempo = @($sites | ForEach-Object -Begin { $i = 0 } -Process { @{ host = $hosts[$_].name; item = $itemTempo; cor = $CORES[$i % 3]; rotulo = $hosts[$_].name }; $i++ })

  # Linhas 10-12, "o que aconteceu": ocorrências (problemas que abriram e fecharam no período) e erros da sonda
  $erros = @(ErrosSonda $p)
  if (-not $cont.Count) {
    $w += (Grafico 'Tempo de resposta' $serieTempo 0 $topo 72 (10 - $topo) '!s')
    $w += (Problemas 'Ocorrências no período' $hostidsSites $null 0 10 36 3)
    $w += (Historico 'Erros da sonda' $erros 36 10 36 3)
    return @{ name = $nome; widgets = $w }
  }

  # À esquerda: uma linha por container. "Falta de memória" fica vermelho se o Docker matou o container por
  # estourar a memória (OOMKilled). Parada com erro já abre problema (template do Docker)
  $y = $topo
  foreach ($e in $cont.GetEnumerator()) {
    $c = "/$($e.Key)"
    $cpu = "$VPS|docker.container_stats.cpu_pct_usage[`"$c`"]"; $mem = "$VPS|docker.container_stats.memory.usage_total[`"$c`"]"
    $w += (Cartao $e.Value "$VPS|docker.container_info.state.running[`"$c`"]" 0 $y 8 2 0 'ligado' -SoRotulo -corRotulo $PAPEL -tamRotulo 24)
    $w += (Cartao 'CPU média' $cpu 8 $y 6 2 1 'cpu' media)
    $w += (Cartao 'CPU pico' $cpu 14 $y 6 2 1 'cpu' pico)
    $w += (Cartao 'Memória média' $mem 20 $y 7 2 1 $null media)
    $w += (Cartao 'Memória pico' $mem 27 $y 7 2 1 $null pico)
    $w += (Cartao 'Falta de memória' "$VPS|docker.container_info.state.oomkilled[`"$c`"]" 34 $y 6 2 0 'oom' -SoRotulo -tamRotulo 12)   # 12 e sem negrito: cabe nas 6 colunas
    $y += 2
  }
  # Abaixo dos containers, até a linha 9: tempo de resposta (o gráfico de rede saiu para dar lugar aos logs)
  if ($y -lt 10 -and $sites.Count) { $w += (Grafico 'Tempo de resposta' $serieTempo 0 $y 40 (10 - $y) '!s') }
  # À direita (do topo à linha 9): memória e CPU por container
  $porCont = { param($suf) $i = 0; foreach ($e in $cont.GetEnumerator()) { @{ host = $VPS_NOME; item = "Container /$($e.Key): $suf"; cor = $CORES[$i % 3]; rotulo = $e.Value }; $i++ } }
  $meio = $topo + [int][math]::Ceiling((10 - $topo) / 2)
  $w += (Grafico 'Memória dos containers' @(& $porCont 'Memory usage total') 40 $topo 32 ($meio - $topo))
  $w += (Grafico 'CPU dos containers (%, 100% = 1 núcleo)' @(& $porCont 'CPU percent usage') 40 $meio 32 (10 - $meio))
  # Linhas 10-12, o que aconteceu no período. "Logs": uma coluna por fonte, linhas pela hora: erros da sonda, logs de
  # requisição (Lens) e os logs de cada container que o coletor.py já envia (app.log[...] no vps-187;
  # container sem o item ainda não tem coluna: refaça o painel depois de ligar o coletor)
  $colLogs = @($erros)
  if ($p.logs) { $colLogs += , @('Requisições', "$($sites[0])|$($p.logs)") }
  foreach ($e in $cont.GetEnumerator()) { $k = "$VPS|app.log[`"$($e.Key)`"]"; if ($ids[$k]) { $colLogs += , @($e.Value, $k) } }
  if ($colLogs.Count) { $w += (Historico 'Logs' $colLogs 0 10 48 3) }
  if ($sites.Count) { $w += (Problemas 'Ocorrências do site' $hostidsSites $null 48 10 12 3) }
  $w += (Problemas 'Ocorrências dos containers' @($hosts[$VPS].hostid) $p.filtro $(if ($sites.Count) { 60 } else { 48 }) 10 $(if ($sites.Count) { 12 } else { 24 }) 3)
  @{ name = $nome; widgets = $w }
}

# Aba "Todos": uma linha por produto (logo, situação, disponibilidade, certificado) e memória e CPU por produto.
# Cartões e não a tabela Top hosts: a tabela deu "erro no sistema" no Zabbix 7.0
function Todos {
  $cols = @('Produto', 'Situação', 'Tempo agora', 'Tempo pico no período', 'Falhas no período', 'Certificado')
  # Linha 0: cabeçalho (cartões só com rótulo, ancorados num item qualquer do primeiro produto)
  $primeiro = @($PRODUTOS.GetEnumerator() | Where-Object { @($_.Value.sites).Count })[0]
  $ancora = "$(@($primeiro.Value.sites)[0])|$(Chave $primeiro.Value 'site.codigo')"
  $w = @(); $x = 0
  foreach ($c in $cols) { $w += (Cartao $c $ancora $x 0 12 1 -SoRotulo -tamRotulo 30); $x += 12 }
  $y = 1
  foreach ($e in $PRODUTOS.GetEnumerator()) {
    $p = $e.Value; $s = @($p.sites)[0]; if (-not $s) { continue }
    $w += (Identidade $e.Key $p 0 $y 12 1)
    $w += (Situacao $p $s 12 $y 12 1)
    $w += (Cartao 'Tempo agora' "$s|$(Chave $p 'site.tempo')" 24 $y 12 1 3 'api' -SoValor)
    $w += (Cartao 'Tempo pico' "$s|$(Chave $p 'site.tempo')" 36 $y 12 1 3 'api' pico -SoValor)
    $w += (Cartao 'Falhas no período' "$s|$(Chave $p 'web.test.fail[Site]')" 48 $y 12 1 0 'falhas' soma -SoValor)
    if ($ids["$s|$(Chave $p 'tls.dias')"]) { $w += (Cartao 'Certificado' "$s|$(Chave $p 'tls.dias')" 60 $y 12 1 0 'tls' -SoValor) }
    else { $w += (Cartao 'sem HTTPS' "$s|$(Chave $p 'site.codigo')" 60 $y 12 1 -SoRotulo -tamRotulo 30) }
    $y++
  }
  # Do fim da grade à linha 12: memória e CPU somadas por produto
  $comCont = @($PRODUTOS.GetEnumerator() | Where-Object { $_.Value.containers })
  $soma = { param($suf) $i = 0; foreach ($e in $comCont) { @{ host = $VPS_NOME; item = "Container /$($e.Value.filtro)*: $suf"; cor = @($SINAL, $AZUL, $LILAS, 'E59866', '76D7C4', 'F7DC6F', 'AEB6BF', 'F1948A')[$i % 8]; rotulo = $e.Key; agg = 5 }; $i++ } }
  $w += (Grafico 'Memória por produto' @(& $soma 'Memory usage total') 0 $y 24 (13 - $y))
  $w += (Grafico 'CPU por produto (%, 100% = 1 núcleo)' @(& $soma 'CPU percent usage') 24 $y 24 (13 - $y))
  $sitesTodos = @($PRODUTOS.Values | ForEach-Object { $_.sites }) | Where-Object { $_ }
  $w += (Problemas 'Ocorrências no período' @($sitesTodos | ForEach-Object { $hosts[$_].hostid }) $null 48 $y 24 (13 - $y))
  @{ name = 'Todos'; widgets = $w }
}

$paginas = @(Todos) + @(foreach ($e in $PRODUTOS.GetEnumerator()) { Pagina $e.Key $e.Value })
$json = Join-Path $PSScriptRoot 'painel-observabilidade.json'
ConvertTo-Json -InputObject @{ name = $NOME; private = 0; auto_start = 0; pages = $paginas } -Depth 14 | Set-Content $json -Encoding UTF8
"Painel montado localmente: $($paginas.Count) abas, $(($paginas | ForEach-Object { $_.widgets.Count } | Measure-Object -Sum).Sum) widgets -> $json"
if (-not $Aplicar) { exit 0 }

$atual = @(Zabbix 'dashboard.get' @{ filter = @{ name = @($NOME, $NOME_ANTIGO) }; output = @('dashboardid') })
if ($atual.Count) { Zabbix 'dashboard.update' @{ dashboardid = $atual[0].dashboardid; name = $NOME; pages = $paginas } | Out-Null; $id = $atual[0].dashboardid }
else { $id = (Zabbix 'dashboard.create' @{ name = $NOME; private = 0; auto_start = 0; pages = $paginas }).dashboardids[0] }
"Aplicado: http://187.77.56.125:6710/zabbix.php?action=dashboard.view&dashboardid=$id"
