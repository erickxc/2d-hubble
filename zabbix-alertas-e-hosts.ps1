# Configuração do Zabbix da VPS 187 pela API, com a chave de admin. Faz tudo o que NÃO precisa de comando na VPS, para o
# admin só rodar os scripts vps/instalar-187.sh e vps/instalar-77.sh. Pode rodar quantas vezes quiser: só cria o que
# falta e só corrige o que está diferente. Sem -Aplicar só lista o que faria.
#  1-2. itens que o coletor.py preenche (app.log.erros nos 19 produtos, dw.conexao no vps-187), para os alertas poderem
#       existir antes do coletor novo (ele acha os itens pela chave e não cria de novo), e os alertas "Banco DW fora do
#       alcance" (Alta) e "Muitos erros nos logs" (Média);
#  3.   "Coletor de logs parado" (Média) por produto das VPS 187 e 77: nasce quando o coletor já criou o item. Os da 187
#       só mudam (Evolution entra, Harmonização vai para 15m) quando o coletor NOVO já roda, isto é, quando existe
#       app.log.rodada["evolution"] (o cron antigo não tem Evolution);
#  4.   hosts vps-77 e pg-dw (VPS 77), pg-2d-hub e pg-zabbix (bancos da 187), criados DESATIVADOS: ativos e sem agente ou
#       sem senha, abririam alerta à toa. Os scripts da VPS gravam a senha do banco e ativam;
#  5.   host "Zabbix server" (template Linux, mesmo agente do vps-187): discos só em /hostfs, sem descoberta de rede;
#  6.   Docker: descoberta de imagens zerada e desligada (eram ~140 itens "não suportado"); Baixar XML e Virada fora da
#       descoberta de containers; os alertas "Container parado" deles apagados; host 2d-baixar-xml desativado; os itens
#       de log do coletor do Baixar XML apagados quando o coletor novo já roda;
#  7.   sondas: texto obrigatório por site (macro {$TEXTO}, conferido na página real em 02/12/2026);
#  8.   memória: container acima de 8 GB = Aviso; VPS com 90% em uso = Alta e com 95% = Desastre (187 e 77).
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
  '2d-price', '2d-metabase', '2d-minio', '2d-raptor', '2d-578', '2d-controle-darj-v2', '2d-book-tevah', '2d-2d-acessos-api',
  '2d-harmonizacao-187', '2d-optimarco', '2d-alcance-77'
# Coletor parado: prazo = 3x a frequência do cron (*/2 -> 6m, */5 -> 15m, */30 -> 90m). O gatilho só nasce quando o
# item app.log.rodada["<produto>"] existe (o coletor cria na primeira rodada); um já existente com outro prazo é
# corrigido. RODE DEPOIS que os admins trocarem o cron (ADMIN-VPS187 passo 2, ADMIN-VPS77 passo 5): a Harmonização vai
# de */30 para */5, e com o cron antigo o prazo de 15m abriria problema à toa.
$RODADA = [ordered]@{
  'vps-187' = [ordered]@{ lens = '6m'; apura = '15m'; pregao = '15m'; 'harmonizacao-187' = '90m'; hub = '90m'; alcance = '90m'; 'opti-web' = '90m'; evolution = '90m' }
  'vps-77'  = [ordered]@{ price = '15m'; metabase = '90m'; minio = '90m'; raptor = '90m'; p578 = '90m'; darj = '90m'; 'book-tevah' = '90m'; acessos = '90m'
               harmonizacao = '15m'; 'opti-77' = '90m'; 'alcance-77' = '90m' }
}

