# Painel "2D HUBBLE" (antes "Observabilidade 2D") do Zabbix da VPS 187. Desde 02/12/2026 junta também os antigos
# "2D Apura" (painel-apura.ps1), "2D Lens" (painel-lens.ps1) e "Performance VPS 2D" (painel-capacidade.ps1). Quatro abas:
#  - Agora: o que está com problema agora? Banco DW (77), problemas abertos de todos os produtos e das VPS, erros nos logs
#  - Produtos: a lista dos produtos (navegador de hosts, o site principal de cada um); clicar num produto abre à
#    direita o detalhe dele: site, uso (uso.py), tempo de resposta, CPU e memória dos containers, erros e problemas
#  - Clientes: a lista dos clientes do Lens e do Apura (navegador por grupo); clicar num cliente abre o uso dele
#  - Servidores: VPS 187 (e 77, quando entrar), memória e CPU por produto, saúde do Zabbix e o banco DW (77)
# Baixar XML e Virada estão fora do monitoramento: não entram em nenhuma aba.
# Item que ainda não existe no Zabbix (dw.conexao, app.log.*, produto.*, uso.*, os do Apura) não quebra o script: o
# cartão sai, o gráfico fica vazio para o host sem o item; refaça o painel depois que o item existir.
# Por padrão só LÊ o Zabbix e grava o painel em JSON local (painel-observabilidade.json, ao lado). -Aplicar grava.
# Uso: powershell -File painel-observabilidade.ps1 [-Aplicar] [-Token <arquivo>]   (Windows PowerShell ou pwsh)
param([switch]$Aplicar, [string]$Token = (Join-Path $env:LOCALAPPDATA '2d-lens-monitor\zabbix-token-vps.txt'))
. (Join-Path $PSScriptRoot 'comum.ps1')

$NOME = '2D HUBBLE'
$NOME_ANTIGO = 'Observabilidade 2D'   # nome até 01/12/2026 (antes ainda "2D · Pregão"); o painel com ele vira o 2D HUBBLE

# Fora do monitoramento (decisão de 02/12/2026)
foreach ($k in @('Baixar XML', 'Virada')) { $PRODUTOS.Remove($k) }
# Produtos da lista da aba Produtos, na ordem: os da VPS 187 e depois os da 77
$ATIVOS = @('2D Hub', 'Alcance', 'Apura', 'Harmonização', 'Lens', 'Opti Web', 'Pregão', 'Evolution',
  'Price', 'Metabase', 'MinIO', 'Raptor', '578', 'Controle DARJ', 'Book Tevah', '2D Acessos')
# O próprio Zabbix também roda em containers na 187 e entra na memória e CPU por produto (aba Servidores)
# (nomes conferidos na descoberta do Docker em 02/12/2026: zabbix-2d-zabbix-server-1, -web-1, -agent-1 e zabbix-2d-postgres-1)
$PRODUTOS['Zabbix'] = @{ sites = @(); containers = [ordered]@{ 'zabbix-2d-zabbix-server-1' = 'Servidor'; 'zabbix-2d-zabbix-web-1' = 'Web'; 'zabbix-2d-postgres-1' = 'Banco' }; filtro = 'zabbix-2d-' }
$VPS77 = 'vps-77'; $ZBX = 'Zabbix server'
$GRUPOS_CLI = @('2D Lens · Clientes', '2D Apura · Clientes')
$TELAS_LENS = @('Visão geral', 'SKUs', 'Produtos', 'Fabricantes', 'Acompanhamento', 'Configuração')
$TELAS_APURA = @('Lançamentos', 'Caixa', 'Achados', 'Despesas', 'Fechamento', 'Outras')

