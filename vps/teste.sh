#!/usr/bin/env bash
# Teste dos instaladores (instalar-187.sh e instalar-77.sh) de ponta a ponta, sem VPS: docker, cron, git, systemctl,
# agente e a API do Zabbix são simulados numa pasta temporária. O "docker compose config" é o de verdade (só lê
# arquivos), para validar o arquivo extra do compose do Zabbix contra o compose real do Zabbix (cópia de exemplo abaixo).
# Uso: bash vps/teste.sh     (precisa de python e do comando docker com o compose; não precisa do Docker rodando)
# Confere: conferência sem alterar nada; instalação completa; segunda instalação (repetir não quebra); senha nunca no
# registro; cron com 8 coletores e as linhas alheias mantidas; arquivo extra do compose; chamadas à API do Zabbix.
set -u
AQUI=$(cd "$(dirname "$0")/.." && pwd)
DOCKER_REAL=$(command -v docker) || { echo "precisa do comando docker (só o compose config é usado)"; exit 1; }
PY=$(command -v python3 2>/dev/null); "$PY" -c 1 2>/dev/null || PY=$(command -v python)
export TESTE; TESTE=$(mktemp -d); trap 'kill $ZPID 2>/dev/null; wait $ZPID 2>/dev/null; rm -rf "$TESTE"' EXIT
B=$TESTE/bin; mkdir -p "$B" "$TESTE/est-docker" "$TESTE/zbx" "$TESTE/estado187" "$TESTE/estado77"
ERROS=0; confere() { if eval "$2"; then echo "  ok   $1"; else echo "  FALHOU $1"; ERROS=$((ERROS + 1)); fi; }

# ---- Zabbix simulado (registra cada chamada em $TESTE/api.log)
cat > "$TESTE/zabbix.py" <<'EOF'
import json, sys, http.server
log = open(sys.argv[2], 'a')
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(s):
        r = json.loads(s.rfile.read(int(s.headers['Content-Length'])))
        log.write(json.dumps([r['method'], r['params']]) + '\n'); log.flush()
        res = {'host.get': [{'hostid': '1', 'status': '1', 'interfaces': [{'available': '1', 'error': ''}]}], 'usermacro.get': [],
               'item.get': [{'lastvalue': '1', 'lastclock': '9', 'error': '', 'state': '0'}]}.get(r['method'], {'ok': True})
        b = json.dumps({'jsonrpc': '2.0', 'result': res, 'id': 1}).encode()
        s.send_response(200); s.send_header('Content-Type', 'application/json'); s.send_header('Content-Length', str(len(b))); s.end_headers(); s.wfile.write(b)
    def log_message(*a): pass
http.server.HTTPServer(('127.0.0.1', int(sys.argv[1])), H).serve_forever()
EOF
"$PY" "$TESTE/zabbix.py" 18081 "$TESTE/api.log" & ZPID=$!
export ZABBIX_URL=http://127.0.0.1:18081/api_jsonrpc.php