$EXTRAS = 'vps-187', 'vps-77', 'pg-dw', 'pg-2d-hub', 'pg-zabbix', 'Zabbix server', '2d-baixar-xml'
$hs = @{}; $st = @{}; foreach ($h in (Zabbix 'host.get' @{ filter = @{ host = @($PRODUTOS + $EXTRAS) }; output = @('hostid', 'host', 'status') })) { $hs[$h.host] = $h.hostid; $st[$h.host] = $h.status }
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
# 3. Coletor parado (o coletor de cada produto cria o item na primeira rodada). Na 187 o cron antigo roda até o
# instalar-187.sh: só mexe quando o coletor novo já mandou a rodada do Evolution
$novo187 = [bool]$itens['vps-187|app.log.rodada["evolution"]']
if (-not $novo187) { 'coletor novo ainda não roda na 187: alertas de coletor parado da 187 ficam como estão' }
foreach ($v in $RODADA.GetEnumerator()) {
  if (-not $hs[$v.Key]) { "sem o host $($v.Key): gatilhos de coletor parado dele ficam para depois"; continue }
  if ($v.Key -eq 'vps-187' -and -not $novo187) { continue }
  foreach ($e in $v.Value.GetEnumerator()) {
    $k = "app.log.rodada[`"$($e.Key)`"]"
    if (-not $itens["$($v.Key)|$k"]) { "sem o item $k no $($v.Key): gatilho fica para depois (o coletor ainda não rodou)"; continue }
    Gatilho $v.Key $k "Coletor de logs parado: $($e.Key)" "nodata(/$($v.Key)/$k,$($e.Value))=1" 3
  }
}
# Harmonização passou da 187 para a 77 (04/12/2026): quando a 187 já roda o harmonizacao-187, o coletor antigo dela
# ("harmonizacao" no vps-187) para de mandar sinal de vida; o gatilho dele é desligado (não apagado) para não abrir
# "Coletor de logs parado" à toa
if ($itens['vps-187|app.log.rodada["harmonizacao-187"]']) {
  foreach ($t in @($gats['vps-187|app.log.rodada["harmonizacao"]'])) {
    if (-not $t) { continue }
    $s = Zabbix 'trigger.get' @{ triggerids = @($t.triggerid); output = @('status') }
    if ($s.status -eq '1') { continue }
    if ($Aplicar) { Zabbix 'trigger.update' @{ triggerid = $t.triggerid; status = 1 } | Out-Null; "desligado: $($t.description) (vps-187)" } else { "desligaria: $($t.description) (vps-187)" }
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
    description = 'Criado desativado em 02/12/2026. vps/instalar-77.sh cria o usuário zbx_monitor no DW, grava a macro secreta {$PG.PASSWORD} e ativa.' }
}
$ifAgente187 = @(@{ type = 1; main = 1; useip = 0; ip = ''; dns = 'zabbix-agent'; port = '10050' })   # o mesmo agente do vps-187
foreach ($b in @(@{ h = 'pg-2d-hub'; n = 'Banco 2D Hub (187)'; c = '2d-hub-postgres-1' }, @{ h = 'pg-zabbix'; n = 'Banco do Zabbix (187)'; c = 'zabbix-2d-postgres-1' })) {
  if ($hs[$b.h]) { "já existe: host $($b.h)"; continue }
  Criar "host $($b.h) (desativado)" 'host.create' @{ host = $b.h; name = $b.n; status = 1; groups = @(@{ groupid = $grupo }); interfaces = $ifAgente187
    templates = @(@{ templateid = $tpl['PostgreSQL by Zabbix agent 2'] })
    macros = @(@{ macro = '{$PG.CONNSTRING.AGENT2}'; value = "tcp://$($b.c):5432" }, @{ macro = '{$PG.USER}'; value = 'zbx_monitor' })
    description = "Criado desativado em 02/12/2026. vps/instalar-187.sh cria o usuário zbx_monitor no container $($b.c), grava a macro secreta {`$PG.PASSWORD} e ativa." }
}