$REGUAS['parados']  = @(@('0', $GRAFITE), @('1', $CR))
$REGUAS['cpuVps']   = @(@('0', $GRAFITE), @('70', $AT), @('90', $CR))     # % da máquina inteira
$REGUAS['carga']    = @(@('0', $GRAFITE), @('6', $AT), @('8', $CR))       # processos na fila; a 187 tem 8 núcleos
$REGUAS['memLivre'] = @(@('0', $CR), @('10', $AT), @('20', $GRAFITE))     # % de memória disponível
$REGUAS['disco']    = @(@('0', $GRAFITE), @('80', $AT), @('90', $CR))     # % do disco em uso
$REGUAS['fila']     = @(@('0', $GRAFITE), @('1', $CR))                    # itens atrasados há mais de 10 min
$REGUAS['cache']    = @(@('0', $GRAFITE), @('70', $AT), @('90', $CR))
$REGUAS['atraso']   = @(@('0', $GRAFITE), @('1', $CR))                    # dias úteis sem a venda esperada (Lens)
$PALETA = @($SINAL, $AZUL, $LILAS, 'E59866', '76D7C4', 'F7DC6F', 'AEB6BF', 'F1948A', '85C1E9', 'D7BDE2')

# Hosts, itens e nomes visíveis: os sites de todos os produtos, as VPS, o Zabbix e os clientes
$ids = @{}; $hosts = @{}
$todosSites = @($PRODUTOS.Values | ForEach-Object { $_.sites })
foreach ($h in (Zabbix 'host.get' @{ filter = @{ host = @($todosSites + $VPS + $VPS77 + $ZBX) }; output = @('hostid', 'host', 'name') })) { $hosts[$h.host] = $h }
$grupos = @{}; foreach ($g in (Zabbix 'hostgroup.get' @{ filter = @{ name = $GRUPOS_CLI }; output = @('groupid', 'name') })) { $grupos[$g.name] = $g.groupid }
$clientes = @{}   # grupo => hosts (nome técnico), na ordem do nome visível
foreach ($g in $grupos.Keys) {
  $cs = @(Zabbix 'host.get' @{ groupids = @($grupos[$g]); output = @('hostid', 'host', 'name') } | Sort-Object name)
  foreach ($h in $cs) { $hosts[$h.host] = $h }; $clientes[$g] = @($cs | ForEach-Object { $_.host })
}
# webitems: os itens dos cenários web (web.test.error...) só vêm com essa opção
foreach ($i in (Zabbix 'item.get' @{ hostids = @($hosts.Values | ForEach-Object { $_.hostid }); webitems = $true; output = @('itemid', 'key_'); selectHosts = @('host') })) { $ids["$($i.hosts[0].host)|$($i.key_)"] = $i.itemid }
$principais = @($ATIVOS | ForEach-Object { @($PRODUTOS[$_].sites)[0] })
foreach ($s in $principais) { if (-not $hosts[$s]) { throw "host não encontrado: $s" } }
# Problemas abertos: os sites de todos os produtos monitorados (187 e 77, não só os da lista) e as VPS
$hostidsProblemas = @($todosSites + $VPS + $VPS77 | Where-Object { $hosts[$_] } | ForEach-Object { $hosts[$_].hostid })

# Itens do coletor.py: conexão da 187 com o banco DW (1/0, a cada 2 min) e, no host do produto (o primeiro site), a
# contagem e o texto das linhas de erro dos logs. $DW e Erros devolvem $null enquanto o item não existe
$DW = "$VPS|dw.conexao"; if (-not $ids[$DW]) { $DW = $null }
function Erros($p, $k) { $c = "$(@($p.sites)[0])|$k"; if ($ids[$c]) { $c } }
# Âncora de um item que segue o navegador: o primeiro site principal que já tem a chave
function Ancora($k) { @($principais | ForEach-Object { "$_|$k" } | Where-Object { $ids[$_] })[0] }

# Grade de 72 colunas, 13 linhas (cabe numa tela 1080p com o seletor de período recolhido)

