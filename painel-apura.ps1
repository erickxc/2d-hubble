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
  $w += (Cartao 'Memória · início'(& $c $n 'container_stats.memory.usage_total') 24 $y 8 2 1 $null primeiro)
  $w += (Cartao 'Memória · agora' (& $c $n 'container_stats.memory.usage_total') 32 $y 8 2 1)
  $y += 2
}
# À direita, linhas 2-7: memória do worker e do backend (crescimento contínuo = vazamento)
$w += (Grafico 'Memória do worker e do backend' @(
    @{ host = $VPS_NOME; item = 'Container /apura-worker: Memory usage total'; cor = $SINAL; rotulo = 'Worker' }
    @{ host = $VPS_NOME; item = 'Container /apura-backend: Memory usage total'; cor = $AZUL; rotulo = 'Backend' }) 40 2 32 6)
# Linhas 8-17: à esquerda, falhas das sondas (1 = fora do ar naquele minuto) e worker x backend; à direita, os logs no
# mesmo período, para ler o que aconteceu no minuto de cada falha (01/12/2026: as quedas da semana foram reinícios do backend)
$w += (Grafico 'Falhas do site e do backend (1 = fora do ar)' @(
    @{ host = $hosts[$SITE].name; item = 'Failed step of scenario*'; cor = 'F1948A'; rotulo = 'Site'; agg = 2 }
    @{ host = $hosts[$API].name; item = 'Failed step of scenario*'; cor = 'F7DC6F'; rotulo = 'Backend'; agg = 2 }) 0 8 40 5)
$w += (Grafico 'CPU do worker (%) × tempo do backend (s)' @(
    @{ host = $VPS_NOME; item = 'Container /apura-worker: CPU percent usage'; cor = $SINAL; rotulo = 'CPU do worker' }
    @{ host = $hosts[$API].name; item = 'Tempo de resposta'; cor = $LILAS; rotulo = 'Tempo do backend'; eixo = 1 }) 0 13 40 5 '%' '!s')