# ---- comandos simulados
f() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$B/$1"; chmod +x "$B/$1"; }
f id 'echo 0'
f sleep 'exit 0'
f git 'case "$1" in log) echo "abc1234 versão de teste";; status) ;; *) exit 0;; esac'
f curl 'case "$*" in *127.0.0.1:8080*) echo "<html>2D HUBBLE · Monitoramento da 2D Consultores</html>";; *) exit 0;; esac'
f crontab 'if [ "$1" = -l ]; then cat "$TESTE/crontab" 2>/dev/null || exit 1; else cat > "$TESTE/crontab"; fi'
f python3 "if [ \"\${1:-}\" = coletor.py ] && [ \"\${2:-}\" != --teste ]; then echo \"10:00 \$2: 3 valor(es) enviados; sem produto: nginx-proxy, portainer\"; exit 0; fi; exec \"$PY\" \"\$@\""
f systemctl 'case "$1" in list-unit-files) ;; *) exit 0;; esac'
f zabbix_agent2 'case "$1" in -V) echo "zabbix_agent2 (Zabbix) 7.0.21";; -t) echo "docker.ping [s|1]";; esac'
f runuser 'while [ "$1" != -- ]; do shift; done; shift; exec "$@"'
for c in usermod dpkg apt-get ss; do f "$c" 'exit 0'; done
f ufw 'echo "Status: inactive"'
f scp 'exit 1'; f ssh 'exit 1'
f docker "$(cat <<EOF
E=\$TESTE/est-docker
case "\$1" in
  compose) shift; [ "\$1" = version ] && exit 0
    for a in "\$@"; do case "\$a" in config) exec "$DOCKER_REAL" compose "\$@";; ps) printf 'a\nb\nc\nd\n'; exit 0;; up) echo "\$*" >> \$E/up; touch \$E/recriado; exit 0;; esac; done ;;
  inspect) c=\$2; fmt=\${4:-}
    case "\$fmt" in
      *working_dir*) echo "\$TESTE/zbx";;
      *config_files*) [ -e \$E/recriado ] && echo "\$TESTE/zbx/docker-compose.yml,\$TESTE/zbx/docker-compose.override.yml" || echo "\$TESTE/zbx/docker-compose.yml";;
      *compose.service*) case \$c in *agent*) echo zabbix-agent;; *web*) echo zabbix-web;; esac;;
      *compose.project*) echo zabbix-2d;;
      *State.Running*) echo true;;
      *StartedAt*) echo 2026-11-01T00:00:00Z;;
      *PidMode*) [ -e \$E/recriado ] && echo host;;
      *Networks*) case \$c in 2d-hub-postgres-1) echo "2d-hub_default ";; *agent*) [ -e \$E/recriado ] && echo "zabbix-2d_default 2d-hub_default " || echo "zabbix-2d_default ";; esac;;
    esac ;;
  exec) shift; [ "\$1" = -i ] && shift; c=\$1; shift
    [ "\$1" = ls ] && { echo zabbix-agent2-plugin-postgresql; exit 0; }
    case "\$*" in *'select 1'*) exit 0;; *printf*) printf zabbix;; *psql*) cat > "\$E/sql-\$c.txt";; esac ;;
  ps) echo "dw-postgres 0.0.0.0:54320->5432/tcp"; echo "price-app 0.0.0.0:5008->5000/tcp" ;;
esac
EOF
)"
export PATH="$B:$PATH"

# Compose do Zabbix como na VPS (serviços postgres, zabbix-server, zabbix-web com a marca em ./marca, zabbix-agent)
cat > "$TESTE/zbx/docker-compose.yml" <<'EOF'
services:
  postgres: {image: postgres:16-alpine}
  zabbix-server: {image: zabbix/zabbix-server-pgsql:alpine-7.0-latest, depends_on: [postgres]}
  zabbix-web:
    image: zabbix/zabbix-web-nginx-pgsql:alpine-7.0-latest
    ports: ["127.0.0.1:8080:8080"]
    volumes:
      - ./marca/brand.conf.php:/usr/share/zabbix/local/conf/brand.conf.php:ro
      - ./marca:/usr/share/zabbix/rebranding:ro
      - ./marca/tema-2d.css:/usr/share/zabbix/assets/styles/dark-theme.css:ro
  zabbix-agent:
    image: zabbix/zabbix-agent2:alpine-7.0-latest
    volumes: ["/:/hostfs:ro", "/var/run/docker.sock:/var/run/docker.sock"]
EOF