# Logos publicadas no KB (repositório kb-2d, public/marca/zabbix). Com $ref, o widget segue o navegador e a URL usa
# {HOST.HOST}: cada produto tem o arquivo com o nome do host dele (2d-apura.svg...), e o painel mostra a do clicado.
$MARCA = 'https://kb-2d.vercel.app/marca/zabbix'
function Logo($arquivo, $x, $y, $w, $h, $ref = $null) {
  $fs = @((f 1 'url' "$MARCA/$arquivo"))
  if ($ref) { $fs += (f 1 'override_hostid._reference' "$ref._hostid") }
  @{ type = 'url'; name = 'Logo'; x = $x; y = $y; width = $w; height = $h; view_mode = 1; fields = $fs }
}

# Aba "Agora": o que está com problema agora?
function Agora {
  $series = @(); $colunas = @(); $i = 0
  foreach ($e in $PRODUTOS.GetEnumerator()) {
    $k = Erros $e.Value 'app.log.erros'; if ($k) { $series += @{ itemid = $ids[$k]; cor = $PALETA[$i % 8]; rotulo = $e.Key; agg = 5; intervalo = '1h' }; $i++ }
    $k = Erros $e.Value 'app.log.erro'; if ($k) { $colunas += , @($e.Key, $k) }
  }
  # Linhas 0-5 (ou a altura toda, enquanto o coletor não manda os erros): banco DW numa faixa de uma linha (só quando o
  # item existe; o fundo fica vermelho quando a 187 não alcança o banco) e os problemas abertos
  $h = if ($series.Count -or $colunas.Count) { 6 } else { 13 }
  # Faixa do topo (linhas 0-1): logo do HUBBLE, banco DW (quando o item existe) e a contagem de problemas por gravidade
  $w = @((Logo 'hubble.svg' 0 0 16 2)); $x = 16
  if ($DW) { $w += (Cartao 'Banco DW (77)' $DW 16 0 16 2 0 'ligado' -SoRotulo -corRotulo $PAPEL -tamRotulo 20); $x = 32 }
  $sev = @((f 0 'show_type' 1), (f 0 'layout' 0)); $k = 0   # 1 = só os totais por gravidade (não uma linha por grupo)
  foreach ($hid in $hostidsProblemas) { $sev += (f 3 "hostids.$k" $hid); $k++ }
  $w += @{ type = 'problemsbysv'; name = 'Problemas por gravidade'; x = $x; y = 0; width = 72 - $x; height = 2; view_mode = 0; fields = $sev }
  $w += (Problemas 'Problemas abertos' $hostidsProblemas $null 0 2 72 ($h - 2) 3)
  # Linhas 6-12: erros nos logs (soma por hora) e as últimas linhas de erro, uma coluna por produto
  $larg = if ($series.Count -and $colunas.Count) { 36 } else { 72 }
  if ($series.Count) { $w += (Grafico 'Erros nos logs por produto (por hora)' $series 0 6 $larg 7) }
  if ($colunas.Count) { $w += (Historico 'Últimos erros' $colunas (72 - $larg) 6 $larg 7) }
  @{ name = 'Agora'; widgets = $w }
}