$logs = @(, @('Sonda do site', "$SITE|web.test.error[Site]")) + @(, @('Sonda do backend', "$API|web.test.error[Site]"))
foreach ($e in $P.containers.GetEnumerator()) { $k = "$VPS|app.log[`"$($e.Key)`"]"; if ($ids[$k]) { $logs += , @($e.Value, $k) } }
$w += (Historico 'Logs' $logs 40 8 32 10)

$paginas = @(@{ name = 'Apura'; widgets = $w })

# ---------- Abas Usabilidade (tela padrão, comum.ps1) e Processamento: um host por cliente e um por grupo, criados pelo coletor.py apura ----------
# Os cartões nascem com os itens de um host de referência e o filtro no topo troca o host. Item que a referência ainda
# não tem vira "sem medição ainda" (aparece depois que o Apura escrever a linha correspondente).
$REF_CLI = 'apura-todos'   # "Todos os clientes": o filtro abre nele
$REF_GRP = 'apura-grupo-lupi'
foreach ($h in (Zabbix 'host.get' @{ filter = @{ host = @($REF_CLI, $REF_GRP) }; output = @('hostid', 'host', 'name') })) { $hosts[$h.host] = $h }
$grp = @{}; foreach ($g in (Zabbix 'hostgroup.get' @{ filter = @{ name = @('2D Apura · Clientes', '2D Apura · Grupos') }; output = @('groupid', 'name') })) { $grp[$g.name] = $g.groupid }
if ($hosts[$REF_CLI] -and $hosts[$REF_GRP]) {
  foreach ($i in (Zabbix 'item.get' @{ hostids = @($hosts[$REF_CLI].hostid, $hosts[$REF_GRP].hostid); output = @('itemid', 'key_'); selectHosts = @('host') })) { $ids["$($i.hosts[0].host)|$($i.key_)"] = $i.itemid }
  $REGUAS['apdex'] = @(@('0', $CR), @('0.5', $AT), @('0.8', $GRAFITE))   # meta da 2D 0,80
  $REGUAS['tela'] = @(@('0', $GRAFITE), @('2.5', $AT), @('4', $CR))
  $REGUAS['sim'] = @(@('0', $GRAFITE), @('1', $CR))                       # 1 = problema
  $REGUAS['dias'] = @(@('0', $GRAFITE), @('8', $CR))                      # o Apura só avisa com mais de 7 dias
  $FUNCOES['conta'] = 4
  function DoRef($ref, $hst, $rotulo, $chave, $x, $y, $w, $h, $casas = 2, $regua = $null, $agrega = $null, $tam = 34) {
    if ($ids["$hst|$chave"]) { return (Cartao $rotulo "$hst|$chave" $x $y $w $h $casas $regua $agrega -ref $ref -tamValor $tam) }
    $qualquer = @($ids.Keys | Where-Object { $_ -like "$hst|*" })[0]
    Cartao "$rotulo · sem medição ainda" $qualquer $x $y $w $h -SoRotulo -tamRotulo 14
  }
  function Navegador($rotulo, $grupo, $ref) {
    @{ type = 'hostnavigator'; name = $rotulo; x = 0; y = 0; width = 16; height = 2; view_mode = 0; fields = @((f 2 'groupids.0' $grupo), (f 1 'reference' $ref)) }
  }
  $TELAS = 'Lançamentos', 'Caixa', 'Achados', 'Despesas', 'Fechamento', 'Outras'

  $cli = TelaUsabilidade 'apura' $REF_CLI $grp['2D Apura · Clientes'] $TELAS 'APCLI'

  $R = 'APGRP'; $G = $REF_GRP; $nomeG = $hosts[$G].name
  $proc = @(
    (Navegador 'Grupo' $grp['2D Apura · Grupos'] $R)
    (DoRef $R $G 'Falhas do worker' 'apura.worker.falha' 16 0 14 2 0 'sim' soma)
    (DoRef $R $G 'Baixar o ano (média)' 'apura.worker.baixa' 30 0 14 2 1 $null media)
    (DoRef $R $G 'Baixar o ano (pico)' 'apura.worker.baixa' 44 0 14 2 1 $null pico)
    (DoRef $R $G 'Conferir um ano (média)' 'apura.worker.confere' 58 0 14 2 1 $null media)
    (DoRef $R $G 'ERP · fonte não encontrada' 'apura.erp.sem_fonte' 0 2 18 2 0 'sim')
    (DoRef $R $G 'ERP · dias sem atualizar' 'apura.erp.dias' 18 2 18 2 0 'dias')
    (DoRef $R $G 'ERP · leitura (média)' 'apura.erp.tempo' 36 2 18 2 1 $null media)
    (DoRef $R $G 'ERP · lançamentos sem XML' 'apura.erp.sem_xml' 54 2 18 2 0)
  )
  $proc += (Grafico 'Worker · tempo por ano (s)' @(
      @{ host = $nomeG; item = 'Worker · tempo para baixar o ano'; cor = $SINAL; rotulo = 'Baixar o ano' }
      @{ host = $nomeG; item = 'Worker · tempo para conferir um ano'; cor = $LILAS; rotulo = 'Conferir um ano' }) 0 4 36 5 '!s' $null $R)
  $proc += (Grafico 'ERP · tempo de leitura (s)' @(@{ host = $nomeG; item = 'ERP · tempo de leitura'; cor = $AZUL; rotulo = 'Leitura do ERP' }) 36 4 36 5 '!s' $null $R)
  $paginas += @{ name = 'Usabilidade'; widgets = $cli }, @{ name = 'Processamento'; widgets = $proc }
} else { "Abas Usabilidade e Processamento ficam de fora: o coletor.py apura ainda não criou $REF_CLI e $REF_GRP na VPS" }

$json = Join-Path $PSScriptRoot 'painel-apura.json'
ConvertTo-Json -InputObject @{ name = $NOME; private = 0; auto_start = 0; pages = $paginas } -Depth 14 | Set-Content $json -Encoding UTF8
"Painel montado localmente: $($paginas.Count) aba(s), $(($paginas | ForEach-Object { $_.widgets.Count } | Measure-Object -Sum).Sum) widgets -> $json"
if (-not $Aplicar) { exit 0 }

$atual = @(Zabbix 'dashboard.get' @{ filter = @{ name = $NOME }; output = @('dashboardid') })
if ($atual.Count) { Zabbix 'dashboard.update' @{ dashboardid = $atual[0].dashboardid; pages = $paginas } | Out-Null; $id = $atual[0].dashboardid }
else { $id = (Zabbix 'dashboard.create' @{ name = $NOME; private = 0; auto_start = 0; pages = $paginas }).dashboardids[0] }
"Aplicado: http://187.77.56.125:6710/zabbix.php?action=dashboard.view&dashboardid=$id"
