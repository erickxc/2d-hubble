# Painel "Performance VPS 2D" (nasceu como "Capacidade e Integridade 2D") do Zabbix da VPS 187 (24/11/2026). Duas abas:
#  - Capacidade: a VPS 187 aguenta? CPU, carga, memória, disco e containers parados; memória e CPU por produto
#    (empilhadas, para ver a soma contra o total da máquina) e a fatia de cada produto.
#  - Zabbix: o monitoramento está funcionando? Fila, caches, valores por segundo, processos e problemas.
# Mesmo estilo e réguas do Observabilidade 2D (comum.ps1). Certificados ficam no Observabilidade.
# Por padrão só LÊ o Zabbix e grava o painel em JSON local (painel-capacidade.json, ao lado). -Aplicar grava.
# Uso: powershell -File painel-capacidade.ps1 [-Aplicar] [-Token <arquivo>]
param([switch]$Aplicar, [string]$Token = (Join-Path $env:LOCALAPPDATA '2d-lens-monitor\zabbix-token-vps.txt'))
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'comum.ps1')

$NOME = 'Performance VPS 2D'
$NOME_ANTIGO = 'Capacidade e Integridade 2D'   # o painel 404 nasceu com esse nome
$ZBX = 'Zabbix server'
# Sites dos produtos do Observabilidade (só para achar os itens); na Capacidade entram todos os que têm container
$ATIVOS = @('2D Hub', 'Alcance', 'Apura', 'Baixar XML', 'Harmonização', 'Lens', 'Opti Web', 'Pregão')
# O próprio Zabbix também roda em containers na 187 e entra na conta da capacidade
$PRODUTOS['Zabbix'] = @{ sites = @(); containers = [ordered]@{ 'zabbix-2d-lens-zabbix-server-1' = 'Servidor'; 'zabbix-2d-lens-postgres-1' = 'Banco' }; filtro = 'zabbix-2d-lens-' }

$hosts = @{}; $ids = @{}
$sites = @($PRODUTOS.GetEnumerator() | Where-Object { $_.Key -in $ATIVOS } | ForEach-Object { @($_.Value.sites)[0] })
foreach ($h in (Zabbix 'host.get' @{ filter = @{ host = @($sites + $VPS + $ZBX) }; output = @('hostid', 'host', 'name') })) { $hosts[$h.host] = $h }
foreach ($i in (Zabbix 'item.get' @{ hostids = @($hosts.Values | ForEach-Object { $_.hostid }); webitems = $true; output = @('itemid', 'key_'); selectHosts = @('host') })) { $ids["$($i.hosts[0].host)|$($i.key_)"] = $i.itemid }

$REGUAS['cpuVps']  = @(@('0', $GRAFITE), @('70', $AT), @('90', $CR))      # % da máquina inteira
$REGUAS['carga']   = @(@('0', $GRAFITE), @('6', $AT), @('8', $CR))        # processos na fila; a VPS tem 8 núcleos
$REGUAS['memLivre'] = @(@('0', $CR), @('10', $AT), @('20', $GRAFITE))     # % de memória disponível
$REGUAS['disco']   = @(@('0', $GRAFITE), @('80', $AT), @('90', $CR))      # % do disco em uso
$REGUAS['parados'] = @(@('0', $GRAFITE), @('1', $CR))
$REGUAS['fila']    = @(@('0', $GRAFITE), @('1', $CR))                     # itens atrasados há mais de 10 min
$REGUAS['cache']   = @(@('0', $GRAFITE), @('70', $AT), @('90', $CR))
$PALETA = @($SINAL, $AZUL, $LILAS, 'E59866', '76D7C4', 'F7DC6F', 'AEB6BF', 'F1948A', '85C1E9', 'D7BDE2')

# Uma série por produto (soma dos containers dele), empilhadas: o topo da pilha é o total da VPS
function PorProduto($sufixo) {
  $i = 0
  foreach ($e in @($PRODUTOS.GetEnumerator() | Where-Object { $_.Value.containers })) {
    @{ host = $VPS_NOME; item = "Container /$($e.Value.filtro)*: $sufixo"; cor = $PALETA[$i % $PALETA.Count]; rotulo = $e.Key; agg = 5; empilhar = $true }; $i++
  }
}
# Pizza: a fatia de cada produto na média do período (soma dos containers do produto)
function Pizza($titulo, $sufixo, $x, $y, $w, $h) {
  $fs = @((f 0 'legend' 1), (f 0 'legend_value' 1), (f 1 'time_period._reference' 'DASHBOARD._timeperiod'))
  $n = 0
  foreach ($e in @($PRODUTOS.GetEnumerator() | Where-Object { $_.Value.containers })) {
    $fs += @((f 0 "ds.$n.dataset_type" 1), (f 1 "ds.$n.hosts.0" $VPS_NOME), (f 1 "ds.$n.items.0" "Container /$($e.Value.filtro)*: $sufixo"),
      (f 1 "ds.$n.color" $PALETA[$n % $PALETA.Count]), (f 0 "ds.$n.aggregate_function" 3), (f 0 "ds.$n.dataset_aggregation" 5), (f 1 "ds.$n.data_set_label" $e.Key))
    $n++
  }
  @{ type = 'piechart'; name = $titulo; x = $x; y = $y; width = $w; height = $h; view_mode = 0; fields = $fs }
}

