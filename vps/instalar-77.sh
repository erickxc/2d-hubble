#!/usr/bin/env bash
# 2D HUBBLE na VPS 77: tudo o que precisa de comando na máquina, num script só. Rodar como root, depois de clonar
# (git clone https://github.com/erickxc/2d-hubble.git /PRODUCAO/2d-hubble), nesta ordem:
#   bash /PRODUCAO/2d-hubble/vps/instalar-77.sh --conferir   só confere a máquina; não altera nada. Rodar primeiro
#   bash /PRODUCAO/2d-hubble/vps/instalar-77.sh              instala
# O que faz (o detalhe de cada passo está em docs/ADMIN-VPS77.md):
#   1. atualiza o repositório e testa o coletor
#   2. token da API do Zabbix: copia da VPS 187 (scp) ou pede para colar, uma vez, sem mostrar na tela
#   3. instala o zabbix-agent2 7.0 (passivo: só a 187 pergunta, na porta 10050), com os plugins Docker e PostgreSQL
#   4. firewall: se o ufw estiver ativo, libera a porta 10050 só para a 187 (não liga o ufw, não instala iptables-persistent)
#   5. banco DW: cria o usuário zbx_monitor (só lê estatísticas; nenhuma outra operação no DW), grava a senha no Zabbix
#      (texto secreto) e ativa os hosts vps-77 e pg-dw
#   6. roda os coletores dos 11 produtos duas vezes e põe no cron
#   7. confere: agente respondendo à 187 e Ping do banco = 1
# Pode rodar de novo: o que já está certo fica como está (a senha do zbx_monitor é trocada e regravada).
# Não mexe em container de produto, no banco DW (além do usuário) nem na configuração do PostgreSQL.
# Saída: a tela e /PRODUCAO/2d-lens-monitor/instalar-77-<data>.log. No fim, "RELATÓRIO": mande ao Erick.
set -u
REPO=${REPO:-/PRODUCAO/2d-hubble}; ESTADO=${ESTADO:-/PRODUCAO/2d-lens-monitor}; Z187=187.77.56.125   # variáveis só para o vps/teste.sh
export ZABBIX_URL=${ZABBIX_URL:-http://$Z187:6710/api_jsonrpc.php}
PRODUTOS="price metabase minio raptor p578 darj book-tevah acessos harmonizacao opti-77 alcance-77"
mkdir -p "$ESTADO"; LOG=$ESTADO/instalar-77${1:+-conferir}-$(date +%F-%H%M).log
exec > >(tee -a "$LOG") 2>&1
FALHAS=(); SEM_PRODUTO=""
passo() { echo; echo "== $1"; }
ok() { echo "   ok: $1"; }
falha() { FALHAS+=("$1"); echo "   FALHOU: $1"; }
fim() {
  echo; echo "================ RELATÓRIO (mande ao Erick) ================"
  if [ ${#FALHAS[@]} -eq 0 ]; then echo "77 ok"; else printf -- '- %s\n' "${FALHAS[@]}"; fi
  [ -n "$SEM_PRODUTO" ] && echo "containers sem produto: $SEM_PRODUTO"
  echo "(registro completo: $LOG)"; exit "${1:-0}"
}
pare() { falha "$1"; echo "   O script parou aqui: os passos seguintes dependem deste."; fim 1; }

[ "$(id -u)" = 0 ] || { echo "Rode como root: sudo bash $0"; exit 1; }
for c in docker python3 git crontab openssl curl; do command -v "$c" >/dev/null || pare "falta o comando $c"; done

# ---------------------------------------------------------------------------------------------------------------------
# --conferir: só confere se a máquina está como o script espera. Não altera nada (nem pacote, nem firewall, nem banco,
# nem cron, nem Zabbix); os únicos arquivos escritos são o registro. Rodar antes da instalação.
if [ "${1:-}" = --conferir ]; then
  fim() {
    echo; echo "================ CONFERÊNCIA (nada foi alterado) ================"
    if [ ${#FALHAS[@]} -eq 0 ]; then echo "77 pronta: pode rodar a instalação (sem --conferir)"; else echo "Resolver antes de instalar:"; printf -- '- %s\n' "${FALHAS[@]}"; fi
    echo "(registro: $LOG)"; exit 0
  }
  passo "Conferência da VPS 77 (somente leitura)"
  cd "$REPO" 2>/dev/null && ok "repositório em $REPO" || { falha "não achei $REPO (clone antes)"; fim; }
  [ -z "$(git status --porcelain --untracked-files=no)" ] && ok "sem mudança local no repositório" || falha "há mudança local em $REPO: o git pull da instalação recusaria"
  python3 -c 'import sys; sys.exit(sys.version_info < (3, 8))' && ok "Python $(python3 --version | cut -d' ' -f2)" || falha "o Python precisa ser 3.8 ou maior"
  [ "$(python3 coletor.py --teste 2>&1 | tail -1)" = ok ] && ok "coletor.py --teste" || falha "python3 coletor.py --teste não deu ok"
  if [ -s "$ESTADO/zabbix-token.txt" ]; then
    python3 vps/ajudante.py existe vps-77 >/dev/null 2>&1 && ok "token presente e aceito pela API ($ZABBIX_URL)" || falha "o token de $ESTADO/zabbix-token.txt foi recusado ou a API ($ZABBIX_URL) não respondeu"
  elif ssh -o BatchMode=yes -o ConnectTimeout=10 "root@$Z187" true 2>/dev/null; then ok "sem token ainda; a instalação copia da 187 por SSH"
  else echo "   aviso: sem token e sem SSH para a 187: a instalação vai pedir para colar o token (conteúdo de $ESTADO/zabbix-token.txt da 187)"
  fi
  curl -fs -o /dev/null --max-time 10 "http://$Z187:6710/" && ok "site do Zabbix na 187 alcançável (porta 6710)" || falha "a 77 não alcança http://$Z187:6710 (coletores não conseguiriam enviar)"
  . /etc/os-release 2>/dev/null; ID=${ID:-desconhecido}; VERSION_ID=${VERSION_ID:-}
  if command -v zabbix_agent2 >/dev/null; then ok "zabbix-agent2 já instalado: $(zabbix_agent2 -V 2>/dev/null | head -1)"
  elif systemctl list-unit-files 2>/dev/null | grep -q '^zabbix-agent\.service'; then falha "existe o agente antigo (zabbix-agent): a instalação não instalaria o agent2"
  else
    case "$ID" in
      ubuntu|debian) curl -fsI -o /dev/null "https://repo.zabbix.com/zabbix/7.0/$ID/pool/main/z/zabbix-release/zabbix-release_latest_7.0+$ID${VERSION_ID}_all.deb" \
                       && ok "pacote do Zabbix 7.0 disponível para $ID $VERSION_ID" || falha "não há pacote do Zabbix 7.0 para $ID $VERSION_ID" ;;
      *) falha "sistema $ID $VERSION_ID: o script só instala o agente em Ubuntu ou Debian" ;;
    esac
  fi
  if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q 'Status: active'; then ok "ufw ativo: a instalação libera a 10050 só para a 187"
  else ok "ufw desligado: nenhuma regra será criada"; fi
  DWC=$(docker ps --format '{{.Names}} {{.Ports}}' | awk '/:54320->/ {print $1; exit}')
  if [ -n "$DWC" ]; then
    docker exec "$DWC" sh -c 'psql -U "${POSTGRES_USER:-postgres}" -d "${POSTGRES_DB:-postgres}" -tAc "select 1"' >/dev/null 2>&1 \
      && ok "banco DW no container $DWC (porta 54320); psql entra" || falha "banco DW no container $DWC, mas o psql não entrou"
  elif ss -ltn 2>/dev/null | grep -q ':54320 '; then ok "banco DW no sistema (porta 54320); a instalação usa o usuário postgres"
  else falha "não achei o banco DW na porta 54320"; fi
  echo "   containers desta máquina: $(docker ps --format '{{.Names}}' | sort | tr '\n' ' ')"
  fim
fi

# ---------------------------------------------------------------------------------------------------------------------
passo "1. Repositório"
cd "$REPO" || pare "não achei $REPO (clone antes: git clone https://github.com/erickxc/2d-hubble.git $REPO)"
git pull --ff-only -q || pare "git pull recusou (há mudança local em $REPO)"
ok "versão $(git log -1 --format='%h %s')"
python3 -c 'import sys; sys.exit(sys.version_info < (3, 8))' || pare "o Python precisa ser 3.8 ou maior ($(python3 --version))"
[ "$(python3 coletor.py --teste 2>&1 | tail -1)" = ok ] || pare "python3 coletor.py --teste não deu ok"
ok "testes do coletor"

# ---------------------------------------------------------------------------------------------------------------------
passo "2. Token da API do Zabbix"
TOK=$ESTADO/zabbix-token.txt
if [ ! -s "$TOK" ]; then
  if scp -q -o BatchMode=yes -o ConnectTimeout=10 "root@$Z187:$ESTADO/zabbix-token.txt" "$TOK" 2>/dev/null; then ok "token copiado da VPS 187"
  elif [ -t 0 ]; then
    read -rsp "   Cole o token (conteúdo de $ESTADO/zabbix-token.txt na VPS 187) e tecle Enter: " T; echo
    printf '%s\n' "$T" > "$TOK"; unset T
  fi
fi
[ -s "$TOK" ] || pare "sem o token em $TOK (copie o arquivo da VPS 187 e rode de novo)"
chmod 600 "$TOK"
python3 vps/ajudante.py existe vps-77 || pare "a API do Zabbix ($ZABBIX_URL) não respondeu ou recusou o token"
ok "API do Zabbix aceitou o token"

# ---------------------------------------------------------------------------------------------------------------------
passo "3. Agente do Zabbix (zabbix-agent2 7.0)"
AGENTE=1
if systemctl list-unit-files 2>/dev/null | grep -q '^zabbix-agent\.service'; then
  falha "já existe o agente antigo (zabbix-agent) nesta máquina: o agent2 não foi instalado"; AGENTE=0
elif ! command -v zabbix_agent2 >/dev/null; then
  . /etc/os-release 2>/dev/null; ID=${ID:-desconhecido}; VERSION_ID=${VERSION_ID:-}
  case "$ID" in
    ubuntu|debian)
      if curl -fsSL -o /tmp/zabbix-release.deb "https://repo.zabbix.com/zabbix/7.0/$ID/pool/main/z/zabbix-release/zabbix-release_latest_7.0+$ID${VERSION_ID}_all.deb" \
         && dpkg -i /tmp/zabbix-release.deb >/dev/null && apt-get update -qq \
         && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq zabbix-agent2 zabbix-agent2-plugin-postgresql >/dev/null; then
        ok "zabbix-agent2 instalado"
      else falha "não consegui instalar o zabbix-agent2 ($ID $VERSION_ID)"; AGENTE=0; fi ;;
    *) falha "sistema $ID $VERSION_ID sem pacote do Zabbix: agente não instalado"; AGENTE=0 ;;
  esac
fi
if [ $AGENTE = 1 ]; then
  zabbix_agent2 -V 2>/dev/null | head -1 | grep -q ' 7\.0\.' || falha "o agente instalado não é 7.0: $(zabbix_agent2 -V 2>/dev/null | head -1)"
  dpkg -s zabbix-agent2-plugin-postgresql >/dev/null 2>&1 || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq zabbix-agent2-plugin-postgresql >/dev/null \
    || falha "não consegui instalar o plugin de PostgreSQL do agente"
  CONF=${ZBX_CONF:-/etc/zabbix/zabbix_agent2.conf}
  [ -e "$CONF.antes-hubble" ] || cp "$CONF" "$CONF.antes-hubble"
  # Server: só a 187 pode perguntar. ServerActive comentado: agente só passivo (a 10051 da 187 é fechada). Hostname = host no Zabbix
  sed -i -e 's/^Server=.*/Server=187.77.56.125/' -e 's/^ServerActive=/# ServerActive=/' -e 's/^Hostname=.*/Hostname=vps-77/' "$CONF"
  grep -q '^Server=187.77.56.125$' "$CONF" || echo 'Server=187.77.56.125' >> "$CONF"
  grep -q '^Hostname=vps-77$' "$CONF" || echo 'Hostname=vps-77' >> "$CONF"
  usermod -aG docker zabbix
  systemctl enable -q zabbix-agent2 && systemctl restart zabbix-agent2
  sleep 3
  systemctl is-active -q zabbix-agent2 && ok "agente rodando" || falha "o agente não ficou rodando (journalctl -u zabbix-agent2)"
  runuser -u zabbix -- zabbix_agent2 -t docker.ping 2>/dev/null | grep -q '|1\]' && ok "agente lê o Docker" || falha "o agente não lê o Docker (docker.ping)"
fi

# ---------------------------------------------------------------------------------------------------------------------
passo "4. Firewall"
if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q 'Status: active'; then
  ufw allow from $Z187 to any port 10050 proto tcp comment 'Zabbix server 187' >/dev/null && ok "ufw: porta 10050 liberada só para a 187"
else
  ok "ufw desligado: nenhuma regra criada (o agente só responde à 187 pelo Server=)"
fi

# ---------------------------------------------------------------------------------------------------------------------
passo "5. Banco DW: usuário de monitoramento e hosts no Zabbix"
DWC=$(docker ps --format '{{.Names}} {{.Ports}}' | awk '/:54320->/ {print $1; exit}')
PW=$(openssl rand -hex 20); DB=""
SQL="SELECT 'CREATE ROLE zbx_monitor LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'zbx_monitor')\\gexec
ALTER ROLE zbx_monitor LOGIN PASSWORD '$PW';
GRANT pg_monitor TO zbx_monitor;"
if [ -n "$DWC" ]; then
  if docker exec "$DWC" sh -c 'psql -U "${POSTGRES_USER:-postgres}" -d postgres -tAc "select 1"' >/dev/null 2>&1; then DB=postgres
  else DB=$(docker exec "$DWC" sh -c 'printf %s "${POSTGRES_DB:-}"'); fi
  [ -n "$DB" ] && printf '%s\n' "$SQL" | docker exec -i "$DWC" sh -c "psql -q -v ON_ERROR_STOP=1 -U \"\${POSTGRES_USER:-postgres}\" -d '$DB'" >/dev/null \
    && ok "DW (container $DWC): usuário zbx_monitor com o papel pg_monitor" || { falha "DW (container $DWC): não consegui criar o usuário zbx_monitor"; DB=""; }
elif ss -ltn 2>/dev/null | grep -q ':54320 '; then
  DB=postgres
  printf '%s\n' "$SQL" | runuser -u postgres -- psql -q -v ON_ERROR_STOP=1 -p 54320 -d postgres >/dev/null \
    && ok "DW (PostgreSQL do sistema, porta 54320): usuário zbx_monitor com o papel pg_monitor" || { falha "DW: não consegui criar o usuário zbx_monitor"; DB=""; }
else
  falha "não achei o banco DW na porta 54320: pg-dw fica desativado"
fi
if [ -n "$DB" ]; then
  EXTRA_DB=(); [ "$DB" != postgres ] && EXTRA_DB=("$DB")
  printf '%s' "$PW" | python3 vps/ajudante.py senha pg-dw "${EXTRA_DB[@]}" || falha "pg-dw: não consegui gravar a senha no Zabbix"
fi
unset PW SQL
if [ $AGENTE = 1 ]; then
  python3 vps/ajudante.py ativar vps-77 || falha "vps-77: não consegui ativar no Zabbix"
  [ -n "$DB" ] && { python3 vps/ajudante.py ativar pg-dw || falha "pg-dw: não consegui ativar no Zabbix"; }
fi

# ---------------------------------------------------------------------------------------------------------------------
passo "6. Coletores, duas voltas (a primeira cria os itens; é normal ela avisar 'Item is not in configuration cache')"
for p in $PRODUTOS; do python3 coletor.py "$p" >/dev/null 2>&1; done
sleep 60
for p in $PRODUTOS; do
  SAIDA=$(python3 coletor.py "$p" 2>&1); C=$?
  S=$(grep -o 'sem produto: .*' <<<"$SAIDA" | tail -1); [ -n "$S" ] && SEM_PRODUTO=${S#sem produto: }
  if [ $C = 0 ]; then ok "$p"; else falha "coletor $p: código $C: $(grep -iE 'erro|error|falh|nenhum|não existe|permiss' <<<"$SAIDA" | tail -2 | tr '\n' ' ')"; fi
done
ATUAL=$(crontab -l 2>/dev/null)
printf '%s\n' "$ATUAL" > "$ESTADO/crontab-antes-$(date +%F-%H%M).txt"
{ grep -v -e 'coletor.py' -e '^ZABBIX_URL=' <<<"$ATUAL"; cat <<'EOF'
ZABBIX_URL=http://187.77.56.125:6710/api_jsonrpc.php
*/5  * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py price      >> /PRODUCAO/2d-lens-monitor/coletor-price.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py metabase   >> /PRODUCAO/2d-lens-monitor/coletor-metabase.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py minio      >> /PRODUCAO/2d-lens-monitor/coletor-minio.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py raptor     >> /PRODUCAO/2d-lens-monitor/coletor-raptor.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py p578       >> /PRODUCAO/2d-lens-monitor/coletor-p578.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py darj       >> /PRODUCAO/2d-lens-monitor/coletor-darj.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py book-tevah >> /PRODUCAO/2d-lens-monitor/coletor-book-tevah.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py acessos    >> /PRODUCAO/2d-lens-monitor/coletor-acessos.log 2>&1
*/5  * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py harmonizacao >> /PRODUCAO/2d-lens-monitor/coletor-harmonizacao.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py opti-77    >> /PRODUCAO/2d-lens-monitor/coletor-opti-77.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py alcance-77 >> /PRODUCAO/2d-lens-monitor/coletor-alcance-77.log 2>&1
EOF
} | grep -v '^$' | crontab -
[ "$(crontab -l | grep -c 'coletor.py')" = 11 ] && ok "11 coletores no cron" || falha "o cron não ficou com 11 coletores"

# ---------------------------------------------------------------------------------------------------------------------
passo "7. Conferência no Zabbix (até 4 minutos cada)"
if [ $AGENTE = 1 ]; then
  python3 vps/ajudante.py agente vps-77 240 || falha "vps-77: a 187 não alcançou o agente (porta 10050). Se o ufw está desligado, veja o firewall do painel da hospedagem: liberar TCP 10050 de 187.77.56.125"
  [ -n "$DB" ] && { python3 vps/ajudante.py ping pg-dw 240 || falha "pg-dw: o Ping do banco não deu 1 (motivo acima)"; }
fi

fim 0