# ================= VPS 187 =================
echo "== VPS 187"
ANT=$TESTE/observabilidade-2d; mkdir -p "$ANT"
cp -r "$AQUI"/coletor.py "$AQUI"/lens.py "$AQUI"/apura.py "$AQUI"/uso.py "$AQUI"/vps "$AQUI"/marca "$ANT"/
echo token-de-teste > "$TESTE/estado187/zabbix-token.txt"
printf '%s\n' '0 3 * * * /root/backup.sh' \
  '*/2 * * * * cd /PRODUCAO/observabilidade-2d && python3 coletor.py lens >> /x.log 2>&1' \
  '*/30 * * * * cd /PRODUCAO/observabilidade-2d && python3 coletor.py baixar-xml >> /x.log 2>&1'   '0 * * * * cd /PRODUCAO/baixar-xml && ./automacao-pendentes.sh' > "$TESTE/crontab"
E187=(env REPO="$TESTE/2d-hubble" ANTIGO="$ANT" ESTADO="$TESTE/estado187")

"${E187[@]}" bash "$ANT/vps/instalar-187.sh" --conferir > "$TESTE/c187.txt" 2>&1
confere "conferência da 187 sem problemas" "grep -q '187 pronta' '$TESTE/c187.txt'"
confere "conferência não alterou nada" "[ -d '$ANT' ] && [ ! -e '$TESTE/2d-hubble' ] && grep -q baixar-xml '$TESTE/crontab' && [ ! -e '$TESTE/est-docker/up' ] && [ ! -s '$TESTE/api.log' ] || ! grep -q 'host.update\|usermacro' '$TESTE/api.log'"
[ "$ERROS" = 0 ] || sed 's/^/     /' "$TESTE/c187.txt"

# A instalação roda de uma cópia do script: no Windows (Git Bash) uma pasta com script em execução não pode ser movida
mkdir -p "$TESTE/run/vps"; cp "$ANT/vps/instalar-187.sh" "$TESTE/run/vps/"
"${E187[@]}" bash "$TESTE/run/vps/instalar-187.sh" > "$TESTE/i187.txt" 2>&1
confere "instalação da 187 terminou em '187 ok'" "grep -q '^187 ok' '$TESTE/i187.txt'"
confere "pasta movida para 2d-hubble" "[ -d '$TESTE/2d-hubble' ] && [ ! -e '$ANT' ]"
confere "cron: 8 coletores, sem linha antiga; backup e rotina do próprio Baixar XML mantidos" "[ \$(grep -c coletor.py '$TESTE/crontab') = 8 ] && ! grep -q -e observabilidade -e 'coletor.py baixar' '$TESTE/crontab' && grep -q backup.sh '$TESTE/crontab' && grep -q automacao-pendentes.sh '$TESTE/crontab'"
confere "arquivo extra do compose com pid, rede e marca" "grep -q '\"pid\": \"host\"' '$TESTE/zbx/docker-compose.override.yml' && grep -q '2d-hub_default' '$TESTE/zbx/docker-compose.override.yml' && grep -q '2d-hubble/marca:/usr/share/zabbix/rebranding' '$TESTE/zbx/docker-compose.override.yml'"
confere "recriou só agente e web, sem dependências" "grep -q -- '--no-deps zabbix-agent zabbix-web' '$TESTE/est-docker/up'"
confere "usuário zbx_monitor nos dois bancos" "grep -q 'GRANT pg_monitor' '$TESTE/est-docker/sql-2d-hub-postgres-1.txt' && grep -q 'GRANT pg_monitor' '$TESTE/est-docker/sql-zabbix-2d-postgres-1.txt'"
PW=$(grep -o "PASSWORD '[0-9a-f]*'" "$TESTE/est-docker/sql-zabbix-2d-postgres-1.txt" | tr -d "'" | cut -d' ' -f2)
confere "senha com 40 caracteres, gravada como texto secreto no Zabbix" "[ \${#PW} = 40 ] && grep -q '\"value\": \"$PW\", \"type\": 1' '$TESTE/api.log'"
confere "senha nunca aparece no registro" "! grep -rq '$PW' '$TESTE/estado187'/*.log"
confere "pg-2d-hub e pg-zabbix ativados" "[ \$(grep -c '\"host.update\", {\"hostid\": \"1\", \"status\": 0}' '$TESTE/api.log') -ge 2 ]"
[ "$ERROS" = 0 ] || sed 's/^/     /' "$TESTE/i187.txt"

