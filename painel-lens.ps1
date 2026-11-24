# Painel "2D Lens" do Zabbix da VPS 187 (id 401): o que é só do Lens, no estilo dos outros painéis.
# Site, container, disponibilidade e certificado do Lens ficam no Observabilidade 2D (aba Lens).
#  - Experiência: APDEX, requisições, atualização dos dados; tempo de cada tela, APDEX por módulo, tempo de cada cálculo
#  - Uso: visitas, deploy, acessos e cliques por tela, último acesso; logs de requisição
# Filtro "Cliente" no topo de cada aba (um host por cliente no grupo "2D Lens · Clientes"). Os itens dos clientes vêm do
# coletor do Lens na VPS (coletor-logs-docker.py, no repositório do Lens); item que ainda não recebeu medição mostra
# "sem medição ainda". Substitui o montar-painel.ps1 do repositório do Lens.
# Por padrão só LÊ o Zabbix e grava o painel em JSON local (painel-lens.json, ao lado). -Aplicar grava.
# Uso: powershell -File painel-lens.ps1 [-Aplicar] [-Token <arquivo>]
param([switch]$Aplicar, [string]$Token = (Join-Path $env:LOCALAPPDATA '2d-lens-monitor\zabbix-token-vps.txt'))
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'comum.ps1')

$NOME = '2D Lens'
$LENS = '2d-lens'
$CLIENTE = 'Quality'   # cliente de referência: os cartões nascem com os itens dele e o filtro troca o cliente
$TELAS = 'Visão geral', 'SKUs', 'Produtos', 'Fabricantes', 'Acompanhamento', 'Configuração'

$hosts = @{}; $ids = @{}
foreach ($h in (Zabbix 'host.get' @{ filter = @{ host = @($LENS, $CLIENTE) }; output = @('hostid', 'host', 'name') })) { $hosts[$h.host] = $h }
foreach ($i in (Zabbix 'item.get' @{ hostids = @($hosts.Values | ForEach-Object { $_.hostid }); output = @('itemid', 'key_'); selectHosts = @('host') })) { $ids["$($i.hosts[0].host)|$($i.key_)"] = $i.itemid }
$grupoClientes = (Zabbix 'hostgroup.get' @{ filter = @{ name = '2D Lens · Clientes' }; output = @('groupid') })[0].groupid

$REGUAS['apdex'] = @(@('0', $CR), @('0.5', $AT), @('0.8', $GRAFITE))   # meta da 2D 0,80; abaixo de 0,50 é inaceitável
$REGUAS['tela']  = @(@('0', $GRAFITE), @('2.5', $AT), @('4', $CR))     # LCP das Core Web Vitals
$REGUAS['atraso'] = @(@('0', $GRAFITE), @('1', $CR))                   # dias úteis sem a venda esperada

# Cartão do cliente: segue o filtro; se o item ainda não existe no cliente de referência, um aviso no lugar
function DoCliente($rotulo, $chave, $x, $y, $w, $h, $casas = 2, $regua = $null, $agrega = $null, $ref, $tamValor = 34, $unidades = $null) {
  $k = "$CLIENTE|$chave"
  if ($ids[$k]) { return (Cartao $rotulo $k $x $y $w $h $casas $regua $agrega -ref $ref -tamValor $tamValor -unidades $unidades) }
  Cartao "$rotulo · sem medição ainda" "$CLIENTE|lens.nota" $x $y $w $h -SoRotulo -tamRotulo 14
}
function Cliente($ref) {
  @{ type = 'hostnavigator'; name = 'Cliente'; x = 0; y = 0; width = 16; height = 2; view_mode = 0; fields = @((f 2 'groupids.0' $grupoClientes), (f 1 'reference' $ref)) }
}
function Linha($itens, $y, $casas, $regua, $agrega, $ref) {
  $i = 0; foreach ($e in $itens.GetEnumerator()) { DoCliente $e.Key $e.Value (12 * $i) $y 12 2 $casas $regua $agrega $ref; $i++ }
}

$FUNCOES['conta'] = 4   # contagem de valores no período (requisições)

# ---------- Experiência ----------
$R = 'CLEXP'
$exp = @(
  (Cliente $R)
  (DoCliente 'APDEX · meta 0,80' 'lens.nota' 16 0 14 2 2 'apdex' media $R)
  (DoCliente 'Requisições' 'lens.nota' 30 0 14 2 0 $null conta $R)
  (DoCliente 'Dados até' 'lens.dados.fim' 44 0 14 2 0 $null $null $R 18)
  (DoCliente 'Atraso dos dados (dias úteis)' 'lens.dados.atraso' 58 0 14 2 0 'atraso' $null $R)
)
$exp += Linha ([ordered]@{ 'Abrir Visão geral' = 'lens.tela.tempo["Visão geral"]'; 'Abrir SKUs' = 'lens.tela.tempo["SKUs"]'; 'Abrir Produtos' = 'lens.tela.tempo["Produtos"]'
    'Abrir Fabricantes' = 'lens.tela.tempo["Fabricantes"]'; 'Filtrar SKUs' = 'lens.filtro.tempo["SKUs"]'; 'Abrir detalhe do produto' = 'lens.jornada.tempo["Detalhe do produto"]' }) 2 2 'tela' media $R