function Feito($sim, $nao) { if ($Aplicar) { $sim } else { $nao } }
# Macro de host ou de template: cria ou corrige o valor
function Macro($hostid, $onde, $macro, $valor) {
  $m = @(Zabbix 'usermacro.get' @{ hostids = @($hostid); filter = @{ macro = $macro }; output = @('hostmacroid', 'value') })[0]
  if ($m -and $m.value -eq $valor) { return }
  if ($m) { if ($Aplicar) { Zabbix 'usermacro.update' @{ hostmacroid = $m.hostmacroid; value = $valor } | Out-Null }; "$(Feito 'corrigido' 'corrigiria'): $macro em $onde = '$valor'" }
  else { Criar "$macro em $onde = '$valor'" 'usermacro.create' @{ hostid = $hostid; macro = $macro; value = $valor } }
}
function Regra($hostid, $chave) { @(Zabbix 'discoveryrule.get' @{ hostids = @($hostid); filter = @{ key_ = $chave }; output = @('itemid', 'status', 'lifetime_type') })[0] }
function Desligar($r, $onde) { if ($r -and $r.status -eq '0') { if ($Aplicar) { Zabbix 'discoveryrule.update' @{ itemid = $r.itemid; status = 1 } | Out-Null }; "$(Feito 'desativado' 'desativaria'): $onde" } }

# 5. Host "Zabbix server": o agente em container vê a máquina em /hostfs; /etc/hosts, /etc/hostname e /etc/resolv.conf
# são arquivos que o Docker monta no container e repetiam o mesmo disco; a rede descoberta era a placa do container
Macro $hs['Zabbix server'] 'Zabbix server' '{$VFS.FS.FSNAME.MATCHES}' '^/hostfs$'
Desligar (Regra $hs['Zabbix server'] 'net.if.discovery') 'descoberta de rede no Zabbix server'
# Banco do 2D Hub: o zbx_monitor só conecta no banco "postgres" (não recebeu CONNECT em hub e hub_test). Sem o filtro, o
# template descobria hub e hub_test e tentava entrar neles a cada minuto: cada tentativa virava "FATAL: permission
# denied" no log do Postgres, que o coletor contava como erro do 2D Hub (alerta "Muitos erros nos logs", 03/12/2026)
if ($hs['pg-2d-hub']) { Macro $hs['pg-2d-hub'] 'pg-2d-hub' '{$PG.LLD.FILTER.DBNAME}' '^postgres$' }

# 6. Docker. Imagens: a descoberta deixa de achar imagens, apaga os itens na hora e, na rodada seguinte do script, é
# desligada (item descoberto só some pela própria descoberta; desligada antes, os itens ficariam para sempre)
$dk = @(Zabbix 'template.get' @{ filter = @{ name = @('Docker by Zabbix agent 2') }; output = @('templateid') })[0].templateid
Macro $dk 'template Docker' '{$DOCKER.LLD.FILTER.IMAGE.MATCHES}' '^NENHUMA$'
$rImg = Regra $dk 'docker.images.discovery'
if ($rImg.lifetime_type -ne '2') { if ($Aplicar) { Zabbix 'discoveryrule.update' @{ itemid = $rImg.itemid; lifetime_type = 2 } | Out-Null }; "$(Feito 'ajustado' 'ajustaria'): imagens perdidas apagadas na hora" }
$imagens = @(Zabbix 'item.get' @{ hostids = @($hs['vps-187']); filter = @{ flags = 4 }; search = @{ key_ = 'docker.image.' }; output = @('itemid') }).Count
if ($imagens -gt 0) {
  "itens de imagem no vps-187: $imagens (a descoberta apaga; rode o script de novo em 2 minutos para desligá-la)"
  $rh = Regra $hs['vps-187'] 'docker.images.discovery'
  if ($Aplicar -and $rh -and $rh.status -eq '0') { Zabbix 'task.create' @(@{ type = 6; request = @{ itemid = $rh.itemid } }) | Out-Null; 'executada agora: descoberta de imagens no vps-187' }
} else { Desligar $rImg 'descoberta de imagens (template Docker)' }
# Baixar XML e Virada fora do monitoramento (decisão de 02/12/2026)
Macro $hs['vps-187'] 'vps-187' '{$DOCKER.LLD.FILTER.CONTAINER.NOT_MATCHES}' '^/?(baixar-xml|virada)'
foreach ($t in (Zabbix 'trigger.get' @{ hostids = @($hs['vps-187']); filter = @{ flags = 0 }; search = @{ description = 'Container parado:' }; output = @('triggerid', 'description') })) {
  if ($t.description -match '^Container parado: (baixar-xml|virada)') { if ($Aplicar) { Zabbix 'trigger.delete' @($t.triggerid) | Out-Null }; "$(Feito 'apagado' 'apagaria'): $($t.description)" }
}
if ($st['2d-baixar-xml'] -eq '0') { if ($Aplicar) { Zabbix 'host.update' @{ hostid = $hs['2d-baixar-xml']; status = 1 } | Out-Null }; "$(Feito 'desativado' 'desativaria'): host 2d-baixar-xml" }
# Itens de log do coletor do Baixar XML: só depois do cron novo (o antigo ainda roda o baixar-xml e recriaria os itens)
if ($novo187) {
  foreach ($i in (Zabbix 'item.get' @{ hostids = @($hs['vps-187']); search = @{ key_ = 'baixar-xml' }; filter = @{ flags = 0 }; output = @('itemid', 'key_') })) {
    if ($i.key_ -like 'app.log*') { if ($Aplicar) { Zabbix 'item.delete' @($i.itemid) | Out-Null }; "$(Feito 'apagado' 'apagaria'): item $($i.key_)" }
  }
}