# Aba "Produtos": à esquerda a lista (navegador de hosts com o site principal de cada produto, por nome: não temos
# permissão de pôr tag nem grupo); à direita o detalhe do produto clicado. Os widgets do detalhe apontam para um item
# de um produto qualquer e seguem o navegador (-ref): o Zabbix troca pelo item de mesma chave no host clicado, e o
# widget fica vazio no produto que não tem o item.
# Limite conhecido: o Lens tem chaves próprias (lens.saude.codigo, lens.saude.tempo...; ver Chave() no comum.ps1) e o
# Zabbix só troca o host, não a chave, então os cartões do site ficam vazios no Lens. O gráfico de tempo cobre o Lens
# pelo nome do item ("Tempo de resposta da saúde"); o uso por cliente do Lens fica na aba Clientes.
function Produtos {
  $R = 'PRODS'
  $nav = @((f 1 'reference' $R)); $k = 0
  foreach ($s in $principais) { $nav += (f 1 "hosts.$k" $hosts[$s].name); $k++ }
  # À esquerda: a logo do produto clicado (segue o navegador) em cima da lista
  $w = @((Logo '{HOST.HOST}.svg' 0 0 16 2 $R), @{ type = 'hostnavigator'; name = 'Produtos'; x = 0; y = 2; width = 16; height = 11; view_mode = 0; fields = $nav })
  # Âncora dos cartões do site: o primeiro produto que tem as quatro chaves padrão
  $b = @($principais | Where-Object { $s = $_; @('site.codigo', 'site.tempo', 'web.test.fail[Site]', 'tls.dias' | Where-Object { -not $ids["$s|$_"] }).Count -eq 0 })[0]
  if (-not $b) { throw 'nenhum produto com site.codigo, site.tempo, web.test.fail[Site] e tls.dias para ancorar o detalhe' }
  $nome = $hosts[$b].name
  $somaErros = Ancora 'app.log.erros'; $ultimos = Ancora 'app.log.erro'

  # Linha 0-1: o site agora e no período (mais o total de erros nos logs, quando o coletor já manda)
  $w += @(Faixa @(
      @{ rotulo = 'Situação do site · código HTTP'; chave = "$b|site.codigo"; regua = 'ok' }
      @{ rotulo = 'Tempo agora'; chave = "$b|site.tempo"; casas = 3; regua = 'api' }
      @{ rotulo = 'Falhas no período'; chave = "$b|web.test.fail[Site]"; regua = 'falhas'; agrega = 'soma' }
      @{ rotulo = 'Certificado (dias)'; chave = "$b|tls.dias"; regua = 'tls' }
      @{ rotulo = 'Erros nos logs no período'; chave = $somaErros; regua = 'erros'; agrega = 'soma' }) 16 0 56 2 $R)
  # O uso (uso.py) só existe no Pregão e na Harmonização: aqui ele mostraria "Sem permissão" em todos os outros
  # produtos, então fica na aba Clientes. Linhas 2-6: tempo de resposta, CPU e memória, em gráfico clássico de um item,
  # que troca para o produto clicado (o svggraph ficava preso no produto de referência). O Lens tem chave própria de
  # tempo (lens.saude.tempo) e fica vazio aqui; o tempo dele aparece no cartão e na aba Clientes
  $y = 2; $hg = 5
  $graf = @(
    (GraficoSimples 'Tempo de resposta (s)' "$b|site.tempo" 0 0 0 0 $R)
    (GraficoSimples 'CPU (%, 100% = 1 núcleo)' (Ancora 'produto.cpu') 0 0 0 0 $R)
    (GraficoSimples 'Memória' (Ancora 'produto.memoria') 0 0 0 0 $R)) | Where-Object { $_ }
  $lg = [math]::Floor(56 / $graf.Count); $x = 16
  foreach ($g in $graf) { $g.x = $x; $g.y = $y; $g.width = $(if ($g -eq $graf[-1]) { 72 - $x } else { $lg }); $g.height = $hg; $x += $lg; $w += $g }
  # Linhas 7-12: erros nos logs (por rodada; as últimas linhas, quando já existem) e os problemas do produto no período
  $hErros = if ($ultimos) { 3 } else { 6 }
  $w += @(GraficoSimples 'Erros nos logs (por rodada)' (Ancora 'app.log.erros') 16 7 28 $hErros $R)
  if ($ultimos) { $w += (Historico 'Últimos erros' @(, @('Erro', $ultimos)) 16 10 28 3 -ref $R) }
  $w += (Problemas 'Problemas do produto no período' $null $null 44 7 28 6 2 $R)
  @{ name = 'Produtos'; widgets = $w }
}