# ---------- Capacidade (VPS 187) ----------
$v = $VPS
$cap = @(
  (Cartao 'CPU em uso' "$v|system.cpu.util" 0 0 12 2 1 'cpuVps')
  (Cartao 'Carga (5 min) · 8 núcleos' "$v|system.cpu.load[all,avg5]" 12 0 12 2 2 'carga')
  (Cartao 'Memória disponível' "$v|vm.memory.size[pavailable]" 24 0 12 2 1 'memLivre')
  (Cartao 'Memória disponível · mínimo no período' "$v|vm.memory.size[pavailable]" 36 0 12 2 1 'memLivre' minimo)
  (Cartao 'Disco em uso' "$v|vfs.fs.size[/hostfs,pused]" 48 0 12 2 1 'disco')
  (Cartao 'Containers parados' "$v|docker.containers.stopped" 60 0 12 2 0 'parados')
  (Grafico 'Memória por produto (empilhada; a VPS tem 31 GB)' @(PorProduto 'Memory usage total') 0 2 36 6)
  (Grafico 'CPU por produto (%, empilhada; 100% = 1 núcleo, a VPS tem 8)' @(PorProduto 'CPU percent usage') 36 2 36 6)
  (Grafico 'VPS 187 (%)' @(
      @{ host = $VPS_NOME; item = 'Memória disponível'; cor = $SINAL; rotulo = 'Memória disponível' }
      @{ host = $VPS_NOME; item = 'CPU em uso'; cor = $AZUL; rotulo = 'CPU em uso' }
      @{ host = $VPS_NOME; item = 'Disco em uso'; cor = $LILAS; rotulo = 'Disco em uso' }) 0 8 36 5 '%')
  (Pizza 'Memória por produto (média no período)' 'Memory usage total' 36 8 36 5)
)

# ---------- Zabbix (o monitoramento está funcionando?) ----------
$z = $ZBX
$zbx = @(
  (Cartao 'Itens atrasados > 10 min' "$z|zabbix[queue,10m]" 0 0 12 2 0 'fila')
  (Cartao 'Itens na fila' "$z|zabbix[queue]" 12 0 12 2 0)
  (Cartao 'Valores por segundo' "$z|zabbix[wcache,values]" 24 0 12 2 1 -unidades '!/s')
  (Cartao 'Cache de configuração' "$z|zabbix[rcache,buffer,pused]" 36 0 12 2 1 'cache')
  (Cartao 'Cache de histórico' "$z|zabbix[wcache,history,pused]" 48 0 12 2 1 'cache')
  (Cartao 'Cache de valores' "$z|zabbix[vcache,buffer,pused]" 60 0 12 2 1 'cache')
  (Grafico 'Valores recebidos e gravados por segundo' @(
      @{ host = 'Zabbix server'; item = 'Number of processed values per second'; cor = $SINAL; rotulo = 'Recebidos' }
      @{ host = 'Zabbix server'; item = 'Number of values synchronized with the database per second'; cor = $AZUL; rotulo = 'Gravados no banco' }) 0 2 36 5)
  (Grafico 'Processos do Zabbix ocupados (%)' @(
      @{ host = 'Zabbix server'; item = 'Utilization of http poller data collector processes, in %'; cor = $SINAL; rotulo = 'Sondas web' }
      @{ host = 'Zabbix server'; item = 'Utilization of history syncer internal processes, in %'; cor = $AZUL; rotulo = 'Gravação no banco' }
      @{ host = 'Zabbix server'; item = 'Utilization of preprocessing worker internal processes, in %'; cor = $LILAS; rotulo = 'Pré-processamento' }
      @{ host = 'Zabbix server'; item = 'Utilization of trapper data collector processes, in %'; cor = 'E59866'; rotulo = 'Recebimento (coletores)' }) 36 2 36 5 '%')
  (Grafico 'Caches (%)' @(
      @{ host = 'Zabbix server'; item = 'Configuration cache, % used'; cor = $SINAL; rotulo = 'Configuração' }
      @{ host = 'Zabbix server'; item = 'History write cache, % used'; cor = $AZUL; rotulo = 'Histórico' }
      @{ host = 'Zabbix server'; item = 'Value cache, % used'; cor = $LILAS; rotulo = 'Valores' }
      @{ host = 'Zabbix server'; item = 'Trend write cache, % used'; cor = 'E59866'; rotulo = 'Tendências' }) 0 7 36 6 '%')
  (Problemas 'Problemas do Zabbix no período' @($hosts[$ZBX].hostid) $null 36 7 36 6)
)

$paginas = @(@{ name = 'Capacidade'; widgets = $cap }, @{ name = 'Zabbix'; widgets = $zbx })
$json = Join-Path $PSScriptRoot 'painel-capacidade.json'
ConvertTo-Json -InputObject @{ name = $NOME; private = 0; auto_start = 0; pages = $paginas } -Depth 14 | Set-Content $json -Encoding UTF8
"Painel montado localmente: $($paginas.Count) abas, $(($paginas | ForEach-Object { $_.widgets.Count } | Measure-Object -Sum).Sum) widgets -> $json"
if (-not $Aplicar) { exit 0 }

$atual = @(Zabbix 'dashboard.get' @{ filter = @{ name = @($NOME, $NOME_ANTIGO) }; output = @('dashboardid') })
if ($atual.Count) { Zabbix 'dashboard.update' @{ dashboardid = $atual[0].dashboardid; name = $NOME; pages = $paginas } | Out-Null; $id = $atual[0].dashboardid }
else { $id = (Zabbix 'dashboard.create' @{ name = $NOME; private = 0; auto_start = 0; pages = $paginas }).dashboardids[0] }
"Aplicado: http://187.77.56.125:6710/zabbix.php?action=dashboard.view&dashboardid=$id"