# 7. Sondas: texto obrigatório. O template ganha {$TEXTO} vazio (texto vazio casa com qualquer página: nada muda para
# quem não tem a macro); cada host abaixo ganha o texto que só existe na página certa (conferido em 02/12/2026). O campo
# é expressão regular: nenhum valor usa | . ( ) [ ] nem acento. Sem texto: 2d-apura-api, 2d-578-api,
# 2d-file-server-raptor, 2d-minio e 2d-2d-acessos-api (resposta sem corpo útil), 2d-lens (cenários próprios) e
# 2d-metabase (fora do ar em 02/12/2026)
$TEXTO = [ordered]@{
  '2d-2decide' = '"ok":true'; '2d-alcance' = 'Alcance</title>'; '2d-alcance-77' = 'Plataforma de Alcance</title>'
  '2d-apura' = '<title>APURA'; '2d-2d-hub' = '<title>2D Hub</title>'; '2d-pregao' = '2D Consultores</title>'
  '2d-opti-web-187' = 'Login - OptiMarco'; '2d-optimarco' = 'Login - OptiMarco'; '2d-harmonizacao' = '<title>Login - Harmoniza'
  '2d-harmonizacao-187' = '<title>Login - Harmoniza'; '2d-evolution-2d' = 'Welcome to the Evolution API'; '2d-578' = '<title>578 - 2D</title>'
  '2d-controle-bi' = 'Login - Controle Att BI'; '2d-controle-darj' = 'OptiMarco - Login'; '2d-controle-darj-v2' = 'OptiMarco - Login'
  '2d-price' = '2D Price - Login'; '2d-price-v3' = '2D Price - Login'; '2d-price-dashboard' = '2D Price - Login'
  '2d-raptor' = '<title>Streamlit</title>'; '2d-book-tevah' = 'Login - Book Fiscal'
}
$site = @(Zabbix 'template.get' @{ filter = @{ name = @('2D · Site') }; output = @('templateid') })[0].templateid
Macro $site 'template 2D · Site' '{$TEXTO}' ''
$hsSite = @{}; foreach ($h in (Zabbix 'host.get' @{ filter = @{ host = @($TEXTO.Keys) }; output = @('hostid', 'host') })) { $hsSite[$h.host] = $h.hostid }
foreach ($e in $TEXTO.GetEnumerator()) { if ($hsSite[$e.Key]) { Macro $hsSite[$e.Key] $e.Key '{$TEXTO}' $e.Value } else { "sem o host $($e.Key)" } }
$web = @(Zabbix 'httptest.get' @{ templateids = @($site); output = @('httptestid'); selectSteps = 'extend' })[0]
if (@($web.steps | Where-Object { $_.required -ne '{$TEXTO}' }).Count) {
  $passos = @($web.steps | ForEach-Object { $p = @{}; foreach ($k in 'httpstepid', 'name', 'no', 'url', 'timeout', 'status_codes', 'follow_redirects', 'retrieve_mode', 'posts', 'headers', 'variables', 'query_fields') { $p[$k] = $_.$k }; $p.required = '{$TEXTO}'; $p })
  if ($Aplicar) { Zabbix 'httptest.update' @{ httptestid = $web.httptestid; steps = $passos } | Out-Null }
  "$(Feito 'ajustado' 'ajustaria'): sonda do template 2D · Site com texto obrigatório {`$TEXTO}"
}