# Aba "Clientes": à esquerda os clientes do Lens e do Apura (navegador por grupo de hosts; no Apura, o host
# "Todos os clientes" soma os demais); à direita um bloco de uso por produto (TelaUsabilidade). As chaves do Apura
# (apura.*) e do Lens (lens.*) são diferentes: cada bloco segue o cliente clicado e fica vazio no cliente do outro produto.
# Desde 02/12/2026 cada produto tem o seu navegador (referências próprias): o bloco do Apura segue só a lista do Apura e
# o do Lens só a do Lens, para nenhum bloco ficar com "Sem permissão" quando o cliente clicado é do outro produto.
function Clientes {
  $w = @(); $y = 0; $navs = @(); $graf = @()
  $nota = 'APDEX dos usuários (nota por requisição)'
  if ($hosts['apura-todos'] -and $grupos['2D Apura · Clientes']) {
    $b = @(TelaUsabilidade 'apura' 'apura-todos' 'CLIA' 16 $y 56 $TELAS_APURA 'Apura')
    if ($b.Count) {
      $w += $b; $y += 4
      $navs += , @('CLIA', '2D Apura · Clientes', 'Clientes do Apura'); $graf += , @('CLIA', $hosts['apura-todos'].name, 'Apura')
    }
  }
  else { Write-Host 'Aba Clientes: sem o host apura-todos, o bloco do Apura fica de fora (refaça depois de criar os hosts)' }
  $lens = @($clientes['2D Lens · Clientes'])[0]
  if ($lens) {
    $b = @(TelaUsabilidade 'lens' $lens 'CLIL' 16 $y 56 $TELAS_LENS 'Lens' @(
        @{ rotulo = 'Dados até'; chave = "$lens|lens.dados.fim"; tamValor = 18 }
        @{ rotulo = 'Atraso dos dados (dias úteis)'; chave = "$lens|lens.dados.atraso"; regua = 'atraso' }
        @{ rotulo = 'Visitas por dia (30 dias)'; chave = "$lens|lens.visita.media30d"; casas = 1 }))
    if ($b.Count) {
      $w += $b; $y += 4
      $navs += , @('CLIL', '2D Lens · Clientes', 'Clientes do Lens'); $graf += , @('CLIL', $hosts[$lens].name, 'Lens')
    }
  }
  # Uso do Pregão e da Harmonização (uso.py, pelo log de acesso; ainda sem separar por cliente): faixa fixa, não segue
  # o navegador. Sai enquanto os itens não existem
  $usoProd = @(foreach ($p in @(@('Pregão', '2d-pregao'), @('Harmonização', '2d-harmonizacao'))) {
      @{ rotulo = "$($p[0]) · visitas"; chave = "$($p[1])|uso.visitas"; agrega = 'soma' }
      @{ rotulo = "$($p[0]) · requisições"; chave = "$($p[1])|uso.requisicoes"; agrega = 'soma' }
      @{ rotulo = "$($p[0]) · erros 5xx"; chave = "$($p[1])|uso.erros"; regua = 'erros'; agrega = 'soma' } })
  $b = @(Faixa $usoProd 16 $y 56 2)
  if ($b.Count) { $w += $b; $y += 2 }
  if (-not $w.Count) { Write-Host 'Aba Clientes fica de fora: nenhum cliente com itens de uso'; return }
  # À esquerda: logo e um navegador por produto (o do Apura maior: mais clientes)
  $esq = @(Logo 'hubble.svg' 0 0 16 2); $ny = 2
  for ($i = 0; $i -lt $navs.Count; $i++) {
    $n = $navs[$i]; $alt = if ($navs.Count -eq 1) { 11 } elseif ($i -eq 0) { 7 } else { 4 }
    $esq += @{ type = 'hostnavigator'; name = $n[2]; x = 0; y = $ny; width = 16; height = $alt; view_mode = 0
      fields = @((f 1 'reference' $n[0]), (f 2 'groupids.0' $grupos[$n[1]])) }
    $ny += $alt
  }
  $w = $esq + $w
  # Embaixo: requisições por hora de cada produto, seguindo o cliente clicado na lista dele
  $larg = [math]::Floor(56 / [math]::Max(1, $graf.Count)); $x = 16
  foreach ($g in $graf) {
    $w += (Grafico "$($g[2]) · requisições por hora" @(@{ host = $g[1]; item = $nota; cor = $AZUL; rotulo = 'Requisições'; agg = 4; intervalo = '1h' }) $x $y $(if ($g -eq $graf[-1]) { 72 - $x } else { $larg }) (13 - $y) -ref $g[0])
    $x += $larg
  }
  @{ name = 'Clientes'; widgets = $w }
}

