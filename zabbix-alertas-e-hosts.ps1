# Cria no Zabbix da VPS 187 (com a chave de admin) os alertas e os cadastros que não dependem de mexer na VPS:
#  - itens que o coletor.py preenche (app.log.erros nos hosts dos produtos, dw.conexao no vps-187), para os gatilhos
#    poderem existir antes de o coletor novo rodar; o coletor acha os itens pela chave e não cria de novo;
#  - gatilhos: banco DW fora do alcance (Alta), muitos erros nos logs por produto (Média), coletor parado por produto
#    da 187 (Média);
#  - hosts vps-77 e pg-dw, criados DESATIVADOS: com eles ativos e sem agente na 77, o Zabbix abriria problema de
#    "agente indisponível". O admin da 77 ativa os dois no ADMIN-VPS77 (passos 3.1 e 3.4).
# Sem -Aplicar só lista o que faria. Pode rodar de novo: o que já existe fica como está.
param([switch]$Aplicar, [string]$Token = "$env:LOCALAPPDATA\2d-lens-monitor\zabbix-token-admin.txt")
$ErrorActionPreference = 'Stop'
$api = 'http://187.77.56.125:6710/api_jsonrpc.php'
$tk = (Get-Content $Token -Raw).Trim()
function Zabbix($metodo, $params) {
  $corpo = @{ jsonrpc = '2.0'; method = $metodo; params = $params; id = 1 } | ConvertTo-Json -Depth 10 -Compress
  $r = Invoke-RestMethod $api -Method Post -ContentType 'application/json-rpc; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($corpo)) -Headers @{ Authorization = "Bearer $tk" }
  if ($r.error) { throw "$metodo : $($r.error.data)" }
  $r.result
}
function Criar($o, $metodo, $params) { if ($Aplicar) { Zabbix $metodo $params | Out-Null; "criado: $o" } else { "criaria: $o" } }

# Hosts dos produtos (os mesmos do 'host' em PRODUTOS no coletor.py)
$PRODUTOS = '2d-lens', '2d-apura', '2d-pregao', '2d-2d-hub', '2d-alcance', '2d-harmonizacao', '2d-opti-web-187', '2d-evolution-2d',
  '2d-price', '2d-metabase', '2d-minio', '2d-raptor', '2d-578', '2d-controle-darj-v2', '2d-book-tevah', '2d-2d-acessos-api'
# Coletor parado: prazo = 3x o cron. Harmonização com 90m vale para o cron antigo (*/30) e para o novo (*/5).
# Evolution fica para o ADMIN-VPS187 (o coletor dele ainda não roda; o gatilho abriria problema à toa).
$RODADA = [ordered]@{ lens = '6m'; apura = '15m'; pregao = '15m'; harmonizacao = '90m'; hub = '90m'; alcance = '90m'; 'opti-web' = '90m' }

$hs = @{}; foreach ($h in (Zabbix 'host.get' @{ filter = @{ host = @($PRODUTOS + 'vps-187' + 'vps-77' + 'pg-dw') }; output = @('hostid', 'host') })) { $hs[$h.host] = $h.hostid }
$faltam = @($PRODUTOS + 'vps-187' | Where-Object { -not $hs[$_] }); if ($faltam) { throw "hosts não encontrados: $($faltam -join ', ')" }
$itens = @{}; foreach ($i in (Zabbix 'item.get' @{ hostids = @($hs.Values); output = @('key_'); selectHosts = @('host'); search = @{ key_ = @('app.log', 'dw.conexao') }; searchByAny = $true })) { $itens["$($i.hosts[0].host)|$($i.key_)"] = 1 }
$gats = @{}; foreach ($t in (Zabbix 'trigger.get' @{ hostids = @($hs.Values); output = @('triggerid', 'description'); expandExpression = $true; selectFunctions = 'extend'; selectItems = @('key_'); selectHosts = @('host') })) { foreach ($i in $t.items) { $gats["$($t.hosts[0].host)|$($i.key_)"] += @($t) } }

function Item($hn, $chave, $nome) {
  if ($itens["$hn|$chave"]) { return }
  Criar "item $hn|$chave" 'item.create' @{ hostid = $hs[$hn]; name = $nome; key_ = $chave; type = 2; value_type = 3; history = '7d'; trends = '30d'; description = 'Enviado por coletor.py (repositório 2d-hubble)' }
}
function Gatilho($hn, $chave, $nome, $expr, $prio) {
  if ($gats["$hn|$chave"]) { "já existe: gatilho de $hn|$chave"; return }
  Criar "gatilho '$nome' ($hn)" 'trigger.create' @{ description = $nome; expression = $expr; priority = $prio; manual_close = 1; comments = 'Criado por zabbix-alertas-e-hosts.ps1 (repositório 2d-hubble)' }
}

