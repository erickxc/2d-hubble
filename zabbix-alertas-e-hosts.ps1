# Cria no Zabbix da VPS 187 (com a chave de admin) os alertas e os cadastros que não dependem de mexer na VPS:
#  - itens que o coletor.py preenche (app.log.erros nos hosts dos produtos, dw.conexao no vps-187), para os gatilhos
#    poderem existir antes de o coletor novo rodar; o coletor acha os itens pela chave e não cria de novo;
#  - gatilhos: banco DW fora do alcance (Alta), muitos erros nos logs por produto (Média), coletor parado por produto
#    das VPS 187 e 77 (Média; cria quando o item existe e corrige o prazo de um que já existe);
#  - hosts vps-77 e pg-dw, criados DESATIVADOS: com eles ativos e sem agente na 77, o Zabbix abriria problema de
#    "agente indisponível". O admin da 77 ativa os dois no ADMIN-VPS77 (passo 4).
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
# Coletor parado: prazo = 3x a frequência do cron (*/2 -> 6m, */5 -> 15m, */30 -> 90m). O gatilho só nasce quando o
# item app.log.rodada["<produto>"] existe (o coletor cria na primeira rodada); um já existente com outro prazo é
# corrigido. RODE DEPOIS que os admins trocarem o cron (ADMIN-VPS187 passo 2, ADMIN-VPS77 passo 5): a Harmonização vai
# de */30 para */5, e com o cron antigo o prazo de 15m abriria problema à toa.
$RODADA = [ordered]@{
  'vps-187' = [ordered]@{ lens = '6m'; apura = '15m'; pregao = '15m'; harmonizacao = '15m'; hub = '90m'; alcance = '90m'; 'opti-web' = '90m'; evolution = '90m' }
  'vps-77'  = [ordered]@{ price = '15m'; metabase = '90m'; minio = '90m'; raptor = '90m'; p578 = '90m'; darj = '90m'; 'book-tevah' = '90m'; acessos = '90m' }
}

$hs = @{}; foreach ($h in (Zabbix 'host.get' @{ filter = @{ host = @($PRODUTOS + 'vps-187' + 'vps-77' + 'pg-dw') }; output = @('hostid', 'host') })) { $hs[$h.host] = $h.hostid }
$faltam = @($PRODUTOS + 'vps-187' | Where-Object { -not $hs[$_] }); if ($faltam) { throw "hosts não encontrados: $($faltam -join ', ')" }
$itens = @{}; foreach ($i in (Zabbix 'item.get' @{ hostids = @($hs.Values); output = @('key_'); selectHosts = @('host'); search = @{ key_ = @('app.log', 'dw.conexao') }; searchByAny = $true })) { $itens["$($i.hosts[0].host)|$($i.key_)"] = 1 }
$gats = @{}; foreach ($t in (Zabbix 'trigger.get' @{ hostids = @($hs.Values); output = @('triggerid', 'description', 'expression'); expandExpression = $true; selectFunctions = 'extend'; selectItems = @('key_'); selectHosts = @('host') })) { foreach ($i in $t.items) { $gats["$($t.hosts[0].host)|$($i.key_)"] += @($t) } }