$exp += Linha ([ordered]@{ 'APDEX · Login' = 'lens.modulo.nota["Login"]'; 'APDEX · Visão geral' = 'lens.modulo.nota["Visão geral"]'; 'APDEX · SKUs' = 'lens.modulo.nota["SKUs"]'
    'APDEX · Detalhe do produto' = 'lens.modulo.nota["Detalhe do produto"]'; 'APDEX · Produtos' = 'lens.modulo.nota["Produtos"]'; 'APDEX · Fabricantes' = 'lens.modulo.nota["Fabricantes"]' }) 4 2 'apdex' media $R
$exp += Linha ([ordered]@{ 'Cálculo · leitura da base' = 'lens.etapa.tempo["leitura_base"]'; 'Cálculo · margem' = 'lens.etapa.tempo["margem"]'; 'Cálculo · curva da Price' = 'lens.etapa.tempo["curva"]'
    'Cálculo · tendências' = 'lens.etapa.tempo["tendencias"]'; 'Cálculo · giro' = 'lens.etapa.tempo["giro"]'; 'Cálculo · premissas' = 'lens.etapa.tempo["premissas_equilibrar"]' }) 6 2 $null media $R
$exp += (Grafico 'APDEX ao longo do período' @(@{ host = $CLIENTE; item = 'APDEX dos usuários (nota por requisição)'; cor = $SINAL; rotulo = 'APDEX' }) 0 8 36 5 $null $null $R)
$exp += (Grafico 'Tempo para abrir cada tela (s)' @(
    @{ host = $CLIENTE; item = 'Tela · Visão geral'; cor = $SINAL; rotulo = 'Visão geral' }
    @{ host = $CLIENTE; item = 'Tela · SKUs'; cor = $AZUL; rotulo = 'SKUs' }
    @{ host = $CLIENTE; item = 'Tela · Produtos'; cor = $LILAS; rotulo = 'Produtos' }
    @{ host = $CLIENTE; item = 'Tela · Fabricantes'; cor = 'E59866'; rotulo = 'Fabricantes' }) 36 8 36 5 '!s' $null $R)

# ---------- Uso ----------
$R = 'CLUSO'
$uso = @(
  (Cliente $R)
  (DoCliente 'Visitas no período' 'lens.visita' 16 0 14 2 0 $null soma $R)
  (DoCliente 'Visitas por dia (30 d)' 'lens.visita.media30d' 30 0 14 2 1 $null $null $R)
  (DoCliente 'Requisições no período' 'lens.nota' 44 0 14 2 0 $null conta $R)
  (Cartao 'Horas desde o último deploy' "$LENS|lens.deploy.idade" 58 0 14 2 1)
)
$i = 0
foreach ($t in $TELAS) {
  $uso += (DoCliente "$t · acessos" "lens.acesso[`"$t`"]" (12 * $i) 2 12 2 0 $null soma $R)
  $uso += (DoCliente "$t · cliques" "lens.clique[`"$t`"]" (12 * $i) 4 12 2 0 $null soma $R)
  $uso += (DoCliente "$t · último acesso" "lens.ultimo.ha[`"$t`"]" (12 * $i) 6 12 2 0 $null $null $R 22)
  $i++
}
$uso += (Historico 'Logs do Lens (requisições)' @(, @('Requisição', "$LENS|lens.logs")) 0 8 72 5)

$paginas = @(@{ name = 'Experiência'; widgets = $exp }, @{ name = 'Uso'; widgets = $uso })
$json = Join-Path $PSScriptRoot 'painel-lens.json'
ConvertTo-Json -InputObject @{ name = $NOME; private = 0; auto_start = 0; pages = $paginas } -Depth 14 | Set-Content $json -Encoding UTF8
"Painel montado localmente: $($paginas.Count) abas, $(($paginas | ForEach-Object { $_.widgets.Count } | Measure-Object -Sum).Sum) widgets -> $json"
if (-not $Aplicar) { exit 0 }

$atual = @(Zabbix 'dashboard.get' @{ filter = @{ name = $NOME }; output = @('dashboardid') })
if ($atual.Count) { Zabbix 'dashboard.update' @{ dashboardid = $atual[0].dashboardid; pages = $paginas } | Out-Null; $id = $atual[0].dashboardid }
else { $id = (Zabbix 'dashboard.create' @{ name = $NOME; private = 0; auto_start = 0; pages = $paginas }).dashboardids[0] }
"Aplicado: http://187.77.56.125:6710/zabbix.php?action=dashboard.view&dashboardid=$id"