"${E187[@]}" bash "$TESTE/run/vps/instalar-187.sh" > "$TESTE/r187.txt" 2>&1
confere "rodar de novo também termina em '187 ok'" "grep -q '^187 ok' '$TESTE/r187.txt'"
confere "rodar de novo mantém 8 coletores" "[ \$(grep -c coletor.py '$TESTE/crontab') = 8 ]"
grep -q '^187 ok' "$TESTE/r187.txt" || sed 's/^/     /' "$TESTE/r187.txt"

# ================= VPS 77 =================
echo "== VPS 77"
R77=$TESTE/r77; mkdir -p "$R77"; cp -r "$AQUI"/coletor.py "$AQUI"/lens.py "$AQUI"/apura.py "$AQUI"/uso.py "$AQUI"/vps "$R77"/
echo token-de-teste > "$TESTE/estado77/zabbix-token.txt"
printf '%s\n' 'Server=127.0.0.1' 'ServerActive=127.0.0.1' 'Hostname=Zabbix server' > "$TESTE/agent2.conf"
printf '%s\n' '15 4 * * * /root/limpeza.sh' > "$TESTE/crontab"; : > "$TESTE/api.log"
E77=(env REPO="$R77" ESTADO="$TESTE/estado77" ZBX_CONF="$TESTE/agent2.conf")
"${E77[@]}" bash "$R77/vps/instalar-77.sh" --conferir > "$TESTE/c77.txt" 2>&1
confere "conferência da 77 sem problemas" "grep -q '77 pronta' '$TESTE/c77.txt'"
grep -q '77 pronta' "$TESTE/c77.txt" || sed 's/^/     /' "$TESTE/c77.txt"
"${E77[@]}" bash "$R77/vps/instalar-77.sh" > "$TESTE/i77.txt" 2>&1
confere "instalação da 77 terminou em '77 ok'" "grep -q '^77 ok' '$TESTE/i77.txt'"
confere "agente: Server da 187, ServerActive desligado, Hostname vps-77" "grep -qx 'Server=187.77.56.125' '$TESTE/agent2.conf' && grep -qx '# ServerActive=127.0.0.1' '$TESTE/agent2.conf' && grep -qx 'Hostname=vps-77' '$TESTE/agent2.conf'"
confere "cron: ZABBIX_URL, 11 coletores, linha alheia mantida" "grep -q '^ZABBIX_URL=http://187.77.56.125:6710' '$TESTE/crontab' && [ \$(grep -c coletor.py '$TESTE/crontab') = 11 ] && grep -q limpeza.sh '$TESTE/crontab'"
confere "usuário zbx_monitor no DW" "grep -q 'GRANT pg_monitor' '$TESTE/est-docker/sql-dw-postgres.txt'"
PW=$(grep -o "PASSWORD '[0-9a-f]*'" "$TESTE/est-docker/sql-dw-postgres.txt" | tr -d "'" | cut -d' ' -f2)
confere "senha do DW como texto secreto e fora do registro" "grep -q '\"value\": \"$PW\", \"type\": 1' '$TESTE/api.log' && ! grep -rq '$PW' '$TESTE/estado77'/*.log"
confere "vps-77 e pg-dw ativados" "[ \$(grep -c '\"status\": 0}' '$TESTE/api.log') -ge 2 ]"
confere "relatório traz os containers sem produto" "grep -q 'containers sem produto: nginx-proxy, portainer' '$TESTE/i77.txt'"
grep -q '^77 ok' "$TESTE/i77.txt" || sed 's/^/     /' "$TESTE/i77.txt"

echo; [ "$ERROS" = 0 ] && echo "ok" || { echo "$ERROS conferência(s) falharam"; exit 1; }