function Item($hn, $chave, $nome) {
  if ($itens["$hn|$chave"]) { return }
  Criar "item $hn|$chave" 'item.create' @{ hostid = $hs[$hn]; name = $nome; key_ = $chave; type = 2; value_type = 3; history = '7d'; trends = '30d'; description = 'Enviado por coletor.py (repositório 2d-hubble)' }
}
function Gatilho($hn, $chave, $nome, $expr, $prio) {
  $ja = @($gats["$hn|$chave"] | Where-Object { $_ -and $_.description -eq $nome })[0]
  if ($ja -and $ja.expression -ne $expr) {
    if ($Aplicar) { Zabbix 'trigger.update' @{ triggerid = $ja.triggerid; expression = $expr } | Out-Null; "corrigido: '$nome' ($hn) -> $expr" } else { "corrigiria: '$nome' ($hn): $($ja.expression) -> $expr" }
    return
  }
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
foreach ($v in $RODADA.GetEnumerator()) {
  if (-not $hs[$v.Key]) { "sem o host $($v.Key): gatilhos de coletor parado dele ficam para depois"; continue }
  foreach ($e in $v.Value.GetEnumerator()) {
    $k = "app.log.rodada[`"$($e.Key)`"]"
    if (-not $itens["$($v.Key)|$k"]) { "sem o item $k no $($v.Key): gatilho fica para depois (o coletor ainda não rodou)"; continue }
    Gatilho $v.Key $k "Coletor de logs parado: $($e.Key)" "nodata(/$($v.Key)/$k,$($e.Value))=1" 3
  }
}
# Baixar XML saiu do monitoramento: apaga o gatilho de coletor parado dele, se houver
foreach ($t in @($gats['vps-187|app.log.rodada["baixar-xml"]'])) { if ($t) { if ($Aplicar) { Zabbix 'trigger.delete' @($t.triggerid) | Out-Null; "apagado: $($t.description)" } else { "apagaria: $($t.description)" } } }

# 4. Hosts vps-77 e pg-dw, desativados
$grupo = @(Zabbix 'hostgroup.get' @{ filter = @{ name = @('2D · VPS') }; output = @('groupid') })[0].groupid
$NOMES_TPL = @('Docker by Zabbix agent 2', 'Linux by Zabbix agent', 'PostgreSQL by Zabbix agent 2')
$tpl = @{}; foreach ($t in (Zabbix 'template.get' @{ filter = @{ name = $NOMES_TPL }; output = @('templateid', 'name') })) { $tpl[$t.name] = $t.templateid }
$falta = @($NOMES_TPL | Where-Object { -not $tpl[$_] }); if ($falta) { throw "templates não encontrados: $($falta -join ', ')" }
$if = @(@{ type = 1; main = 1; useip = 1; ip = '77.37.126.180'; dns = ''; port = '10050' })
# vps-77: Docker + Linux (passivo), sem o "2D · VPS". O 2D · VPS tem CPU, carga e memória com as mesmas chaves do Linux
# (o Zabbix recusa as duas no mesmo host) e o disco em /hostfs, que só existe no agente em container da 187. Agente
# passivo: só a 187 abre conexão (porta 10050 da 77); a porta 10051 da 187 não precisa ser publicada.
if ($hs['vps-77']) { 'já existe: host vps-77' } else {
  Criar 'host vps-77 (desativado)' 'host.create' @{ host = 'vps-77'; name = 'VPS 77'; status = 1; groups = @(@{ groupid = $grupo }); interfaces = $if
    templates = @(@{ templateid = $tpl['Docker by Zabbix agent 2'] }, @{ templateid = $tpl['Linux by Zabbix agent'] })
    description = 'Criado desativado em 02/12/2026 com Docker by Zabbix agent 2 e Linux by Zabbix agent (agente passivo no sistema da 77; a 187 pergunta na porta 10050). O admin da 77 instala o agente e ativa (docs/ADMIN-VPS77.md).' }
}
if ($hs['pg-dw']) { 'já existe: host pg-dw' } else {
  Criar 'host pg-dw (desativado)' 'host.create' @{ host = 'pg-dw'; name = 'Banco DW (77)'; status = 1; groups = @(@{ groupid = $grupo }); interfaces = $if
    templates = @(@{ templateid = $tpl['PostgreSQL by Zabbix agent 2'] })
    macros = @(@{ macro = '{$PG.CONNSTRING.AGENT2}'; value = 'tcp://localhost:54320' }, @{ macro = '{$PG.USER}'; value = 'zbx_monitor' })
    description = 'Criado desativado em 02/12/2026; falta a macro secreta {$PG.PASSWORD} e ativar (docs/ADMIN-VPS77.md, 3.4)' }
}
