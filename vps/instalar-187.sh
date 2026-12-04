#!/usr/bin/env bash
# 2D HUBBLE na VPS 187: tudo o que precisa de comando na máquina, num script só. Rodar como root, nesta ordem:
#   bash vps/instalar-187.sh --conferir    só confere a máquina; não altera nada. Rodar primeiro e resolver o que apontar
#   bash vps/instalar-187.sh               instala (na primeira vez, a pasta ainda é /PRODUCAO/observabilidade-2d)
# O que faz (o detalhe de cada passo está em docs/ADMIN-VPS187.md):
#   1. move /PRODUCAO/observabilidade-2d para /PRODUCAO/2d-hubble, atualiza do GitHub e testa o coletor
#   2. troca o bloco dos coletores no cron (8 produtos; sem Baixar XML; Harmonização da 187 só erros, */30; Evolution */30)
#   3. roda cada coletor duas vezes (a primeira cria os itens novos)
#   4. cria o usuário zbx_monitor (só lê estatísticas) nos bancos do 2D Hub e do Zabbix, com senha gerada na hora
#   5. arquivo extra do compose do Zabbix (o original não é editado): agente com os processos da máquina e na rede do
#      banco do 2D Hub; web com a marca do 2d-hubble (logo do HUBBLE no login). Recria só o agente e o web
#   6. grava a senha de cada banco no Zabbix (texto secreto), ativa os hosts pg-2d-hub e pg-zabbix e confere o Ping
# Pode rodar de novo: o que já está certo fica como está (a senha dos bancos é trocada e regravada).
# Não mexe em container de produto, no servidor nem no banco do Zabbix, nem no banco do Evolution.
# Saída: a tela e /PRODUCAO/2d-lens-monitor/instalar-187-<data>.log. No fim, "RELATÓRIO": mande ao Erick.
set -u
REPO=${REPO:-/PRODUCAO/2d-hubble}; ANTIGO=${ANTIGO:-/PRODUCAO/observabilidade-2d}; ESTADO=${ESTADO:-/PRODUCAO/2d-lens-monitor}   # variáveis só para o vps/teste.sh
A=zabbix-2d-zabbix-agent-1; W=zabbix-2d-zabbix-web-1
PRODUTOS="lens apura pregao harmonizacao-187 hub alcance opti-web evolution"
mkdir -p "$ESTADO"; LOG=$ESTADO/instalar-187${1:+-conferir}-$(date +%F-%H%M).log
exec > >(tee -a "$LOG") 2>&1
FALHAS=()
passo() { echo; echo "== $1"; }
ok() { echo "   ok: $1"; }
falha() { FALHAS+=("$1"); echo "   FALHOU: $1"; }
fim() {
  echo; echo "================ RELATÓRIO (mande ao Erick) ================"
  if [ ${#FALHAS[@]} -eq 0 ]; then echo "187 ok"; else printf -- '- %s\n' "${FALHAS[@]}"; fi
  echo "(registro completo: $LOG)"; exit "${1:-0}"
}
pare() { falha "$1"; echo "   O script parou aqui: os passos seguintes dependem deste."; fim 1; }

[ "$(id -u)" = 0 ] || { echo "Rode como root: sudo bash $0"; exit 1; }
for c in docker python3 git crontab openssl curl; do command -v "$c" >/dev/null || pare "falta o comando $c"; done
docker compose version >/dev/null 2>&1 || pare "falta o docker compose (plugin v2)"

# ---------------------------------------------------------------------------------------------------------------------
# --conferir: só confere se a máquina está como o script espera. Não altera nada (nem cron, nem pasta, nem container,
# nem banco, nem Zabbix); os únicos arquivos escritos são o registro e temporários em /tmp. Rodar antes da instalação.
if [ "${1:-}" = --conferir ]; then
  fim() {
    echo; echo "================ CONFERÊNCIA (nada foi alterado) ================"
    if [ ${#FALHAS[@]} -eq 0 ]; then echo "187 pronta: pode rodar a instalação (sem --conferir)"; else echo "Resolver antes de instalar:"; printf -- '- %s\n' "${FALHAS[@]}"; fi
    echo "(registro: $LOG)"; exit 0
  }
  AQUI=$(cd "$(dirname "$0")/.." && pwd)
  passo "Conferência da VPS 187 (somente leitura)"
  if [ -d "$ANTIGO" ] && [ -e "$REPO" ]; then falha "existem $ANTIGO e $REPO: a instalação pararia (deixe só uma)"; fi
  ok "repositório em $AQUI"
  (cd "$AQUI" && git ls-remote -q https://github.com/erickxc/2d-hubble.git HEAD >/dev/null 2>&1) && ok "acesso ao GitHub (erickxc/2d-hubble)" || falha "sem acesso ao repositório erickxc/2d-hubble no GitHub (login/token)"
  [ -z "$(cd "$AQUI" && git status --porcelain --untracked-files=no)" ] && ok "sem mudança local no repositório" || falha "há mudança local em $AQUI: o git pull da instalação recusaria"
  [ "$(cd "$AQUI" && python3 coletor.py --teste 2>&1 | tail -1)" = ok ] && ok "coletor.py --teste" || falha "python3 coletor.py --teste não deu ok"
  [ -f "$AQUI/vps/ajudante.py" ] && [ "$(python3 "$AQUI/vps/ajudante.py" --teste 2>&1 | tail -1)" = ok ] && ok "ajudante.py --teste" || falha "vps/ajudante.py ausente ou com teste falhando (faltou git pull?)"
  python3 "$AQUI/vps/ajudante.py" existe vps-187 >/dev/null 2>&1 && ok "API do Zabbix aceita o token" || falha "a API do Zabbix (127.0.0.1:8080) não respondeu ou recusou o token de $ESTADO/zabbix-token.txt"
  if crontab -l 2>/dev/null | grep -q coletor; then ok "coletores no cron do root ($(crontab -l | grep -c coletor) linhas hoje)"
  else
    OUTRO=$(grep -ls coletor /var/spool/cron/crontabs/* /etc/cron.d/* /etc/crontab 2>/dev/null | tr '\n' ' ')
    [ -n "$OUTRO" ] && falha "os coletores estão em outro cron ($OUTRO): a instalação não mexeria no cron" || ok "nenhum coletor no cron hoje (o bloco novo será criado)"
  fi
  for c in $A $W zabbix-2d-zabbix-server-1 zabbix-2d-postgres-1 2d-hub-postgres-1; do
    [ "$(docker inspect "$c" --format '{{.State.Running}}' 2>/dev/null)" = true ] && ok "container $c rodando" || falha "container $c não existe ou está parado"
  done
  docker exec "$A" ls /usr/sbin/zabbix-agent2-plugin/ 2>/dev/null | grep -q postgresql && ok "agente com o plugin de PostgreSQL" || falha "o agente não tem o plugin de PostgreSQL: os bancos ficariam sem monitoramento (o resto segue)"
  for c in 2d-hub-postgres-1 zabbix-2d-postgres-1; do
    docker exec "$c" sh -c 'psql -U "${POSTGRES_USER:-postgres}" -d "${POSTGRES_DB:-postgres}" -tAc "select 1"' >/dev/null 2>&1 && ok "psql entra no $c" || falha "não consegui entrar com psql no $c"
  done
  lbl() { docker inspect "$1" --format "{{ index .Config.Labels \"$2\" }}" 2>/dev/null; }
  PROJ=$(lbl $A com.docker.compose.project); DIR=$(lbl $A com.docker.compose.project.working_dir); ARQS=$(lbl $A com.docker.compose.project.config_files)
  SA=$(lbl $A com.docker.compose.service); SW=$(lbl $W com.docker.compose.service)
  echo "   compose do Zabbix: projeto=$PROJ pasta=$DIR arquivo(s)=$ARQS agente=$SA web=$SW"
  [ "$PROJ" = zabbix-2d ] && [ -n "$DIR" ] && [ -n "$SA" ] && [ -n "$SW" ] || falha "compose do Zabbix diferente do esperado (projeto zabbix-2d)"
  for f in docker-compose.override.yml compose.override.yaml docker-compose.hubble.yml; do
    [ -e "$DIR/$f" ] && ! grep -q 'Gerado por /PRODUCAO/2d-hubble/vps/instalar-187.sh' "$DIR/$f" && falha "já existe $DIR/$f, que não é deste script: o passo do compose seria pulado"
  done
  FB=(); IFS=',' read -ra LISTA <<<"$ARQS"; for f in "${LISTA[@]}"; do case "$f" in *override*|*hubble*) ;; *) FB+=(-f "$f");; esac; done
  REDE=$(docker inspect 2d-hub-postgres-1 --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' 2>/dev/null | awk '{print $1}')
  if (cd "$DIR" 2>/dev/null && docker compose -p "$PROJ" "${FB[@]}" config --format json > /tmp/hubble-base.json 2>/tmp/hubble-erro.txt) \
     && python3 "$AQUI/vps/ajudante.py" override /tmp/hubble-base.json "$SA" "$SW" "${REDE:--}" /PRODUCAO/2d-hubble/marca > /tmp/hubble-extra.yml \
     && (cd "$DIR" && docker compose -p "$PROJ" "${FB[@]}" -f /tmp/hubble-extra.yml config -q 2>/tmp/hubble-erro.txt); then
    ok "o arquivo extra do compose valida (montado em /tmp/hubble-extra.yml, não aplicado)"
  else falha "o compose do Zabbix com o arquivo extra não validou: $(tail -1 /tmp/hubble-erro.txt 2>/dev/null)"; fi
  [ -d "$AQUI/marca" ] && ok "pasta da marca no repositório" || falha "falta a pasta marca/ no repositório"
  curl -fs -o /dev/null http://127.0.0.1:8080/ && ok "site do Zabbix responde em 127.0.0.1:8080" || falha "o site do Zabbix não respondeu em 127.0.0.1:8080"
  fim
fi

# ---------------------------------------------------------------------------------------------------------------------
passo "1. Repositório"
if [ -d "$ANTIGO" ] && [ -e "$REPO" ]; then pare "existem $ANTIGO e $REPO; não sei qual usar (nada foi alterado)"; fi
if [ -d "$ANTIGO" ]; then mv "$ANTIGO" "$REPO" && ok "pasta movida para $REPO" || pare "não consegui mover $ANTIGO para $REPO"; fi
cd "$REPO" || pare "não achei $REPO"
git remote set-url origin https://github.com/erickxc/2d-hubble.git
git pull --ff-only -q || pare "git pull recusou (há mudança local em $REPO: $(git status --short | tr '\n' ' '))"
ok "versão $(git log -1 --format='%h %s')"
[ "$(python3 coletor.py --teste 2>&1 | tail -1)" = ok ] || pare "python3 coletor.py --teste não deu ok"
[ "$(python3 vps/ajudante.py --teste 2>&1 | tail -1)" = ok ] || pare "python3 vps/ajudante.py --teste não deu ok"
python3 vps/ajudante.py existe vps-187 || pare "a API do Zabbix (127.0.0.1:8080) não respondeu ou recusou o token de $ESTADO/zabbix-token.txt"
ok "testes do coletor e API do Zabbix"

# ---------------------------------------------------------------------------------------------------------------------
passo "2. Cron"
ATUAL=$(crontab -l 2>/dev/null)
OUTRO=""
if ! grep -q 'coletor' <<<"$ATUAL"; then
  OUTRO=$(grep -ls 'coletor' /var/spool/cron/crontabs/* /etc/cron.d/* /etc/crontab 2>/dev/null | tr '\n' ' ')
fi
if [ -n "$OUTRO" ]; then
  falha "os coletores estão no cron de outro lugar ($OUTRO), não no do root: cron NÃO alterado"
else
  printf '%s\n' "$ATUAL" > "$ESTADO/crontab-antes-$(date +%F-%H%M).txt"
  grep -q 'coletor-logs-docker.py' <<<"$ATUAL" && echo "   aviso: o coletor antigo do Lens estava no cron e saiu (o novo faz o mesmo trabalho)"
  { grep -v -e 'coletor.py' -e 'coletor-logs-docker.py' <<<"$ATUAL"; cat <<'EOF'
*/2  * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py lens         >> /PRODUCAO/2d-lens-monitor/coletor-lens.log 2>&1
*/5  * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py apura        >> /PRODUCAO/2d-lens-monitor/coletor-apura.log 2>&1
*/5  * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py pregao       >> /PRODUCAO/2d-lens-monitor/coletor-pregao.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py harmonizacao-187 >> /PRODUCAO/2d-lens-monitor/coletor-harmonizacao-187.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py hub          >> /PRODUCAO/2d-lens-monitor/coletor-hub.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py alcance      >> /PRODUCAO/2d-lens-monitor/coletor-alcance.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py opti-web     >> /PRODUCAO/2d-lens-monitor/coletor-opti-web.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py evolution    >> /PRODUCAO/2d-lens-monitor/coletor-evolution.log 2>&1
EOF
  } | grep -v '^$' | crontab -
  NOVO=$(crontab -l)
  [ "$(grep -c 'coletor.py' <<<"$NOVO")" = 8 ] && ok "8 coletores no cron" || falha "o cron não ficou com 8 coletores"
  # só as linhas de coletor (monitoramento); rotinas do próprio Baixar XML ou da Virada no cron não são tocadas nem conferidas
  VELHA=$(grep 'coletor' <<<"$NOVO" | grep -e observabilidade-2d -e baixar -e virada -e coletor-logs-docker)
  [ -z "$VELHA" ] || falha "sobrou linha antiga de coletor no cron: $(tr '\n' ' ' <<<"$VELHA")"
fi

# ---------------------------------------------------------------------------------------------------------------------
passo "3. Coletores, duas voltas (a primeira cria os itens; é normal ela avisar 'Item is not in configuration cache')"
for p in $PRODUTOS; do python3 coletor.py "$p" >/dev/null 2>&1; done
sleep 60
for p in $PRODUTOS; do
  SAIDA=$(python3 coletor.py "$p" 2>&1); C=$?
  if [ $C = 0 ]; then ok "$p"; else falha "coletor $p: código $C: $(grep -iE 'erro|error|falh|nenhum|não existe' <<<"$SAIDA" | tail -2 | tr '\n' ' ')"; fi
done

# ---------------------------------------------------------------------------------------------------------------------
passo "4. Usuário de monitoramento nos bancos do 2D Hub e do Zabbix"
declare -A SENHA BANCO
if ! docker exec "$A" ls /usr/sbin/zabbix-agent2-plugin/ 2>/dev/null | grep -q postgresql; then
  falha "o agente ($A) não tem o plugin de PostgreSQL: pg-2d-hub e pg-zabbix ficam desativados"
else
  for par in pg-2d-hub:2d-hub-postgres-1 pg-zabbix:zabbix-2d-postgres-1; do
    H=${par%%:*}; C=${par#*:}
    docker inspect "$C" >/dev/null 2>&1 || { falha "container $C não existe: $H fica desativado"; continue; }
    if docker exec "$C" sh -c 'psql -U "${POSTGRES_USER:-postgres}" -d postgres -tAc "select 1"' >/dev/null 2>&1; then DB=postgres
    else DB=$(docker exec "$C" sh -c 'printf %s "${POSTGRES_DB:-}"'); fi
    [ -n "$DB" ] || { falha "$C: não achei um banco para entrar: $H fica desativado"; continue; }
    PW=$(openssl rand -hex 20)
    if docker exec -i "$C" sh -c "psql -q -v ON_ERROR_STOP=1 -U \"\${POSTGRES_USER:-postgres}\" -d '$DB'" >/dev/null <<SQL
SELECT 'CREATE ROLE zbx_monitor LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'zbx_monitor')\gexec
ALTER ROLE zbx_monitor LOGIN PASSWORD '$PW';
GRANT pg_monitor TO zbx_monitor;
SQL
    then SENHA[$H]=$PW; BANCO[$H]=$DB; ok "$C: usuário zbx_monitor com o papel pg_monitor (lê estatísticas, não lê dados)"
    else falha "$C: não consegui criar o usuário zbx_monitor: $H fica desativado"; fi
  done
  unset PW
fi
REDE=-
if [ -n "${SENHA[pg-2d-hub]:-}" ]; then
  REDE=$(docker inspect 2d-hub-postgres-1 --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' | awk '{print $1}')
  ok "rede do banco do 2D Hub: $REDE"
fi

# ---------------------------------------------------------------------------------------------------------------------
passo "5. Compose do Zabbix: arquivo extra (pid do host, rede do banco, marca do HUBBLE) e recriação do agente e do web"
lbl() { docker inspect "$1" --format "{{ index .Config.Labels \"$2\" }}" 2>/dev/null; }
PROJ=$(lbl $A com.docker.compose.project); DIR=$(lbl $A com.docker.compose.project.working_dir)
ARQS=$(lbl $A com.docker.compose.project.config_files); SA=$(lbl $A com.docker.compose.service); SW=$(lbl $W com.docker.compose.service)
COMPOSE_OK=1
if [ "$PROJ" != zabbix-2d ] || [ "$(lbl $W com.docker.compose.project)" != zabbix-2d ] || [ -z "$DIR" ] || [ -z "$SA" ] || [ -z "$SW" ]; then
  falha "não reconheci o compose do Zabbix (projeto '$PROJ', pasta '$DIR', serviços '$SA'/'$SW'): passo 5 pulado"; COMPOSE_OK=0
fi
if [ $COMPOSE_OK = 1 ]; then
  PRIMEIRO=$(cut -d, -f1 <<<"$ARQS")
  case "$(basename "$PRIMEIRO")" in
    docker-compose.yml) EXTRA=$DIR/docker-compose.override.yml ;;   # o Compose também o junta sozinho num "docker compose up" simples
    compose.yaml) EXTRA=$DIR/compose.override.yaml ;;
    *) EXTRA=$DIR/docker-compose.hubble.yml ;;
  esac
  FB=(); IFS=',' read -ra LISTA <<<"$ARQS"; for f in "${LISTA[@]}"; do [ "$f" = "$EXTRA" ] || FB+=(-f "$f"); done
  if [ -e "$EXTRA" ] && ! grep -q 'Gerado por /PRODUCAO/2d-hubble/vps/instalar-187.sh' "$EXTRA"; then
    falha "já existe $EXTRA e não é deste script: passo 5 pulado (nada alterado)"; COMPOSE_OK=0
  fi
fi
if [ $COMPOSE_OK = 1 ]; then
  cd "$DIR" || pare "não consegui entrar na pasta do compose do Zabbix ($DIR)"
  N=$(docker compose -p "$PROJ" "${FB[@]}" ps -q | wc -l)
  [ "$N" = 4 ] || echo "   aviso: o compose do Zabbix tem $N containers (esperado 4)"
  ANTES_S=$(docker inspect zabbix-2d-zabbix-server-1 --format '{{.State.StartedAt}}' 2>/dev/null)
  ANTES_P=$(docker inspect zabbix-2d-postgres-1 --format '{{.State.StartedAt}}' 2>/dev/null)
  if ! docker compose -p "$PROJ" "${FB[@]}" config --format json > /tmp/hubble-base.json 2>/tmp/hubble-erro.txt; then
    falha "docker compose config do original deu erro: $(tail -1 /tmp/hubble-erro.txt): passo 5 pulado"
  elif ! python3 "$REPO/vps/ajudante.py" override /tmp/hubble-base.json "$SA" "$SW" "$REDE" "$REPO/marca" > /tmp/hubble-extra.json; then
    falha "não consegui montar o arquivo extra do compose: passo 5 pulado"
  else
    { echo "# Gerado por /PRODUCAO/2d-hubble/vps/instalar-187.sh em $(date '+%d/%m/%Y %H:%M'). Não editar à mão: rode o script de novo."
      echo "# O Docker Compose junta este arquivo ao original ($(basename "$PRIMEIRO")): o agente vê os processos da máquina e a"
      echo "# rede do banco do 2D Hub; o web usa a marca de /PRODUCAO/2d-hubble/marca (logo do 2D HUBBLE no login)."
      echo "# Recriar o Zabbix sempre com os dois arquivos: docker compose -p $PROJ ${FB[*]} -f $EXTRA up -d"
      cat /tmp/hubble-extra.json; } > "$EXTRA.novo"
    if ! docker compose -p "$PROJ" "${FB[@]}" -f "$EXTRA.novo" config -q 2>/tmp/hubble-erro.txt; then
      rm -f "$EXTRA.novo"; falha "o compose com o arquivo extra não validou: $(tail -1 /tmp/hubble-erro.txt): passo 5 pulado"
    else
      [ -e "$EXTRA" ] && cp "$EXTRA" "$EXTRA.antes-$(date +%F-%H%M)"
      mv "$EXTRA.novo" "$EXTRA"
      if docker compose -p "$PROJ" "${FB[@]}" -f "$EXTRA" up -d --no-deps "$SA" "$SW"; then
        ok "agente e web recriados"
      else
        falha "a recriação do agente/web falhou; voltei ao compose original"
        mv "$EXTRA" "$EXTRA.falhou-$(date +%F-%H%M)"
        docker compose -p "$PROJ" "${FB[@]}" up -d --no-deps "$SA" "$SW"
      fi
      sleep 5
      [ "$(docker inspect $A --format '{{.HostConfig.PidMode}}')" = host ] && ok "agente vê os processos da máquina" || falha "o agente não ficou com pid do host"
      if [ "$REDE" != - ]; then
        docker inspect $A --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' | grep -qw "$REDE" && ok "agente na rede do banco do 2D Hub" || falha "o agente não entrou na rede $REDE"
      fi
      [ "$(docker inspect zabbix-2d-zabbix-server-1 --format '{{.State.StartedAt}}')" = "$ANTES_S" ] && [ "$(docker inspect zabbix-2d-postgres-1 --format '{{.State.StartedAt}}')" = "$ANTES_P" ] \
        && ok "servidor e banco do Zabbix não foram reiniciados" || falha "o servidor ou o banco do Zabbix reiniciou (confira se está tudo no ar)"
      LOGIN=0; for _ in $(seq 1 12); do curl -fs http://127.0.0.1:8080/ | grep -q 'HUBBLE' && { LOGIN=1; break; }; sleep 5; done
      [ $LOGIN = 1 ] && ok "tela de login com a marca do 2D HUBBLE" || falha "a tela de login (127.0.0.1:8080) não mostrou a marca do HUBBLE em 60 s"
    fi
  fi
  cd "$REPO" || pare "não consegui voltar para $REPO"
fi

# ---------------------------------------------------------------------------------------------------------------------
passo "6. Senha dos bancos no Zabbix, hosts ativados e Ping"
if [ ${#SENHA[@]} -eq 0 ]; then echo "   nenhum banco preparado no passo 4"; fi
for H in "${!SENHA[@]}"; do
  if [ "$H" = pg-2d-hub ] && [ "$REDE" != - ] && ! docker inspect $A --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' | grep -qw "$REDE"; then
    falha "$H fica desativado: o agente não está na rede do banco"; continue
  fi
  EXTRA_DB=(); [ "${BANCO[$H]}" != postgres ] && EXTRA_DB=("${BANCO[$H]}")
  printf '%s' "${SENHA[$H]}" | python3 vps/ajudante.py senha "$H" "${EXTRA_DB[@]}" && python3 vps/ajudante.py ativar "$H" || falha "$H: não consegui gravar a senha ou ativar no Zabbix"
done
unset SENHA
for H in pg-2d-hub pg-zabbix; do
  [ -n "${BANCO[$H]:-}" ] || continue
  python3 vps/ajudante.py ping "$H" 240 || falha "$H: o Ping do banco não deu 1 em 4 minutos (motivo acima)"
done

fim 0