# 1. Banco DW alcançável pela 187
Item 'vps-187' 'dw.conexao' 'Banco DW (77) alcançável pela VPS 187'
# 2. Erros nos logs por produto
foreach ($p in $PRODUTOS) { Item $p 'app.log.erros' 'Linhas de erro nos logs (por rodada)' }
# Gatilhos só depois de os itens existirem
if ($Aplicar) { foreach ($i in (Zabbix 'item.get' @{ hostids = @($hs.Values); output = @('key_'); selectHosts = @('host'); search = @{ key_ = @('app.log', 'dw.conexao') }; searchByAny = $true })) { $itens["$($i.hosts[0].host)|$($i.key_)"] = 1 } }
Gatilho 'vps-187' 'dw.conexao' 'Banco DW (77) fora do alcance da VPS 187' 'max(/vps-187/dw.conexao,#2)=0' 4
foreach ($p in $PRODUTOS) { Gatilho $p 'app.log.erros' 'Muitos erros nos logs: {HOST.NAME}' "sum(/$p/app.log.erros,30m)>=10" 3 }
# 3. Coletor parado (itens já existem: o coletor de cada produto os criou)
foreach ($e in $RODADA.GetEnumerator()) {
  $k = "app.log.rodada[`"$($e.Key)`"]"
  if (-not $itens["vps-187|$k"]) { "sem o item $k no vps-187: gatilho fica para depois"; continue }
  Gatilho 'vps-187' $k "Coletor de logs parado: $($e.Key)" "nodata(/vps-187/$k,$($e.Value))=1" 3
}
# Baixar XML saiu do monitoramento: apaga o gatilho de coletor parado dele, se houver
foreach ($t in @($gats['vps-187|app.log.rodada["baixar-xml"]'])) { if ($t) { if ($Aplicar) { Zabbix 'trigger.delete' @($t.triggerid) | Out-Null; "apagado: $($t.description)" } else { "apagaria: $($t.description)" } } }

# 4. Hosts vps-77 e pg-dw, desativados
$grupo = @(Zabbix 'hostgroup.get' @{ filter = @{ name = @('2D · VPS') }; output = @('groupid') })[0].groupid
$tpl = @{}; foreach ($t in (Zabbix 'template.get' @{ filter = @{ name = @('2D · VPS', 'Linux by Zabbix agent active', 'PostgreSQL by Zabbix agent 2') }; output = @('templateid', 'name') })) { $tpl[$t.name] = $t.templateid }
$falta = @('2D · VPS', 'Linux by Zabbix agent active', 'PostgreSQL by Zabbix agent 2' | Where-Object { -not $tpl[$_] }); if ($falta) { throw "templates não encontrados: $($falta -join ', ')" }
$if = @(@{ type = 1; main = 1; useip = 1; ip = '77.37.126.180'; dns = ''; port = '10050' })
if ($hs['vps-77']) { 'já existe: host vps-77' } else {
  Criar 'host vps-77 (desativado)' 'host.create' @{ host = 'vps-77'; name = 'VPS 77'; status = 1; groups = @(@{ groupid = $grupo }); interfaces = $if
    templates = @(@{ templateid = $tpl['2D · VPS'] })   # o Linux active entra depois do passo 4 do ADMIN-VPS187 (chaves repetidas com o 2D · VPS)
    description = 'Criado desativado em 02/12/2026 só com o template 2D · VPS; o admin da 77 vincula o Linux by Zabbix agent active e ativa (docs/ADMIN-VPS77.md, 3.1)' }
}
if ($hs['pg-dw']) { 'já existe: host pg-dw' } else {
  Criar 'host pg-dw (desativado)' 'host.create' @{ host = 'pg-dw'; name = 'Banco DW (77)'; status = 1; groups = @(@{ groupid = $grupo }); interfaces = $if
    templates = @(@{ templateid = $tpl['PostgreSQL by Zabbix agent 2'] })
    macros = @(@{ macro = '{$PG.CONNSTRING.AGENT2}'; value = 'tcp://localhost:54320' }, @{ macro = '{$PG.USER}'; value = 'zbx_monitor' })
    description = 'Criado desativado em 02/12/2026; falta a macro secreta {$PG.PASSWORD} e ativar (docs/ADMIN-VPS77.md, 3.4)' }
}
