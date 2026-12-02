#!/usr/bin/env bash
# Gera marca/tema-2d.css: o tema escuro do Zabbix com a paleta da 2D (Grafite #0F1217, Papel #F4F2EE, Sinal #C8F23C).
# Parte do CSS da própria imagem em uso, então rode de novo depois de atualizar o Zabbix (docker compose pull):
#   bash monitoramento/marca/gerar-tema.sh && docker compose -f monitoramento/docker-compose.yml up -d zabbix-web
# As cores de alerta (vermelho, âmbar, laranja) não mudam: nelas a cor é o significado.
set -euo pipefail
cd "$(dirname "$0")"
imagem=zabbix/zabbix-web-nginx-pgsql:alpine-7.0-latest

# MSYS_NO_PATHCONV: no Git Bash do Windows, impede que o caminho do container vire caminho do Windows
MSYS_NO_PATHCONV=1 docker run --rm --entrypoint cat "$imagem" /usr/share/zabbix/assets/styles/dark-theme.css | sed -E \
  -e 's/#(1c1c1c|191919|1f1f1f|212121)\b/#12161c/gI' \
  -e 's/#2b2b2b\b/#0f1217/gI' \
  -e 's/#303030\b/#161a20/gI' \
  -e 's/#383838\b/#1c2128/gI' \
  -e 's/#(3d3d3d|404040|414141)\b/#232931/gI' \
  -e 's/#454545\b/#2a313a/gI' \
  -e 's/#4f4f4f\b/#333b45/gI' \
  -e 's/#525252\b/#38404a/gI' \
  -e 's/#737373\b/#6b7480/gI' \
  -e 's/#(808080|9c9c9c|9d9d9d)\b/#8c939c/gI' \
  -e 's/#f2f2f2\b/#f4f2ee/gI' \
  -e 's/#dedede\b/#e2dfd8/gI' \
  -e 's/#c5c5c5\b/#c9c6bf/gI' \
  -e 's/#(4796c4|0275b8|768d99|59db8f)\b/#b6d36b/gI' \
  -e 's/#69808d\b/#2a313a/gI' \
  -e 's/#5e737e\b/#333b45/gI' \
  -e 's/#8599a4\b/#d3e6a0/gI' \
  -e 's/#00268e\b/#9dba52/gI' \
  > tema-2d.css

# O Sinal puro em área grande vira marca-texto (23/11): destaque usa o "Sinal suave" #B6D36B, e o botão é superfície
# Grafite com borda em Sinal, em vez de preenchido
cat >> tema-2d.css <<'CSS'

/* 2D: botão em superfície Grafite com borda Sinal */
button, .btn { border-color: #b6d36b; border-radius: 6px; }
button:hover, .btn:hover, button:active, .btn:active, button:focus, .btn:focus { border-color: #c8f23c; }

/* 2D: tipografia */
body, button, input, select, textarea, .btn { font-family: Inter, Arial, Tahoma, sans-serif; }

/* 2D: cartões do painel com cantos arredondados e título discreto */
.dashboard-grid-widget-container { border-radius: 10px; border: 1px solid #232931; overflow: hidden; }
.dashboard-grid-widget-header h4 { font-size: 11px; font-weight: 600; letter-spacing: .06em; text-transform: uppercase; color: #8c939c; }

/* 2D: seletor de período compacto; o período ativo ganha uma barra em Sinal */
.time-quick-range { padding: 6px 0; }
.time-quick-range .time-quick { padding: 0 10px; }
.time-quick-range .time-quick li { padding: 0; line-height: 20px; }
.time-quick-range .time-quick a { font-size: 11px; color: #c9c6bf; }
.time-quick-range .time-quick a:hover { color: #f4f2ee; }
.time-quick-range .time-quick .selected { background: none; color: #f4f2ee; box-shadow: inset 2px 0 0 #c8f23c; padding-left: 6px; }

/* 2D: seletor de período enxuto (23/11): ficam só os atalhos do dia a dia — últimos 7 e 30 dias, hoje, ontem,
   esta semana, semana anterior, este mês, mês anterior, última hora, últimas 3 horas, último dia. "De/Para" seguem para
   qualquer mês */
.filter-container.tabfilter-container .tabfilter-content-container { padding: 4px 0; }
.time-selection-container .time-input ul { padding: 0 0 4px; }
.time-quick li a { padding: 1px 8px; margin-bottom: 0; }
.time-quick-range .time-quick li { line-height: 18px; }
.time-quick li:has(> a[data-from="now-2d"]), .time-quick li:has(> a[data-from="now-3M"]),
.time-quick li:has(> a[data-from="now-6M"]), .time-quick li:has(> a[data-from="now-1y"]),
.time-quick li:has(> a[data-from="now-2y"]), .time-quick li:has(> a[data-from="now-2d/d"]),
.time-quick li:has(> a[data-from="now-1w/d"]), .time-quick li:has(> a[data-from="now-1y/y"]),
.time-quick li:has(> a[data-from="now/y"]), .time-quick li:has(> a[data-from="now-5m"]),
.time-quick li:has(> a[data-from="now-15m"]), .time-quick li:has(> a[data-from="now-30m"]),
.time-quick li:has(> a[data-from="now-6h"]),
.time-quick li:has(> a[data-from="now-12h"]),
.time-quick li:has(> a[data-from="now/d"][data-to="now"]), .time-quick li:has(> a[data-from="now/w"][data-to="now"]),
.time-quick li:has(> a[data-from="now/M"][data-to="now"]) { display: none; }
CSS

# A fonte entra logo depois do @charset: @import só vale antes de qualquer regra
sed -i "1a @import url('https://fonts.googleapis.com/css2?family=Inter:wght@400;600;700\&display=swap');" tema-2d.css

echo "tema-2d.css gerado ($(wc -c < tema-2d.css) bytes)"