# Aba "Servidores": as VPS (só os itens que existem: o host usa o template "2D · VPS", sem as métricas do template
# Linux, como steal e iowait), memória e CPU por produto, a saúde do Zabbix e o banco DW (77) no período
function Vps($h, $y) {
  $n = $hosts[$h].name
  # Disco: na 187 o agente roda em container e vê a máquina em /hostfs (item do 2D · VPS); na 77 o agente está no
  # sistema e o template Linux descobre a raiz "/"
  $disco = @("$h|vfs.fs.size[/hostfs,pused]", "$h|vfs.fs.dependent.size[/,pused]" | Where-Object { $ids[$_] })[0]
  Faixa @(
    @{ rotulo = "Docker na $n"; chave = "$h|docker.ping"; regua = 'ligado'; SoRotulo = $true; corRotulo = $PAPEL; tamRotulo = 20 }
    @{ rotulo = "$n · containers parados"; chave = "$h|docker.containers.stopped"; regua = 'parados' }
    @{ rotulo = "$n · CPU em uso"; chave = "$h|system.cpu.util"; casas = 1; regua = 'cpuVps' }
    @{ rotulo = "$n · carga (5 min)"; chave = "$h|system.cpu.load[all,avg5]"; casas = 2; regua = 'carga' }
    @{ rotulo = "$n · memória disponível"; chave = "$h|vm.memory.size[pavailable]"; casas = 1; regua = 'memLivre' }
    @{ rotulo = "$n · disco em uso"; chave = $disco; casas = 1; regua = 'disco' }) 0 $y 72 2
}
# Uma série por produto (soma dos containers dele), empilhadas: o topo da pilha é o total da VPS
function PorProduto($sufixo) {
  $i = 0
  foreach ($e in @($PRODUTOS.GetEnumerator() | Where-Object { $_.Value.containers })) {
    @{ host = $VPS_NOME; item = "Container /$($e.Value.filtro)*: $sufixo"; cor = $PALETA[$i % $PALETA.Count]; rotulo = $e.Key; agg = 5; empilhar = $true }; $i++
  }
}
# Na 77: os mesmos pedaços de nome que o coletor.py usa ('padroes': o container é do produto quando o nome contém o
# pedaço), no padrão de nome de item do Zabbix "Container /*<pedaço>*: ...". O Postgres da 77 é o banco DW.
$PRODUTOS77 = [ordered]@{ 'Price' = 'price'; 'Metabase' = 'metabase'; 'MinIO' = 'minio'; 'Raptor' = 'raptor'; '578' = '578'
  'Controle DARJ' = 'darj'; 'Book Tevah' = 'tevah'; '2D Acessos' = 'acessos'; 'Banco DW' = 'postgres' }