# 8. Memória (decisão de 03/12/2026): container acima de 8 GB é só aviso; incidente é a VPS ficar sem memória.
#    VPS com 90% em uso há 10 min = Alta; com 95% há 5 min = Desastre (a de 90% depende da de 95%: só uma aparece).
#    VPS 187 pelo template "2D · VPS"; VPS 77 (template Linux, que só tinha 90% como Média) com gatilhos no próprio host
#    e o gatilho padrão "Linux: High memory utilization" desligado nela, para não repetir o alerta.
#    Container acima de 8 GB (04/12/2026): a memória oscila em volta dos 8 GB e o alerta abria e fechava ~100 vezes
#    por dia. Agora só abre com 5 min seguidos acima de 8 GB e só fecha com 10 min seguidos abaixo de 7 GB.
foreach ($t in (Zabbix 'trigger.get' @{ hostids = @($hs['vps-187'], $hs['vps-77'] | Where-Object { $_ }); output = @('triggerid', 'description', 'priority', 'expression', 'recovery_mode', 'recovery_expression'); expandExpression = $true })) {
  if ($t.description -notlike 'Memória alta: * acima de 8 GB') { continue }
  if ($t.priority -ne '2') {
    if ($Aplicar) { Zabbix 'trigger.update' @{ triggerid = $t.triggerid; priority = 2 } | Out-Null }; "$(Feito 'ajustado' 'ajustaria'): '$($t.description)' vira Aviso"
  }
  if ($t.expression -match '^(?:last|min)\((/[^,)]+)') {
    $ref = $Matches[1]; $abre = "min($ref,5m)>8G"; $fecha = "max($ref,10m)<7G"
    if ($t.expression -ne $abre -or $t.recovery_mode -ne '1' -or $t.recovery_expression -ne $fecha) {
      if ($Aplicar) { Zabbix 'trigger.update' @{ triggerid = $t.triggerid; expression = $abre; recovery_mode = 1; recovery_expression = $fecha } | Out-Null }
      "$(Feito 'ajustado' 'ajustaria'): '$($t.description)' abre com 5 min acima de 8 GB e fecha com 10 min abaixo de 7 GB"
    }
  }
}
$N90 = 'Memória da {HOST.NAME} com mais de 90% em uso há 10 min'; $N95 = 'Memória da {HOST.NAME} com mais de 95% em uso há 5 min'
function MemoriaVps($donoId, $dono, $onde) {
  $ts = @(Zabbix 'trigger.get' @{ hostids = @($donoId); inherited = $false; output = @('triggerid', 'description', 'priority', 'expression'); expandExpression = $true; selectDependencies = @('triggerid') })
  $e90 = "max(/$dono/vm.memory.size[pavailable],10m)<10"; $e95 = "max(/$dono/vm.memory.size[pavailable],5m)<5"
  $t95 = @($ts | Where-Object { $_.expression -eq $e95 })[0]
  if (-not $t95) {
    if ($Aplicar) { $t95 = @{ triggerid = (Zabbix 'trigger.create' @{ description = $N95; expression = $e95; priority = 5; comments = 'Criado por zabbix-alertas-e-hosts.ps1 (repositório 2d-hubble)' }).triggerids[0] } }
    "$(Feito 'criado' 'criaria'): '$N95' ($onde, Desastre)"
  }
  $t90 = @($ts | Where-Object { $_.expression -eq $e90 })[0]
  $mud = @{}
  if (-not $t90) {
    if ($Aplicar) { $p = @{ description = $N90; expression = $e90; priority = 4; comments = 'Criado por zabbix-alertas-e-hosts.ps1 (repositório 2d-hubble)' }; if ($t95) { $p.dependencies = @(@{ triggerid = $t95.triggerid }) }; Zabbix 'trigger.create' $p | Out-Null }
    "$(Feito 'criado' 'criaria'): '$N90' ($onde, Alta)"; return
  }
  if ($t90.description -ne $N90) { $mud.description = $N90 }
  if ($t90.priority -ne '4') { $mud.priority = 4 }
  if ($t95 -and -not @($t90.dependencies | Where-Object { $_.triggerid -eq $t95.triggerid })) { $mud.dependencies = @(@{ triggerid = $t95.triggerid }) }
  if ($mud.Count) { $o = $mud.Keys -join ', '; if ($Aplicar) { $mud.triggerid = $t90.triggerid; Zabbix 'trigger.update' $mud | Out-Null }; "$(Feito 'ajustado' 'ajustaria'): gatilho de 90% em $onde ($o)" }
}
$tVps = @(Zabbix 'template.get' @{ filter = @{ name = @('2D · VPS') }; output = @('templateid', 'host') })[0]
MemoriaVps $tVps.templateid $tVps.host 'template 2D · VPS'
if ($hs['vps-77']) {
  MemoriaVps $hs['vps-77'] 'vps-77' 'vps-77'
  foreach ($t in (Zabbix 'trigger.get' @{ hostids = @($hs['vps-77']); filter = @{ description = 'Linux: High memory utilization'; status = 0 }; output = @('triggerid') })) {
    if ($Aplicar) { Zabbix 'trigger.update' @{ triggerid = $t.triggerid; status = 1 } | Out-Null }; "$(Feito 'desligado' 'desligaria'): 'Linux: High memory utilization' na vps-77"
  }
}

