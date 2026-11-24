# Painel "2D Apura" do Zabbix da VPS 187 (24/11/2026): o que é só do Apura, sem repetir o Observabilidade 2D.
#  - Backend de verdade: a sonda "Apura · API" chama /api/health sem login e recebe 401, mas a resposta passa pelo
#    backend; o tempo dela mede o backend (a sonda do site mede só a página).
#  - Memória no início do período x agora, por container: crescimento sem queda é sinal de vazamento (worker e backend
#    foram de 4,3 → 5,0 GB e 1,8 → 2,7 GB no dia 24/11, com picos de 10 e 5 GB).
#  - Worker x backend no mesmo gráfico: CPU do worker (%) e tempo do backend (s), para ver se um puxa o outro.
#  - Saúde pelo healthcheck do Docker (backend e worker têm; o frontend não).
#  - Logs: erros das duas sondas e, com o coletor.py apura rodando, os logs de cada container.
# Por padrão só LÊ o Zabbix e grava o painel em JSON local (painel-apura.json, ao lado). -Aplicar grava.
# Uso: powershell -File painel-apura.ps1 [-Aplicar] [-Token <arquivo>]
param([switch]$Aplicar, [string]$Token = (Join-Path $env:LOCALAPPDATA '2d-lens-monitor\zabbix-token-vps.txt'))
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'comum.ps1')

$NOME = '2D Apura'
$P = $PRODUTOS['Apura']
$SITE = $P.sites[0]; $API = $P.sites[1]   # 2d-apura (página) e 2d-apura-api (backend)

$hosts = @{}; $ids = @{}
foreach ($h in (Zabbix 'host.get' @{ filter = @{ host = @($P.sites + $VPS) }; output = @('hostid', 'host', 'name') })) { $hosts[$h.host] = $h }
foreach ($i in (Zabbix 'item.get' @{ hostids = @($hosts.Values | ForEach-Object { $_.hostid }); webitems = $true; output = @('itemid', 'key_'); selectHosts = @('host') })) { $ids["$($i.hosts[0].host)|$($i.key_)"] = $i.itemid }

# Healthcheck do Docker: 1 iniciando, 2 com problema, 3 saudável, 4 sem healthcheck
$REGUAS['saude'] = @(@('0', $CR), @('1', $AT), @('2', $CR), @('3', '3F6B1C'), @('4', $GRAFITE))
$c = { param($nome, $campo) "$VPS|docker.$campo[`"/$nome`"]" }

# Linhas 0-1: logo, situação do site, backend agora e pico, falhas das duas sondas no período
$w = @(
  @{ type = 'url'; name = 'Apura'; x = 0; y = 0; width = 12; height = 2; view_mode = 1; fields = @((f 1 'url' 'https://kb-2d.vercel.app/marca/zabbix/apura.svg')) }
  (Cartao 'OK' "$SITE|site.codigo" 12 0 12 2 0 'ok' -SoRotulo -corRotulo $PAPEL -tamRotulo 40)
  (Cartao 'Backend · tempo agora' "$API|site.tempo" 24 0 12 2 3 'api')
  (Cartao 'Backend · pico no período' "$API|site.tempo" 36 0 12 2 3 'api' pico)
  (Cartao 'Falhas do site no período' "$SITE|web.test.fail[Site]" 48 0 12 2 0 'falhas' soma)
  (Cartao 'Falhas do backend no período' "$API|web.test.fail[Site]" 60 0 12 2 0 'falhas' soma)
)
# Linhas 2-7, à esquerda: uma linha por container. O nome fica verde quando o healthcheck diz saudável
$y = 2
foreach ($e in $P.containers.GetEnumerator()) {
  $n = $e.Key
  $w += (Cartao $e.Value (& $c $n 'container_info.state.health') 0 $y 8 2 0 'saude' -SoRotulo -corRotulo $PAPEL -tamRotulo 24)
  $w += (Cartao 'CPU média' (& $c $n 'container_stats.cpu_pct_usage') 8 $y 8 2 1 'cpu' media)
  $w += (Cartao 'CPU pico' (& $c $n 'container_stats.cpu_pct_usage') 16 $y 8 2 1 'cpu' pico)
  $w += (Cartao 'Memória · início do período' (& $c $n 'container_stats.memory.usage_total') 24 $y 8 2 1 $null primeiro)
  $w += (Cartao 'Memória · agora' (& $c $n 'container_stats.memory.usage_total') 32 $y 8 2 1)
  $y += 2
}
# À direita, linhas 2-7: memória do worker e do backend (crescimento contínuo = vazamento)
$w += (Grafico 'Memória do worker e do backend' @(
    @{ host = $VPS_NOME; item = 'Container /apura-worker: Memory usage total'; cor = $SINAL; rotulo = 'Worker' }
    @{ host = $VPS_NOME; item = 'Container /apura-backend: Memory usage total'; cor = $AZUL; rotulo = 'Backend' }) 40 2 32 6)
# Linhas 8-12: worker x backend e logs
$w += (Grafico 'CPU do worker (%) × tempo do backend (s)' @(
    @{ host = $VPS_NOME; item = 'Container /apura-worker: CPU percent usage'; cor = $SINAL; rotulo = 'CPU do worker' }
    @{ host = $hosts[$API].name; item = 'Tempo de resposta'; cor = $LILAS; rotulo = 'Tempo do backend'; eixo = 1 }) 0 8 40 5 '%' '!s')
$logs = @(, @('Sonda do site', "$SITE|web.test.error[Site]")) + @(, @('Sonda do backend', "$API|web.test.error[Site]"))
foreach ($e in $P.containers.GetEnumerator()) { $k = "$VPS|app.log[`"$($e.Key)`"]"; if ($ids[$k]) { $logs += , @($e.Value, $k) } }
$w += (Historico 'Logs' $logs 40 8 32 5)

$paginas = @(@{ name = 'Apura'; widgets = $w })
$json = Join-Path $PSScriptRoot 'painel-apura.json'
ConvertTo-Json -InputObject @{ name = $NOME; private = 0; auto_start = 0; pages = $paginas } -Depth 14 | Set-Content $json -Encoding UTF8
"Painel montado localmente: $($w.Count) widgets -> $json"
if (-not $Aplicar) { exit 0 }

$atual = @(Zabbix 'dashboard.get' @{ filter = @{ name = $NOME }; output = @('dashboardid') })
if ($atual.Count) { Zabbix 'dashboard.update' @{ dashboardid = $atual[0].dashboardid; pages = $paginas } | Out-Null; $id = $atual[0].dashboardid }
else { $id = (Zabbix 'dashboard.create' @{ name = $NOME; private = 0; auto_start = 0; pages = $paginas }).dashboardids[0] }
"Aplicado: http://187.77.56.125:6710/zabbix.php?action=dashboard.view&dashboardid=$id"