function PorProduto77($sufixo) {
  $i = 0
  foreach ($e in $PRODUTOS77.GetEnumerator()) {
    @{ host = $hosts[$VPS77].name; item = "Container /*$($e.Value)*: $sufixo"; cor = $PALETA[$i % $PALETA.Count]; rotulo = $e.Key; agg = 5; empilhar = $true }; $i++
  }
}
function Servidores {
  $w = @(Vps $VPS 0); $y = 2
  if ($hosts[$VPS77]) {
    # linhas 0-3: as duas VPS; 4-6: memória e CPU por produto, 187 à esquerda e 77 à direita
    $w += @(Vps $VPS77 2); $y = 4; $hg = 3
    $w += (Grafico 'Memória por produto · VPS 187 (empilhada)' @(PorProduto 'Memory usage total') 0 $y 18 $hg)
    $w += (Grafico 'CPU por produto · VPS 187 (%, 100% = 1 núcleo)' @(PorProduto 'CPU percent usage') 18 $y 18 $hg)
    $w += (Grafico 'Memória por produto · VPS 77 (empilhada)' @(PorProduto77 'Memory usage total') 36 $y 18 $hg)
    $w += (Grafico 'CPU por produto · VPS 77 (%, 100% = 1 núcleo)' @(PorProduto77 'CPU percent usage') 54 $y 18 $hg)
  }
  else {
    $hg = 7 - $y   # linhas 2-6
    $w += (Grafico 'Memória por produto na VPS 187 (empilhada; 31 GB)' @(PorProduto 'Memory usage total') 0 $y 36 $hg)
    $w += (Grafico 'CPU por produto na VPS 187 (%, empilhada; 100% = 1 núcleo de 8)' @(PorProduto 'CPU percent usage') 36 $y 36 $hg)
  }
  # Linhas 7-8: o monitoramento está funcionando? (e a pior leitura do banco DW no período: 0 = caiu)
  $cart = @(
    @{ rotulo = 'Zabbix · itens atrasados > 10 min'; chave = "$ZBX|zabbix[queue,10m]"; regua = 'fila' }
    @{ rotulo = 'Zabbix · valores por segundo'; chave = "$ZBX|zabbix[wcache,values]"; casas = 1; unidades = '!/s' }
    @{ rotulo = 'Zabbix · cache de configuração'; chave = "$ZBX|zabbix[rcache,buffer,pused]"; casas = 1; regua = 'cache' }
    @{ rotulo = 'Zabbix · cache de histórico'; chave = "$ZBX|zabbix[wcache,history,pused]"; casas = 1; regua = 'cache' }
    @{ rotulo = 'Zabbix · cache de valores'; chave = "$ZBX|zabbix[vcache,buffer,pused]"; casas = 1; regua = 'cache' })
  if ($DW) { $cart += @{ rotulo = 'Banco DW (77) · pior leitura (0 = caiu)'; chave = $DW; regua = 'ligado'; agrega = 'minimo' } }
  $w += @(Faixa $cart 0 7 72 2)
  # Linhas 9-12: valores recebidos e gravados pelo Zabbix e os problemas do Zabbix e das VPS no período
  $w += (Grafico 'Zabbix · valores recebidos e gravados por segundo' @(
      @{ host = $ZBX; item = 'Number of processed values per second'; cor = $SINAL; rotulo = 'Recebidos' }
      @{ host = $ZBX; item = 'Number of values synchronized with the database per second'; cor = $AZUL; rotulo = 'Gravados no banco' }) 0 9 36 4)
  $w += (Problemas 'Problemas do Zabbix e das VPS no período' @($ZBX, $VPS, $VPS77 | Where-Object { $hosts[$_] } | ForEach-Object { $hosts[$_].hostid }) $null 36 9 36 4)
  @{ name = 'Servidores'; widgets = $w }
}

$paginas = @((Agora), (Produtos), (Clientes), (Servidores) | Where-Object { $_ })
$json = Join-Path $PSScriptRoot 'painel-observabilidade.json'
ConvertTo-Json -InputObject @{ name = $NOME; private = 0; auto_start = 0; pages = $paginas } -Depth 14 | Set-Content $json -Encoding UTF8
"Painel montado localmente: $($paginas.Count) abas, $(($paginas | ForEach-Object { $_.widgets.Count } | Measure-Object -Sum).Sum) widgets -> $json"
if (-not $Aplicar) { exit 0 }

$atual = @(Zabbix 'dashboard.get' @{ filter = @{ name = @($NOME, $NOME_ANTIGO) }; output = @('dashboardid') })
if ($atual.Count) { Zabbix 'dashboard.update' @{ dashboardid = $atual[0].dashboardid; name = $NOME; pages = $paginas } | Out-Null; $id = $atual[0].dashboardid }
else { $id = (Zabbix 'dashboard.create' @{ name = $NOME; private = 0; auto_start = 0; pages = $paginas }).dashboardids[0] }
"Aplicado: http://187.77.56.125:6710/zabbix.php?action=dashboard.view&dashboardid=$id"