# 9. Aba Produtos do painel (03/12/2026). Os cartões procuram no produto clicado uma medida com a MESMA chave da do
#    2D Hub; sem ela mostram "Sem permissão para o objeto referenciado ou ele não existe!".
#  - Lens: tem sondas próprias (lens.front.codigo, lens.saude.tempo, lens.tls.dias, cenários "Front do Lens" e "Saúde
#    do Lens"). Ganha itens calculados com as chaves do padrão, copiando esses valores: nenhuma visita nova ao site e
#    nenhum alerta repetido (ligar o template 2D · Site duplicaria "fora do ar" e certificado);
#  - "Erros nos logs" (app.log.erro, texto): o coletor só criava no primeiro erro; criado vazio em todos os produtos.
#  Sem certificado continuam os sites sem HTTPS (não há o que contar).
$calc = @{ type = 15; delay = '1m'; history = '31d'; trends = '365d'; description = 'Cópia no padrão do painel; criado por zabbix-alertas-e-hosts.ps1 (repositório 2d-hubble)' }
$LENS = [ordered]@{
  'site.codigo'         = @{ name = 'Código HTTP do site'; value_type = 3; params = 'last(//lens.front.codigo)' }
  'site.tempo'          = @{ name = 'Tempo de resposta do site'; value_type = 0; units = 's'; params = 'last(//lens.saude.tempo)' }
  'tls.dias'            = @{ name = 'Dias até o certificado TLS vencer'; value_type = 3; units = 'dias'; params = 'last(//lens.tls.dias)' }
  'web.test.fail[Site]' = @{ name = 'Falha na sonda do site (0 = ok)'; value_type = 3; params = 'max(last(//web.test.fail[Front do Lens]),last(//web.test.fail[Saúde do Lens]))' }
}
$jaLens = @(Zabbix 'item.get' @{ hostids = @($hs['2d-lens']); webitems = $true; filter = @{ key_ = @($LENS.Keys) }; output = @('key_', 'type') })
foreach ($e in $LENS.GetEnumerator()) {
  if (@($jaLens | Where-Object { $_.key_ -eq $e.Key -and $_.type -eq '15' }).Count) { continue }
  if (@($jaLens | Where-Object { $_.key_ -eq $e.Key }).Count) { "já existe outra medida $($e.Key) no 2d-lens: fica como está"; continue }
  $p = $calc.Clone(); foreach ($k in $e.Value.Keys) { $p[$k] = $e.Value[$k] }; $p.hostid = $hs['2d-lens']; $p.key_ = $e.Key
  Criar "item $($e.Key) no 2d-lens (cópia: $($e.Value.params))" 'item.create' $p
}
# 10. Cartões do painel em palavras (03/12/2026): "No ar"/"Fora" no lugar de 1/0 e a memória EM USO (a regra de alerta é
#     90%/95% em uso; o agente só mede a disponível). Itens calculados no host de cada VPS, com um mapa de valores do
#     próprio host; o dw.conexao (item nosso, no vps-187) ganha o mesmo mapa.
foreach ($h in @('vps-187', 'vps-77') | Where-Object { $hs[$_] }) {
  $vm = @(Zabbix 'valuemap.get' @{ hostids = @($hs[$h]); filter = @{ name = 'No ar / Fora' }; output = @('valuemapid') })[0]
  if (-not $vm) {
    if ($Aplicar) { $vm = @{ valuemapid = (Zabbix 'valuemap.create' @{ hostid = $hs[$h]; name = 'No ar / Fora'; mappings = @(@{ value = '0'; newvalue = 'Fora' }, @{ value = '1'; newvalue = 'No ar' }) }).valuemapids[0] } }
    "$(Feito 'criado' 'criaria'): mapa 'No ar / Fora' em $h"
  }
  $ja = @(Zabbix 'item.get' @{ hostids = @($hs[$h]); filter = @{ key_ = @('painel.docker', 'painel.memoria.uso', 'dw.conexao') }; output = @('itemid', 'key_', 'valuemapid') })
  $NOVOS = @(
    @{ key_ = 'painel.docker'; name = 'Docker no ar (painel)'; value_type = 3; params = 'last(//docker.ping)'; mapa = $true }
    @{ key_ = 'painel.memoria.uso'; name = 'Memória em uso (%)'; value_type = 0; units = '%'; params = '100-last(//vm.memory.size[pavailable])' })
  foreach ($n in $NOVOS) {
    if (@($ja | Where-Object { $_.key_ -eq $n.key_ }).Count) { continue }
    $p = $calc.Clone(); foreach ($k in $n.Keys) { if ($k -ne 'mapa') { $p[$k] = $n[$k] } }; $p.hostid = $hs[$h]
    if ($n.mapa -and $vm) { $p.valuemapid = $vm.valuemapid }
    Criar "item $($n.key_) em $h" 'item.create' $p
  }
  $dw = @($ja | Where-Object { $_.key_ -eq 'dw.conexao' })[0]
  if ($dw -and $vm -and $dw.valuemapid -ne $vm.valuemapid) { if ($Aplicar) { Zabbix 'item.update' @{ itemid = $dw.itemid; valuemapid = $vm.valuemapid } | Out-Null }; "$(Feito 'ajustado' 'ajustaria'): dw.conexao em $h mostra No ar/Fora" }
}

$jaErro = @{}; foreach ($i in (Zabbix 'item.get' @{ hostids = @($PRODUTOS | ForEach-Object { $hs[$_] }); filter = @{ key_ = 'app.log.erro' }; output = @('itemid'); selectHosts = @('host') })) { $jaErro[$i.hosts[0].host] = 1 }
foreach ($p in $PRODUTOS) {
  if ($jaErro[$p]) { continue }
  Criar "item app.log.erro (vazio) em $p" 'item.create' @{ hostid = $hs[$p]; name = 'Erros nos logs'; key_ = 'app.log.erro'; type = 2; value_type = 4; history = '7d'; trends = '0'; description = 'Enviado por coletor.py (repositório 2d-hubble)' }
}
